from datetime import datetime, timedelta, timezone
from secrets import token_urlsafe
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert

from app.api.auth import Actor, Credentials, current_user, token_hash
from app.api.devices import _device_view
from app.db import Db
from app.errors import problem
from app.models import DeviceSyncAccess, StoreDevice, User
from app.schemas import RequestBody
from app.services.events import audit


router = APIRouter(prefix="/devices/{device_id}", tags=["Reconnexion des appareils"])
_prefix = "qsm_sync_"


class AccessRequest(RequestBody):
    store_id: UUID


class AccessView(BaseModel):
    token: str
    expires_at: datetime


def sync_user(device_id: UUID, db: Db, credentials: Credentials) -> User:
    if credentials is None or not credentials.credentials.startswith(_prefix):
        return current_user(db, credentials)
    raw = credentials.credentials
    user = None
    if len(raw) == len(_prefix) + 43:
        user = db.scalar(
            select(User)
            .join(StoreDevice, (StoreDevice.user_id == User.id) & (StoreDevice.store_id == User.store_id))
            .join(DeviceSyncAccess, DeviceSyncAccess.device_id == StoreDevice.id)
            .where(
                StoreDevice.id == device_id,
                DeviceSyncAccess.token_hash == token_hash(raw),
                DeviceSyncAccess.expires_at > datetime.now(timezone.utc),
                User.active.is_(True),
            )
        )
    if user is None:
        raise problem(401, "DEVICE_SYNC_ACCESS_REQUIRED", "Réactive la reprise automatique sur cet appareil.")
    return user


SyncActor = Annotated[User, Depends(sync_user)]


@router.post("/sync-access", response_model=AccessView)
def issue_access(device_id: UUID, body: AccessRequest, actor: Actor, db: Db) -> AccessView:
    link = _device_view(db, device_id, actor)
    if body.store_id != link.store_id:
        raise problem(409, "OTHER_STORE", "Cette adresse correspond à un autre magasin.")
    token = _prefix + token_urlsafe(32)
    expires_at = datetime.now(timezone.utc) + timedelta(days=30)
    values = {"token_hash": token_hash(token), "expires_at": expires_at}
    db.execute(
        insert(DeviceSyncAccess).values(device_id=device_id, **values)
        .on_conflict_do_update(index_elements=[DeviceSyncAccess.device_id], set_=values)
    )
    audit(db, actor, "device.sync_access_issued", device_id)
    db.commit()
    return AccessView(token=token, expires_at=expires_at)
