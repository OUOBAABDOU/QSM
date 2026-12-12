from datetime import datetime, timezone
from decimal import Decimal, localcontext
from uuid import UUID

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.api.cash import load_session, require_open
from app.api.products import product_view, rounded_minor
from app.errors import problem
from app.models import Payment, ProductCode, Sale, SaleLine, StockOperation, User
from app.schemas import (
    MAX_MINOR,
    MAX_QTY,
    CashConfirmation,
    PaymentView,
    SaleLineView,
    SaleLinesInput,
    SaleReceipt,
    SaleView,
)
from app.services.events import audit, emit
from app.services.idempotency import claim
from app.services.stock import load_product, lock_balance, post_movement
from app.services.store_changes import lock_store, publish_change


def load_sale(db: Session, actor: User, sale_id: UUID, *, lock: bool = False) -> Sale:
    query = select(Sale).where(Sale.id == sale_id, Sale.store_id == actor.store_id)
    if lock:
        query = query.with_for_update()
    sale = db.scalar(query)
    if sale is None:
        raise problem(404, "SALE_NOT_FOUND", "Vente introuvable.")
    return sale


def load_lines(db: Session, sale_id: UUID) -> list[SaleLine]:
    return list(db.scalars(select(SaleLine).where(SaleLine.sale_id == sale_id).order_by(SaleLine.position)))


def require_draft(sale: Sale, version: int) -> None:
    if sale.status != "DRAFT":
        raise problem(409, "SALE_ALREADY_CONFIRMED", "Cette vente est déjà confirmée.")
    if sale.version != version:
        raise problem(409, "SALE_VERSION_CHANGED", "Le panier a changé. Recharge son contenu.")


def sale_view(sale: Sale, lines: list[SaleLine]) -> SaleView:
    return SaleView(
        id=sale.id, version=sale.version, status=sale.status, total_minor=sale.total_minor,
        lines=[SaleLineView.model_validate(line) for line in lines],
    )


def receipt_view(sale: Sale, lines: list[SaleLine], payment: Payment) -> SaleReceipt:
    return SaleReceipt(
        **sale_view(sale, lines).model_dump(),
        confirmed_by=sale.confirmed_by,
        confirmed_at=sale.confirmed_at,
        payment=PaymentView(
            id=payment.id,
            method=payment.method,
            amount_minor=payment.amount_minor,
            received_minor=payment.received_minor,
            change_minor=payment.received_minor - payment.amount_minor,
        ),
    )


def set_lines(db: Session, actor: User, sale: Sale, body: SaleLinesInput) -> list[SaleLine]:
    require_draft(sale, body.expected_version)
    session, _ = load_session(db, actor.store_id, sale.cash_session_id, lock=True)
    require_open(session)
    lines: list[SaleLine] = []
    for position, item in enumerate(body.lines):
        product = load_product(db, actor.store_id, item.product_id)
        code = None
        if item.code is not None:
            code = db.scalar(
                select(ProductCode).where(
                    ProductCode.store_id == actor.store_id,
                    ProductCode.product_id == product.id,
                    ProductCode.code == item.code,
                )
            )
            if code is None:
                raise problem(422, "CODE_PRODUCT_MISMATCH", "Ce code ne correspond pas à la référence.")
        offer = product_view(product, code)
        with localcontext() as context:
            context.prec = 48
            stock_qty = item.quantity * offer.stock_factor
            if stock_qty > MAX_QTY or stock_qty.quantize(Decimal("0.000001")) != stock_qty:
                raise problem(422, "QUANTITY_OUT_OF_RANGE", "Conversion de quantité incompatible avec l’unité de stock.")
            line_total = rounded_minor(offer.unit_price_minor * item.quantity)
        lines.append(
            SaleLine(
                sale_id=sale.id, position=position, product_id=product.id, product_code=offer.code,
                sku=product.sku, product_name=product.name, unit=offer.unit,
                quantity=item.quantity, stock_factor=offer.stock_factor, stock_qty=stock_qty,
                unit_price_minor=offer.unit_price_minor, line_total_minor=line_total,
            )
        )
    total = sum(line.line_total_minor for line in lines)
    if total > MAX_MINOR:
        raise problem(422, "AMOUNT_OUT_OF_RANGE", "Le total dépasse la capacité de la caisse.")
    db.execute(delete(SaleLine).where(SaleLine.sale_id == sale.id))
    db.add_all(lines)
    sale.total_minor = total
    sale.version += 1
    return lines


def confirm(
    db: Session, actor: User, sale_id: UUID, key: UUID, body: CashConfirmation
) -> SaleReceipt:
    replay = claim(db, actor, "sale.confirm", key, {"sale_id": str(sale_id), **body.model_dump()})
    if replay.result is not None:
        return SaleReceipt.model_validate(replay.result)

    store = lock_store(db, actor.store_id)
    sale = load_sale(db, actor, sale_id, lock=True)
    require_draft(sale, body.expected_version)
    session, _ = load_session(db, actor.store_id, sale.cash_session_id, lock=True)
    require_open(session)
    lines = load_lines(db, sale.id)
    if not lines or sale.total_minor <= 0:
        raise problem(422, "EMPTY_SALE", "Ajoute des articles dont le total est positif.")
    if body.received_minor < sale.total_minor:
        raise problem(422, "PAYMENT_INSUFFICIENT", "Les espèces reçues sont inférieures au total.")

    product_ids = sorted({line.product_id for line in lines})
    balances = {
        product_id: lock_balance(db, sale.location_id, product_id) for product_id in product_ids
    }
    operation = StockOperation(
        store_id=actor.store_id, kind="SALE", sale_id=sale.id, actor_id=actor.id, reason="Vente validée"
    )
    db.add(operation)
    db.flush()
    movements = [
        post_movement(
            db, balances[line.product_id], operation.id, -line.stock_qty, sale_line_id=line.id
        )
        for line in lines
    ]
    payment = Payment(
        sale_id=sale.id, method="CASH", amount_minor=sale.total_minor,
        received_minor=body.received_minor, recorded_by=actor.id,
    )
    db.add(payment)
    sale.status = "CONFIRMED"
    sale.confirmed_at = datetime.now(timezone.utc)
    sale.confirmed_by = actor.id
    sale.version += 1
    db.flush()
    for movement in movements:
        emit(
            db, actor, "stock.movement_posted", movement.id,
            sale_id=str(sale.id), product_id=str(movement.product_id),
            location_id=str(movement.location_id), delta_qty=str(movement.delta_qty),
        )
    audit(
        db, actor, "sale.confirmed", sale.id,
        payment_id=str(payment.id), cash_session_id=str(session.id), amount_minor=sale.total_minor,
    )
    emit(db, actor, "sale.confirmed", sale.id, cash_session_id=str(session.id), total_minor=sale.total_minor)
    emit(db, actor, "payment.recorded", payment.id, sale_id=str(sale.id), amount_minor=payment.amount_minor)
    publish_change(db, store, actor, {
        "id": str(sale.id),
        "kind": "SALE",
        "reference": f"Vente {sale.id}",
        "total_minor": sale.total_minor,
        "stock": [
            {"product_id": str(movement.product_id), "location_id": str(movement.location_id),
             "quantity": str(movement.delta_qty)}
            for movement in movements
        ],
        "payments": [{"id": str(payment.id), "method": "cash", "amount_minor": payment.amount_minor}],
    })
    receipt = receipt_view(sale, lines, payment)
    replay.result = receipt.model_dump(mode="json")
    db.commit()
    return receipt

