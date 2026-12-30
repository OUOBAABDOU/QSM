from typing import Annotated, Literal

from fastapi import APIRouter
from pydantic import StringConstraints
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert

from app.api.auth import Actor, Owner
from app.db import Db
from app.models import InterfacePreference, Store, StoreConfiguration
from app.schemas import RequestBody
from app.services.events import audit

router = APIRouter(prefix="/settings", tags=["Configuration USMS"])
Activity = Literal["general", "hardware", "retail", "clothing", "food", "services"]
Language = Literal["fr", "en"]
Mode = Literal["simplified", "advanced"]
Currency = Annotated[str, StringConstraints(strip_whitespace=True, to_upper=True, pattern=r"^[A-Za-z]{3}$")]


class InstallationProfile(RequestBody):
    business_name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)]
    activity_profile: Activity = "general"
    language: Language = "fr"
    currency: Currency = "XOF"


class InterfaceMode(RequestBody):
    mode: Mode


@router.get("/installation", response_model=InstallationProfile)
def installation(actor: Actor, db: Db) -> InstallationProfile:
    store = db.get(Store, actor.store_id)
    config = db.get(StoreConfiguration, actor.store_id)
    return InstallationProfile(
        business_name=store.name,
        activity_profile=config.activity_profile if config else "general",
        language=config.language if config else "fr",
        currency=config.currency if config else "XOF",
    )


@router.put("/installation", response_model=InstallationProfile)
def update_installation(body: InstallationProfile, actor: Owner, db: Db) -> InstallationProfile:
    store = db.scalar(select(Store).where(Store.id == actor.store_id).with_for_update())
    store.name = body.business_name
    values = body.model_dump(exclude={"business_name"})
    db.execute(
        insert(StoreConfiguration).values(store_id=actor.store_id, **values)
        .on_conflict_do_update(index_elements=[StoreConfiguration.store_id], set_=values)
    )
    audit(db, actor, "installation.profile_changed", actor.store_id, **body.model_dump())
    db.commit()
    return body


@router.get("/interface", response_model=InterfaceMode)
def interface(actor: Actor, db: Db) -> InterfaceMode:
    pref = db.get(InterfacePreference, actor.id)
    return InterfaceMode(mode=pref.mode if pref else "advanced")


@router.put("/interface", response_model=InterfaceMode)
def update_interface(body: InterfaceMode, actor: Actor, db: Db) -> InterfaceMode:
    db.execute(
        insert(InterfacePreference).values(user_id=actor.id, mode=body.mode)
        .on_conflict_do_update(index_elements=[InterfacePreference.user_id], set_={"mode": body.mode})
    )
    audit(db, actor, "interface.mode_changed", actor.id, mode=body.mode)
    db.commit()
    return body
