from collections import defaultdict
from datetime import datetime, timedelta, timezone
from hashlib import sha256
from secrets import token_hex
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Request
from pydantic import BaseModel, ConfigDict, StringConstraints
from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.api.auth import Actor
from app.db import Db
from app.errors import problem
from app.models import DevicePairingCode, Location, Product, ProductCode, StockBalance, Store, StoreDevice, User
from app.schemas import Login, MinorAmount, ProductCodeInput, Quantity, RequestBody
from app.services.events import audit


router = APIRouter(prefix="/devices", tags=["Appareils du magasin"])


class IssueCode(RequestBody):
    login: Login


class PairDevice(RequestBody):
    device_id: UUID
    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)]
    code: Annotated[str, StringConstraints(pattern=r"^[0-9A-Fa-f]{4}-?[0-9A-Fa-f]{4}-?[0-9A-Fa-f]{4}$")]
    expected_store_id: UUID | None = None


class PairingCodeView(BaseModel):
    code: str
    expires_at: datetime


class DeviceView(BaseModel):
    device_id: UUID
    name: str
    store_id: UUID
    store_name: str
    login: str
    role: str
    paired_at: datetime


class StartingLocation(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    code: str
    name: str
    location_type: str


class StartingProduct(BaseModel):
    id: UUID
    sku: str
    name: str
    stock_unit: str
    retail_minor: MinorAmount
    codes: list[ProductCodeInput]


class StartingBalance(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    product_id: UUID
    location_id: UUID
    on_hand_qty: Quantity


class StartingStock(BaseModel):
    device: DeviceView
    captured_at: datetime
    position: int
    locations: list[StartingLocation]
    products: list[StartingProduct]
    balances: list[StartingBalance]


def _digest(code: str) -> str:
    return sha256(code.replace("-", "").upper().encode("ascii")).hexdigest()


def _device_view(db: Session, device_id: UUID, actor: User) -> DeviceView:
    row = db.execute(
        select(StoreDevice, Store.name)
        .join(Store, Store.id == StoreDevice.store_id)
        .where(
            StoreDevice.id == device_id,
            StoreDevice.store_id == actor.store_id,
            StoreDevice.user_id == actor.id,
        )
    ).one_or_none()
    if row is None:
        raise problem(404, "DEVICE_NOT_FOUND", "Cet appareil n’est pas associé à ce compte sur ce serveur.")
    device, store_name = row
    return DeviceView(
        device_id=device.id, name=device.name, store_id=device.store_id, store_name=store_name,
        login=actor.login, role=actor.role, paired_at=device.paired_at,
    )


@router.post("/pairing-codes", response_model=PairingCodeView, status_code=201)
def issue_code(body: IssueCode, actor: Actor, db: Db) -> PairingCodeView:
    if actor.role != "OWNER":
        raise problem(403, "OWNER_REQUIRED", "Le propriétaire du magasin délivre les codes d’association.")
    target = db.scalar(
        select(User).where(User.login == body.login, User.store_id == actor.store_id, User.active.is_(True))
    )
    if target is None:
        raise problem(404, "ACCOUNT_NOT_FOUND", "Ce compte actif est introuvable dans le magasin.")
    raw = token_hex(6).upper()
    code = "-".join(raw[i:i + 4] for i in range(0, 12, 4))
    expires_at = datetime.now(timezone.utc) + timedelta(minutes=15)
    db.add(DevicePairingCode(
        digest=_digest(code), store_id=actor.store_id, user_id=target.id, expires_at=expires_at,
    ))
    audit(db, actor, "device.code_issued", target.id)
    db.commit()
    return PairingCodeView(code=code, expires_at=expires_at)


@router.post("/associate", response_model=DeviceView)
def associate(body: PairDevice, actor: Actor, db: Db) -> DeviceView:
    if body.expected_store_id is not None and body.expected_store_id != actor.store_id:
        raise problem(409, "OTHER_STORE", "Cette base locale est rattachée à un autre magasin.")
    grant = db.scalar(select(DevicePairingCode).where(DevicePairingCode.digest == _digest(body.code)).with_for_update())
    if grant is None or grant.store_id != actor.store_id or grant.user_id != actor.id:
        raise problem(404, "PAIRING_CODE_NOT_FOUND", "Le code d’association ne correspond pas à ce compte.")
    if grant.device_id == body.device_id:
        return _device_view(db, body.device_id, actor)
    if grant.device_id is not None:
        raise problem(409, "PAIRING_CODE_USED", "Ce code a déjà associé un autre appareil.")
    if grant.expires_at <= datetime.now(timezone.utc):
        raise problem(409, "PAIRING_CODE_EXPIRED", "Ce code a expiré. Demande un nouveau code au propriétaire.")
    inserted = db.scalar(
        insert(StoreDevice)
        .values(id=body.device_id, store_id=actor.store_id, user_id=actor.id, name=body.name)
        .on_conflict_do_nothing(index_elements=[StoreDevice.id])
        .returning(StoreDevice.id)
    )
    result = _device_view(db, body.device_id, actor)
    grant.device_id = body.device_id
    if inserted is not None:
        audit(db, actor, "device.paired", body.device_id)
    db.commit()
    return result


@router.get("/{device_id}", response_model=DeviceView)
def verify_device(device_id: UUID, actor: Actor, db: Db) -> DeviceView:
    return _device_view(db, device_id, actor)


@router.get("/{device_id}/starting-stock", response_model=StartingStock)
def starting_stock(device_id: UUID, actor: Actor, request: Request) -> StartingStock:
    engine = request.app.state.engine
    with engine.connect().execution_options(isolation_level="REPEATABLE READ") as connection, Session(connection) as db:
        device = _device_view(db, device_id, actor)
        locations = db.scalars(select(Location).where(Location.store_id == actor.store_id).order_by(Location.code)).all()
        products = db.scalars(
            select(Product).where(Product.store_id == actor.store_id, Product.active.is_(True)).order_by(Product.sku)
        ).all()
        product_ids = [product.id for product in products]
        codes: dict[UUID, list[ProductCodeInput]] = defaultdict(list)
        for code in db.scalars(
            select(ProductCode).where(ProductCode.store_id == actor.store_id, ProductCode.product_id.in_(product_ids))
            .order_by(ProductCode.code)
        ):
            codes[code.product_id].append(ProductCodeInput(code=code.code, unit=code.unit, stock_factor=code.stock_factor))
        balances = db.scalars(
            select(StockBalance).where(
                StockBalance.product_id.in_(product_ids),
                StockBalance.location_id.in_([location.id for location in locations]),
            ).order_by(StockBalance.product_id, StockBalance.location_id)
        ).all()
        return StartingStock(
            device=device,
            captured_at=db.scalar(select(func.now())),
            position=db.scalar(select(Store.sync_position).where(Store.id == actor.store_id)),
            locations=[StartingLocation.model_validate(location) for location in locations],
            products=[
                StartingProduct(
                    id=product.id, sku=product.sku, name=product.name, stock_unit=product.stock_unit,
                    retail_minor=product.retail_minor, codes=codes[product.id],
                )
                for product in products
            ],
            balances=[StartingBalance.model_validate(balance) for balance in balances],
        )
