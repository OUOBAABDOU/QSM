from collections import defaultdict
from decimal import Decimal
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter
from pydantic import BaseModel, ConfigDict, Field, StringConstraints
from sqlalchemy import and_, func, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.api.auth import Owner
from app.api.device_sync_access import SyncActor
from app.api.devices import _device_view
from app.db import Db
from app.errors import problem
from app.models import Location, OfflineRegister, OfflineStockQuota, Product, StockBalance, StoreDevice, User
from app.schemas import MAX_QTY, PositiveQuantity, RequestBody
from app.services.events import audit
from app.services.idempotency import RequestKey, claim
from app.services.stock import load_location, load_product, lock_balance, reserved_quantity
from app.services.store_changes import lock_store


router = APIRouter(tags=["Stock vendable hors réseau"])
RegisterId = Annotated[str, StringConstraints(min_length=1, max_length=64, pattern=r"^[a-zA-Z0-9_-]+$")]


class RegisterInput(RequestBody):
    register_id: RegisterId
    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)]
    location_id: UUID | None = None


class RegisterPublication(RequestBody):
    store_id: UUID
    registers: list[RegisterInput] = Field(max_length=200)


class RegisterView(RegisterInput):
    device_id: UUID
    device_name: str


class QuotaView(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    device_id: UUID
    register_id: RegisterId
    location_id: UUID
    product_id: UUID
    granted_qty: Decimal
    used_qty: Decimal


class QuotaGrant(RequestBody):
    device_id: UUID
    register_id: RegisterId
    location_id: UUID
    product_id: UUID
    quantity: PositiveQuantity


class StockChoice(BaseModel):
    product_id: UUID
    location_id: UUID
    sku: str
    product_name: str
    stock_unit: str
    location_code: str
    free_qty: Decimal


class OfflineStockView(BaseModel):
    registers: list[RegisterView]
    stock: list[StockChoice]
    quotas: list[QuotaView]


@router.put("/devices/{device_id}/offline-stock", response_model=list[QuotaView])
def publish_registers(
    device_id: UUID, body: RegisterPublication, actor: SyncActor, db: Db,
) -> list[QuotaView]:
    link = _device_view(db, device_id, actor)
    if body.store_id != link.store_id:
        raise problem(409, "OTHER_STORE", "Cette adresse correspond à un autre magasin.")
    if actor.role not in {"OWNER", "CASHIER"}:
        if body.registers:
            raise problem(403, "CASH_PERMISSION_REQUIRED", "Ce compte ne peut pas déclarer de caisse.")
        return []
    keys = [item.register_id for item in body.registers]
    if len(set(keys)) != len(keys):
        raise problem(422, "DUPLICATE_OFFLINE_REGISTER", "La liste contient deux fois la même caisse.")
    for location_id in {item.location_id for item in body.registers if item.location_id is not None}:
        load_location(db, link.store_id, location_id)
    if body.registers:
        incoming = insert(OfflineRegister).values([
            {"device_id": device_id, **item.model_dump(), "active": True} for item in body.registers
        ])
        db.execute(incoming.on_conflict_do_update(
            index_elements=[OfflineRegister.device_id, OfflineRegister.register_id],
            set_={"name": incoming.excluded.name, "location_id": incoming.excluded.location_id, "active": True},
            where=(OfflineRegister.name != incoming.excluded.name)
            | OfflineRegister.location_id.is_distinct_from(incoming.excluded.location_id)
            | OfflineRegister.active.is_(False),
        ))
    db.execute(update(OfflineRegister).where(
        OfflineRegister.device_id == device_id, OfflineRegister.active.is_(True),
        OfflineRegister.register_id.not_in(keys),
    ).values(active=False))
    quotas = db.scalars(select(OfflineStockQuota).where(OfflineStockQuota.device_id == device_id)).all()
    result = [QuotaView.model_validate(item) for item in quotas]
    db.commit()
    return result


@router.get("/offline-stock", response_model=OfflineStockView)
def control_stock(actor: Owner, db: Db) -> OfflineStockView:
    registers = db.execute(
        select(OfflineRegister, StoreDevice.name).join(StoreDevice)
        .join(User, User.id == StoreDevice.user_id)
        .where(
            StoreDevice.store_id == actor.store_id, User.store_id == actor.store_id, User.active.is_(True),
            User.role.in_(("OWNER", "CASHIER")), OfflineRegister.active.is_(True),
        ).order_by(StoreDevice.name, OfflineRegister.name)
    ).all()
    reserved = (
        select(
            OfflineStockQuota.location_id, OfflineStockQuota.product_id,
            func.sum(OfflineStockQuota.granted_qty - OfflineStockQuota.used_qty).label("held"),
        ).group_by(OfflineStockQuota.location_id, OfflineStockQuota.product_id).subquery()
    )
    balances = db.execute(
        select(StockBalance, Product, Location, func.coalesce(reserved.c.held, 0))
        .select_from(StockBalance)
        .join(Product, Product.id == StockBalance.product_id)
        .join(Location, Location.id == StockBalance.location_id)
        .outerjoin(reserved, and_(
            reserved.c.location_id == StockBalance.location_id, reserved.c.product_id == StockBalance.product_id,
        ))
        .where(Product.store_id == actor.store_id, Location.store_id == actor.store_id, Product.active.is_(True))
        .order_by(Product.sku, Location.code)
    ).all()
    quotas = db.scalars(
        select(OfflineStockQuota).join(StoreDevice, StoreDevice.id == OfflineStockQuota.device_id)
        .where(StoreDevice.store_id == actor.store_id)
    ).all()
    return OfflineStockView(
        registers=[
            RegisterView(
                device_id=register.device_id, device_name=name, register_id=register.register_id,
                name=register.name, location_id=register.location_id,
            )
            for register, name in registers
        ],
        stock=[
            StockChoice(
                product_id=product.id, location_id=location.id, sku=product.sku, product_name=product.name,
                location_code=location.code, stock_unit=product.stock_unit, free_qty=balance.on_hand_qty - held,
            )
            for balance, product, location, held in balances
        ],
        quotas=[QuotaView.model_validate(item) for item in quotas],
    )


@router.post("/offline-stock/grants", response_model=QuotaView)
def grant_stock(body: QuotaGrant, key: RequestKey, actor: Owner, db: Db) -> QuotaView:
    replay = claim(db, actor, "store.offline_stock.grant", key, body.model_dump(mode="json"))
    if replay.result is not None:
        return QuotaView.model_validate(replay.result)
    lock_store(db, actor.store_id)
    register = db.scalar(
        select(OfflineRegister).join(StoreDevice).join(User, User.id == StoreDevice.user_id)
        .where(
            OfflineRegister.device_id == body.device_id, OfflineRegister.register_id == body.register_id,
            OfflineRegister.active.is_(True), StoreDevice.store_id == actor.store_id,
            User.store_id == actor.store_id, User.active.is_(True), User.role.in_(("CASHIER", "OWNER")),
        )
    )
    if register is None or register.location_id not in {None, body.location_id}:
        raise problem(409, "OFFLINE_REGISTER_UNAVAILABLE", "Cette caisse est indisponible pour cet emplacement.")
    load_product(db, actor.store_id, body.product_id)
    load_location(db, actor.store_id, body.location_id)
    balance = lock_balance(db, body.location_id, body.product_id)
    free = balance.on_hand_qty - reserved_quantity(db, body.location_id, body.product_id)
    if body.quantity > free:
        raise problem(409, "OFFLINE_STOCK_UNAVAILABLE", "Le stock libre est insuffisant pour cette attribution.")
    identity = (body.device_id, body.register_id, body.location_id, body.product_id)
    quota = db.get(OfflineStockQuota, identity)
    if quota is None:
        quota = OfflineStockQuota(
            device_id=body.device_id, register_id=body.register_id, location_id=body.location_id,
            product_id=body.product_id, granted_qty=body.quantity, used_qty=Decimal(0),
        )
        db.add(quota)
    elif quota.granted_qty + body.quantity > MAX_QTY:
        raise problem(422, "OFFLINE_QUOTA_RANGE", "Le cumul du quota dépasse la capacité du journal.")
    else:
        quota.granted_qty += body.quantity
    audit(
        db, actor, "offline_stock.granted", body.device_id,
        register_id=body.register_id, product_id=str(body.product_id), location_id=str(body.location_id),
        quantity=str(body.quantity),
    )
    result = QuotaView.model_validate(quota)
    replay.result = result.model_dump(mode="json")
    db.commit()
    return result


def spend_quota(
    db: Session, device_id: UUID, register_id: str, lines: list[tuple[UUID, UUID, Decimal]],
) -> None:
    required: dict[tuple[UUID, UUID], Decimal] = defaultdict(Decimal)
    for location_id, product_id, quantity in lines:
        required[location_id, product_id] += quantity
    for (location_id, product_id), quantity in required.items():
        quota = db.get(OfflineStockQuota, (device_id, register_id, location_id, product_id))
        if quota is None or quota.granted_qty - quota.used_qty < quantity:
            raise problem(409, "OFFLINE_QUOTA_EXCEEDED", "Le quota de cette caisse est insuffisant pour cette vente.")
        quota.used_qty += quantity
    # Release the consumed part of the reservation before posting the stock movements.
    db.flush()
