from decimal import Decimal
from uuid import UUID

from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.errors import problem
from app.models import Location, OfflineStockQuota, Product, StockBalance, StockMovement
from app.schemas import MAX_QTY


def load_location(db: Session, store_id: UUID, location_id: UUID) -> Location:
    location = db.scalar(select(Location).where(Location.id == location_id, Location.store_id == store_id))
    if location is None:
        raise problem(404, "LOCATION_NOT_FOUND", "Emplacement introuvable.")
    return location


def load_product(db: Session, store_id: UUID, product_id: UUID) -> Product:
    product = db.scalar(
        select(Product).where(Product.id == product_id, Product.store_id == store_id, Product.active.is_(True))
    )
    if product is None:
        raise problem(404, "PRODUCT_NOT_FOUND", "Produit introuvable ou inactif.")
    return product


def lock_balance(db: Session, location_id: UUID, product_id: UUID) -> StockBalance:
    db.execute(
        insert(StockBalance)
        .values(location_id=location_id, product_id=product_id)
        .on_conflict_do_nothing(index_elements=["location_id", "product_id"])
    )
    return db.scalars(
        select(StockBalance)
        .where(StockBalance.location_id == location_id, StockBalance.product_id == product_id)
        .with_for_update()
    ).one()


def reserved_quantity(db: Session, location_id: UUID, product_id: UUID) -> Decimal:
    return db.scalar(
        select(func.coalesce(func.sum(OfflineStockQuota.granted_qty - OfflineStockQuota.used_qty), 0))
        .where(OfflineStockQuota.location_id == location_id, OfflineStockQuota.product_id == product_id)
    )


def post_movement(
    db: Session,
    balance: StockBalance,
    operation_id: UUID,
    delta: Decimal,
    *,
    sale_line_id: UUID | None = None,
) -> StockMovement:
    remaining = balance.on_hand_qty + delta
    if remaining < 0:
        raise problem(409, "INSUFFICIENT_STOCK", "Le stock disponible est insuffisant pour cette opération.")
    if delta < 0 and remaining < reserved_quantity(db, balance.location_id, balance.product_id):
        raise problem(409, "STOCK_RESERVED_OFFLINE", "Cette quantité est réservée aux caisses pour leurs ventes hors réseau.")
    if remaining > MAX_QTY:
        raise problem(422, "QUANTITY_OUT_OF_RANGE", "La quantité dépasse la capacité du stock.")
    balance.on_hand_qty = remaining
    movement = StockMovement(
        operation_id=operation_id,
        location_id=balance.location_id,
        product_id=balance.product_id,
        sale_line_id=sale_line_id,
        delta_qty=delta,
    )
    db.add(movement)
    return movement

