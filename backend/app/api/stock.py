from decimal import Decimal
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Query
from sqlalchemy import and_, func, or_, select

from app.api.auth import Actor, StockManager
from app.db import Db
from app.errors import problem
from app.models import Location, Product, ProductCode, StockBalance, StockMovement, StockOperation
from app.schemas import AdjustmentView, StockAdjustment, StockLevel, StockLocation, StockPage, StockView
from app.services.events import audit, emit
from app.services.idempotency import RequestKey, claim
from app.services.stock import load_location, load_product, lock_balance, post_movement
from app.services.store_changes import lock_store, publish_change


router = APIRouter(prefix="/stock", tags=["Stock"])


@router.get("", response_model=StockView)
def stock(location_id: UUID, product_id: UUID, actor: Actor, db: Db) -> StockView:
    load_location(db, actor.store_id, location_id)
    load_product(db, actor.store_id, product_id)
    balance = db.get(StockBalance, (location_id, product_id))
    return StockView(
        location_id=location_id,
        product_id=product_id,
        on_hand_qty=balance.on_hand_qty if balance else Decimal(0),
    )


@router.get("/levels", response_model=StockPage)
def levels(
    actor: Actor,
    db: Db,
    location_id: UUID | None = None,
    q: Annotated[str, Query(max_length=160)] = "",
    limit: Annotated[int, Query(ge=1, le=100)] = 50,
    offset: Annotated[int, Query(ge=0)] = 0,
) -> StockPage:
    if location_id is not None:
        load_location(db, actor.store_id, location_id)
    query = (
        select(
            Product.id.label("product_id"), Product.sku, Product.name, Product.stock_unit,
            Location.id.label("location_id"), Location.name.label("location_name"),
            func.coalesce(StockBalance.on_hand_qty, Decimal(0)).label("on_hand_qty"),
        )
        .select_from(Product)
        .join(Location, Location.store_id == Product.store_id)
        .outerjoin(
            StockBalance,
            and_(StockBalance.product_id == Product.id, StockBalance.location_id == Location.id),
        )
        .where(Product.store_id == actor.store_id, Product.active.is_(True))
    )
    if location_id is not None:
        query = query.where(Location.id == location_id)
    if needle := q.strip():
        matches_code = select(ProductCode.id).where(
            ProductCode.product_id == Product.id,
            ProductCode.store_id == actor.store_id,
            ProductCode.code == needle,
        ).exists()
        query = query.where(or_(
            Product.name.icontains(needle, autoescape=True),
            Product.sku.icontains(needle, autoescape=True),
            matches_code,
        ))
    rows = db.execute(query.order_by(Product.name, Product.id, Location.name, Location.id)
                      .limit(limit + 1).offset(offset)).mappings().all()
    locations = db.scalars(
        select(Location).where(Location.store_id == actor.store_id).order_by(Location.name, Location.id)
    )
    return StockPage(
        locations=[StockLocation.model_validate(location) for location in locations],
        items=[StockLevel.model_validate(row) for row in rows[:limit]],
        has_more=len(rows) > limit,
    )


@router.post("/adjustments", status_code=201, response_model=AdjustmentView)
def adjust(body: StockAdjustment, key: RequestKey, actor: StockManager, db: Db) -> AdjustmentView:
    if body.quantity == 0 or (body.kind != "ADJUSTMENT" and body.quantity < 0):
        raise problem(
            422,
            "INVALID_ADJUSTMENT",
            "Indique une quantité non nulle. Une entrée de stock doit être positive.",
        )
    replay = claim(db, actor, "stock.adjust", key, body.model_dump(mode="json"))
    if replay.result is not None:
        return AdjustmentView.model_validate(replay.result)
    store = lock_store(db, actor.store_id)
    load_location(db, actor.store_id, body.location_id)
    load_product(db, actor.store_id, body.product_id)
    balance = lock_balance(db, body.location_id, body.product_id)
    if body.kind == "OPENING":
        previous = db.scalar(
            select(StockMovement.id)
            .where(StockMovement.location_id == body.location_id, StockMovement.product_id == body.product_id)
            .limit(1)
        )
        if previous is not None:
            raise problem(409, "OPENING_ALREADY_POSTED", "Ce produit a déjà des mouvements à cet emplacement.")
    operation = StockOperation(
        store_id=actor.store_id, kind=body.kind, actor_id=actor.id, reason=body.reason
    )
    db.add(operation)
    db.flush()
    movement = post_movement(db, balance, operation.id, body.quantity)
    db.flush()
    action = "stock.received" if body.kind == "RECEIPT" else "stock.adjusted"
    audit(db, actor, action, operation.id, kind=body.kind, reason=body.reason)
    emit(
        db, actor, "stock.movement_posted", movement.id,
        operation_id=str(operation.id),
        location_id=str(body.location_id),
        product_id=str(body.product_id),
        delta_qty=str(body.quantity),
    )
    publish_change(db, store, actor, {
        "id": str(operation.id),
        "kind": "RECEIPT" if body.kind == "RECEIPT" else "ADJUSTMENT",
        "reference": body.reason,
        "stock": [{
            "product_id": str(body.product_id), "location_id": str(body.location_id),
            "quantity": str(body.quantity),
        }],
        "payments": [],
    })
    result = AdjustmentView(
        operation_id=operation.id,
        location_id=body.location_id,
        product_id=body.product_id,
        on_hand_qty=balance.on_hand_qty,
    )
    replay.result = result.model_dump(mode="json")
    db.commit()
    return result
