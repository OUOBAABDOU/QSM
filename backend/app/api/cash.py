from datetime import datetime, timezone
from uuid import UUID

from fastapi import APIRouter
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.api.auth import Cashier
from app.db import Db
from app.errors import problem
from app.models import CashRegister, CashSession, Location, Payment, Sale
from app.schemas import CashClose, CashOpen, CashSessionView, RegisterView
from app.services.events import audit


router = APIRouter(tags=["Caisse"])


def load_session(db: Session, store_id: UUID, session_id: UUID, *, lock: bool = False):
    query = (
        select(CashSession, Location)
        .join(CashRegister, CashRegister.id == CashSession.register_id)
        .join(Location, Location.id == CashRegister.location_id)
        .where(CashSession.id == session_id, Location.store_id == store_id)
    )
    if lock:
        query = query.with_for_update(of=CashSession)
    row = db.execute(query).one_or_none()
    if row is None:
        raise problem(404, "CASH_SESSION_NOT_FOUND", "Session de caisse introuvable.")
    return row[0], row[1]


def require_open(session: CashSession) -> None:
    if session.closed_at is not None:
        raise problem(409, "CASH_SESSION_CLOSED", "Cette session de caisse est clôturée.")


def cash_session_view(session: CashSession) -> CashSessionView:
    counted, expected = session.counted_minor, session.expected_minor
    return CashSessionView(
        id=session.id,
        register_id=session.register_id,
        opening_minor=session.opening_minor,
        opened_by=session.opened_by,
        opened_at=session.opened_at,
        closed_at=session.closed_at,
        closed_by=session.closed_by,
        counted_minor=counted,
        expected_minor=expected,
        difference_minor=counted - expected if counted is not None and expected is not None else None,
    )


@router.get("/cash-registers", response_model=list[RegisterView])
def registers(actor: Cashier, db: Db) -> list[RegisterView]:
    rows = db.execute(
        select(CashRegister, Location)
        .join(Location, Location.id == CashRegister.location_id)
        .where(Location.store_id == actor.store_id)
        .order_by(Location.name, CashRegister.name)
    )
    return [
        RegisterView(id=register.id, name=register.name, location_id=location.id, location_name=location.name)
        for register, location in rows
    ]


@router.get("/cash-sessions", response_model=list[CashSessionView])
def open_sessions(actor: Cashier, db: Db) -> list[CashSessionView]:
    rows = db.scalars(
        select(CashSession)
        .join(CashRegister, CashRegister.id == CashSession.register_id)
        .join(Location, Location.id == CashRegister.location_id)
        .where(Location.store_id == actor.store_id, CashSession.closed_at.is_(None))
        .order_by(CashSession.opened_at)
    )
    return [cash_session_view(session) for session in rows]


@router.post("/cash-sessions", status_code=201, response_model=CashSessionView)
def open_session(body: CashOpen, actor: Cashier, db: Db) -> CashSessionView:
    register = db.scalar(
        select(CashRegister)
        .join(Location, Location.id == CashRegister.location_id)
        .where(CashRegister.id == body.register_id, Location.store_id == actor.store_id)
        .with_for_update(of=CashRegister)
    )
    if register is None:
        raise problem(404, "REGISTER_NOT_FOUND", "Caisse introuvable.")
    opened = db.scalar(
        select(CashSession.id).where(
            CashSession.register_id == register.id, CashSession.closed_at.is_(None)
        )
    )
    if opened is not None:
        raise problem(409, "CASH_SESSION_ALREADY_OPEN", "Une session est déjà ouverte pour cette caisse.")
    session = CashSession(
        register_id=register.id, opening_minor=body.opening_minor, opened_by=actor.id
    )
    db.add(session)
    db.flush()
    audit(db, actor, "cash.opened", session.id, opening_minor=session.opening_minor)
    result = cash_session_view(session)
    db.commit()
    return result


@router.post("/cash-sessions/{session_id}/close", response_model=CashSessionView)
def close_session(session_id: UUID, body: CashClose, actor: Cashier, db: Db) -> CashSessionView:
    session, _ = load_session(db, actor.store_id, session_id, lock=True)
    require_open(session)
    receipts = db.scalar(
        select(func.coalesce(func.sum(Payment.amount_minor), 0))
        .join(Sale, Sale.id == Payment.sale_id)
        .where(Sale.cash_session_id == session.id, Payment.method == "CASH")
    )
    expected = session.opening_minor + int(receipts)
    if expected > 2**63 - 1:
        raise problem(409, "CASH_AMOUNT_OVERFLOW", "Le solde de la caisse dépasse la capacité de calcul.")
    session.counted_minor = body.counted_minor
    session.expected_minor = expected
    session.closed_by = actor.id
    session.closed_at = datetime.now(timezone.utc)
    audit(db, actor, "cash.closed", session.id, counted_minor=body.counted_minor, expected_minor=expected)
    result = cash_session_view(session)
    db.commit()
    return result
