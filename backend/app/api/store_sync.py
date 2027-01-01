from datetime import datetime
from decimal import Decimal, ROUND_HALF_UP
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Query
from pydantic import BaseModel, Field, StringConstraints
from sqlalchemy import select

from app.api.device_sync_access import SyncActor
from app.api.devices import _device_view
from app.api.offline_stock import RegisterId, spend_quota
from app.db import Db
from app.errors import problem
from app.models import OutboxEvent, StockOperation, Store
from app.schemas import MAX_MINOR, MinorAmount, Quantity, RequestBody
from app.services.events import audit
from app.services.idempotency import claim
from app.services.stock import load_location, load_product, lock_balance, post_movement
from app.services.store_changes import lock_store, publish_change


router = APIRouter(prefix="/devices/{device_id}", tags=["Opérations du magasin"])


class SharedMovement(RequestBody):
    product_id: UUID
    location_id: UUID
    quantity: Quantity


class SharedPayment(RequestBody):
    id: UUID
    method: Literal["cash", "mobile_money", "card", "bank_transfer", "other"]
    amount_minor: Annotated[int, Field(strict=True, gt=0, le=MAX_MINOR)]


class ConsignmentCreditApplication(RequestBody):
    id: UUID
    customer_id: UUID
    amount_minor: Annotated[int, Field(strict=True, gt=0, le=MAX_MINOR)]
    payment_entry_id: UUID | None = None


class ConsignmentReturn(RequestBody):
    consignment_line_id: UUID
    sale_id: UUID
    quantity: Annotated[Quantity, Field(gt=0)]
    amount_minor: Annotated[int, Field(strict=True, gt=0, le=MAX_MINOR)]
    settlement: Literal["cash", "account"]
    payment_method: Literal["cash", "mobile_money", "card", "bank_transfer", "other"] | None = None
    credit_minor: MinorAmount = 0
    writeoff_minor: MinorAmount = 0
    credit_entry_id: UUID | None = None
    writeoff_entry_id: UUID | None = None
    reason: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=500)]


class SharedOperation(RequestBody):
    id: UUID
    kind: Literal["RECEIPT", "SALE", "PAYMENT", "ADJUSTMENT", "TRANSFER", "DELIVERY", "CONSIGNMENT"]
    reference: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=240)]
    stock: list[SharedMovement] = Field(default_factory=list, max_length=500)
    payments: list[SharedPayment] = Field(default_factory=list, max_length=50)
    total_minor: MinorAmount | None = None
    sale_id: UUID | None = None
    document: dict[str, Any] | None = None
    delivery: dict[str, Any] | None = None
    consignment_return: ConsignmentReturn | None = None
    consignment_credit_application: ConsignmentCreditApplication | None = None


class OfflineSale(RequestBody):
    device_id: UUID
    register_id: RegisterId


class DeviceOperation(SharedOperation):
    store_id: UUID
    offline_sale: OfflineSale | None = None


class StoreChange(BaseModel):
    position: int
    accepted_at: datetime
    actor: str
    operation: SharedOperation


class StoreChanges(BaseModel):
    changes: list[StoreChange]
    has_more: bool


def _view(event: OutboxEvent, *, show_payments: bool = True) -> StoreChange:
    operation = event.payload["operation"]
    if not show_payments:
        operation = {
            **operation,
            "payments": [],
            "total_minor": None,
            "sale_id": None,
            "document": None,
            "delivery": None,
        }
        operation.pop("consignment_return", None)
        operation.pop("consignment_credit_application", None)
        if operation["kind"] == "PAYMENT":
            operation["reference"] = "Encaissement"
    return StoreChange(
        position=event.store_position, accepted_at=event.occurred_at,
        actor=event.payload["actor"], operation=operation,
    )


def _paid(body: SharedOperation) -> int:
    return sum(payment.amount_minor for payment in body.payments)


def _check_operation(body: DeviceOperation, role: str) -> None:
    if body.kind == "RECEIPT":
        required = "STOCK_KEEPER"
        valid = (
            body.stock and all(line.quantity > 0 for line in body.stock)
            and not body.payments and body.total_minor is None and body.sale_id is None
        )
    elif body.kind == "SALE":
        required = "CASHIER"
        valid = (
            body.stock and all(line.quantity < 0 for line in body.stock)
            and body.total_minor is not None and _paid(body) <= body.total_minor and body.sale_id is None
        )
        if body.consignment_credit_application is not None:
            application = body.consignment_credit_application
            valid = valid and body.document is not None \
                and body.document.get("customer_id") == str(application.customer_id) \
                and application.amount_minor <= body.total_minor - _paid(body)
    elif body.kind == "PAYMENT":
        required = "CASHIER"
        valid = not body.stock and len(body.payments) == 1 and body.total_minor is None
    elif body.kind == "TRANSFER":
        required = "STOCK_KEEPER"
        net: dict[UUID, Decimal] = {}
        for line in body.stock:
            net[line.product_id] = net.get(line.product_id, Decimal(0)) + line.quantity
        valid = (
            body.stock
            and all(line.quantity != 0 for line in body.stock)
            and not body.payments
            and body.total_minor is None
            and body.sale_id is None
            and any(line.quantity > 0 for line in body.stock)
            and any(line.quantity < 0 for line in body.stock)
            and all(quantity == 0 for quantity in net.values())
        )
    elif body.kind == "ADJUSTMENT":
        required = "STOCK_KEEPER"
        valid = (
            body.stock
            and all(line.quantity != 0 for line in body.stock)
            and not body.payments
            and body.total_minor is None
            and body.sale_id is None
        )
    elif body.kind == "DELIVERY":
        required = "CASHIER"
        valid = (
            not body.stock
            and not body.payments
            and body.total_minor is None
            and body.sale_id is None
            and body.delivery is not None
        )
    elif body.kind == "CONSIGNMENT":
        required = "CASHIER"
        returned = body.consignment_return
        valid = (
            not body.stock and not body.payments and body.total_minor is None
            and body.delivery is None and body.document is None
            and body.consignment_credit_application is None
            and returned is not None and body.sale_id == returned.sale_id
        )
        if returned is not None:
            if returned.settlement == "cash":
                valid = valid and returned.payment_method is not None \
                    and returned.credit_minor == 0 and returned.writeoff_minor == 0
            else:
                valid = valid and returned.credit_minor + returned.writeoff_minor == returned.amount_minor \
                    and (returned.credit_minor == 0 or returned.credit_entry_id is not None) \
                    and (returned.writeoff_minor == 0 or returned.writeoff_entry_id is not None)
    else:
        raise problem(422, "INVALID_STORE_OPERATION", "Cette opération ne peut pas être envoyée par un appareil.")
    if role not in ({"OWNER", required, "MANAGER"} if body.kind == "CONSIGNMENT" else {"OWNER", required}):
        raise problem(403, "STORE_OPERATION_DENIED", "Le compte associé ne peut pas publier cette opération.")
    if (
        not valid
        or (body.offline_sale is not None and body.kind != "SALE")
        or (body.document is not None and body.kind != "SALE")
        or (body.delivery is not None and body.kind != "DELIVERY")
        or (body.consignment_return is not None and body.kind != "CONSIGNMENT")
        or (body.consignment_credit_application is not None and body.kind != "SALE")
        or len({payment.id for payment in body.payments}) != len(body.payments)
    ):
        raise problem(422, "INVALID_STORE_OPERATION", "Les mouvements ou les règlements de cette opération sont invalides.")


def _check_consignment_return(db: Db, store: Store, body: SharedOperation) -> None:
    returned = body.consignment_return
    if body.kind != "CONSIGNMENT" or returned is None:
        return
    related = db.scalars(
        select(OutboxEvent).where(
            OutboxEvent.store_id == store.id,
            OutboxEvent.aggregate_id == returned.sale_id,
            OutboxEvent.store_position.is_not(None),
        ).order_by(OutboxEvent.store_position)
    ).all()
    sale = next((event for event in related
                 if event.id == returned.sale_id
                 and event.payload["operation"]["kind"] == "SALE"), None)
    if sale is None:
        raise problem(409, "STORE_SALE_MISSING", "La vente doit être synchronisée avant son retour de consigne.")
    document = sale.payload["operation"].get("document") or {}
    line = next((item for item in document.get("lines", [])
                 if item.get("consignment_id") == str(returned.consignment_line_id)), None)
    if line is None:
        raise problem(409, "CONSIGNMENT_LINE_MISSING", "Le contenant n’existe pas sur la vente synchronisée.")
    sold = Decimal(str(line.get("consignment_units_sold", 0)))
    original = int(line.get("consignment_amount_minor", 0))
    if sold <= 0 or original <= 0:
        raise problem(409, "CONSIGNMENT_LINE_INVALID", "La consigne de cette ligne de vente est invalide.")
    previous = [event.payload["operation"].get("consignment_return")
                for event in related
                if event.payload["operation"]["kind"] == "CONSIGNMENT"]
    previous = [item for item in previous if item and item.get("consignment_line_id") == str(returned.consignment_line_id)]
    previous_quantity = sum((Decimal(str(item["quantity"])) for item in previous), Decimal(0))
    if previous_quantity + returned.quantity > sold:
        raise problem(409, "CONSIGNMENT_RETURN_EXCESS", "Le retour dépasse le nombre de contenants vendus.")
    def rounded(quantity: Decimal) -> int:
        return int((Decimal(original) * quantity / sold).quantize(Decimal("1"), rounding=ROUND_HALF_UP))
    expected = rounded(previous_quantity + returned.quantity) - rounded(previous_quantity)
    if returned.amount_minor != expected:
        raise problem(409, "CONSIGNMENT_AMOUNT_INVALID", "Le montant du retour de consigne est incohérent.")


def _check_payments(db: Db, store: Store, body: SharedOperation) -> None:
    for payment in body.payments:
        duplicate = db.scalar(
            select(OutboxEvent.id).where(
                OutboxEvent.store_id == store.id, OutboxEvent.store_position.is_not(None),
                OutboxEvent.payload.contains({"operation": {"payments": [{"id": str(payment.id)}]}}),
            ).limit(1)
        )
        if duplicate is not None:
            raise problem(409, "PAYMENT_ALREADY_SHARED", "Cet encaissement figure déjà dans le journal du magasin.")
    if body.sale_id is None:
        return
    related = db.scalars(
        select(OutboxEvent).where(
            OutboxEvent.store_id == store.id, OutboxEvent.aggregate_id == body.sale_id,
            OutboxEvent.store_position.is_not(None),
        )
    ).all()
    sale = next((event for event in related if event.id == body.sale_id
                 and event.payload["operation"]["kind"] == "SALE"), None)
    if sale is None:
        raise problem(409, "STORE_SALE_MISSING", "Envoie la vente au magasin avant son règlement.")
    application = sale.payload["operation"].get("consignment_credit_application") or {}
    already_paid = sum(p["amount_minor"] for event in related for p in event.payload["operation"]["payments"])
    already_paid += application.get("amount_minor", 0)
    if already_paid + _paid(body) > sale.payload["operation"]["total_minor"]:
        raise problem(409, "STORE_PAYMENT_EXCESS", "Les règlements partagés dépassent le total de cette vente.")


@router.post("/operations", response_model=StoreChange)
def submit_operation(
    device_id: UUID,
    body: DeviceOperation,
    actor: SyncActor,
    db: Db,
) -> StoreChange:
    _device_view(db, device_id, actor)
    if body.store_id != actor.store_id:
        raise problem(409, "OTHER_STORE", "Cette adresse correspond à un autre magasin.")
    _check_operation(body, actor.role)
    payload = body.model_dump(mode="json", exclude={"store_id", "offline_sale"})
    offline = body.offline_sale
    fingerprint = payload if offline is None else {**payload, "offline_sale": offline.model_dump(mode="json")}
    replay = claim(db, actor, "store.operation", body.id, fingerprint)
    if replay.result is not None:
        return StoreChange.model_validate(replay.result)
    store = lock_store(db, actor.store_id)
    if db.get(OutboxEvent, body.id) is not None:
        raise problem(409, "STORE_OPERATION_ID_USED", "Cet identifiant d’opération est déjà utilisé.")
    _check_payments(db, store, body)
    _check_consignment_return(db, store, body)
    if offline is not None:
        if offline.device_id != device_id:
            raise problem(409, "OFFLINE_DEVICE_CHANGED", "La vente a utilisé le quota d’un autre appareil.")
        spend_quota(db, device_id, offline.register_id, [
            (line.location_id, line.product_id, -line.quantity) for line in body.stock
        ])
    if body.stock:
        operation = StockOperation(
            store_id=store.id,
            kind={"RECEIPT": "RECEIPT", "SALE": "SYNC_SALE", "TRANSFER": "SYNC_TRANSFER", "ADJUSTMENT": "ADJUSTMENT"}[body.kind],
            actor_id=actor.id, reason=body.reference,
        )
        db.add(operation)
        db.flush()
        for line in body.stock:
            load_location(db, store.id, line.location_id)
            load_product(db, store.id, line.product_id)
            balance = lock_balance(db, line.location_id, line.product_id)
            post_movement(db, balance, operation.id, line.quantity)
    event = publish_change(db, store, actor, payload, sale_id=body.sale_id)
    audit(db, actor, "store.operation_shared", body.id, device_id=str(device_id), kind=body.kind)
    db.flush()
    result = _view(event)
    replay.result = result.model_dump(mode="json")
    db.commit()
    return result


@router.get("/changes", response_model=StoreChanges)
def get_changes(
    device_id: UUID,
    actor: SyncActor,
    db: Db,
    store_id: UUID,
    after: int = Query(default=0, ge=0, le=2**63 - 1),
    limit: int = Query(default=100, ge=1, le=200),
) -> StoreChanges:
    link = _device_view(db, device_id, actor)
    if store_id != link.store_id:
        raise problem(409, "OTHER_STORE", "Cette adresse correspond à un autre magasin.")
    position = db.scalar(select(Store.sync_position).where(Store.id == link.store_id))
    if after > position:
        raise problem(409, "STORE_CURSOR_CHANGED", "Le journal du magasin a reculé. Vérifie la base de référence.")
    rows = db.scalars(
        select(OutboxEvent)
        .where(OutboxEvent.store_id == link.store_id, OutboxEvent.store_position > after)
        .order_by(OutboxEvent.store_position)
        .limit(limit + 1)
    ).all()
    return StoreChanges(
        changes=[_view(row, show_payments=actor.role in {"OWNER", "CASHIER"}) for row in rows[:limit]],
        has_more=len(rows) > limit,
    )
