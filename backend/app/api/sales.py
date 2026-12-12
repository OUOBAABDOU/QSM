from uuid import UUID

from fastapi import APIRouter
from sqlalchemy import select

from app.api.auth import Cashier
from app.api.cash import load_session, require_open
from app.db import Db
from app.models import Payment, Sale
from app.schemas import CashConfirmation, SaleCreate, SaleLinesInput, SaleReceipt, SaleView
from app.services.idempotency import RequestKey
from app.services.sales import confirm, load_lines, load_sale, receipt_view, sale_view, set_lines


router = APIRouter(prefix="/sales", tags=["Ventes"])


@router.post("", status_code=201, response_model=SaleView)
def create_sale(body: SaleCreate, actor: Cashier, db: Db) -> SaleView:
    session, location = load_session(db, actor.store_id, body.cash_session_id, lock=True)
    require_open(session)
    sale = Sale(
        store_id=actor.store_id, location_id=location.id,
        cash_session_id=session.id, created_by=actor.id,
    )
    db.add(sale)
    db.flush()
    result = sale_view(sale, [])
    db.commit()
    return result


@router.get("/{sale_id}", response_model=SaleReceipt | SaleView)
def get_sale(sale_id: UUID, actor: Cashier, db: Db) -> SaleReceipt | SaleView:
    sale = load_sale(db, actor, sale_id, lock=True)
    lines = load_lines(db, sale_id)
    if sale.status == "CONFIRMED":
        payment = db.scalars(select(Payment).where(Payment.sale_id == sale_id)).one()
        return receipt_view(sale, lines, payment)
    return sale_view(sale, lines)


@router.put("/{sale_id}/lines", response_model=SaleView)
def replace_lines(sale_id: UUID, body: SaleLinesInput, actor: Cashier, db: Db) -> SaleView:
    sale = load_sale(db, actor, sale_id, lock=True)
    lines = set_lines(db, actor, sale, body)
    result = sale_view(sale, lines)
    db.commit()
    return result


@router.post("/{sale_id}/confirm", response_model=SaleReceipt)
def confirm_sale(sale_id: UUID, body: CashConfirmation, key: RequestKey, actor: Cashier, db: Db) -> SaleReceipt:
    return confirm(db, actor, sale_id, key, body)

