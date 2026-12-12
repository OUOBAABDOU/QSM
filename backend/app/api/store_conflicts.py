from datetime import datetime, timezone
from json import dumps
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter
from pydantic import BaseModel, ConfigDict, Field, JsonValue, StringConstraints, field_validator
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert

from app.api.auth import Owner
from app.api.device_sync_access import SyncActor
from app.api.devices import _device_view
from app.db import Db
from app.errors import problem
from app.models import StoreDevice, StoreSyncConflict
from app.schemas import RequestBody
from app.services.events import audit


router = APIRouter(tags=["Conflits de synchronisation"])
Decision = Literal["RETRY", "RESOLVED"]
Note = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=800)]


class ConflictReport(RequestBody):
    id: UUID
    operation_id: UUID
    direction: Literal["OUTGOING", "INCOMING"]
    reference: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=240)]
    author: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)]
    reason: Note
    evidence: dict[str, JsonValue] = Field(max_length=8)
    retryable: bool = False

    @field_validator("evidence")
    @classmethod
    def validate_evidence(cls, evidence: dict) -> dict:
        if len(dumps(evidence, ensure_ascii=False).encode("utf-8")) > 512_000:
            raise ValueError("Les données du conflit dépassent la taille du journal.")
        return evidence


class ConflictExchange(RequestBody):
    store_id: UUID
    reports: list[ConflictReport] = Field(default_factory=list, max_length=40)
    awaiting: list[UUID] = Field(default_factory=list, max_length=200)


class DecisionInput(RequestBody):
    decision: Decision
    note: Note


class Verdict(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    decision: Decision
    decision_note: str
    decided_at: datetime


class ConflictView(ConflictReport):
    model_config = ConfigDict(from_attributes=True)
    device_id: UUID
    device_name: str
    reported_at: datetime
    decision: Decision | None
    decision_note: str | None
    decided_at: datetime | None


class ExchangeResult(BaseModel):
    confirmed: list[UUID]
    decisions: list[Verdict]


@router.post("/devices/{device_id}/conflicts/exchange", response_model=ExchangeResult)
def exchange(device_id: UUID, body: ConflictExchange, actor: SyncActor, db: Db) -> ExchangeResult:
    link = _device_view(db, device_id, actor)
    if body.store_id != link.store_id:
        raise problem(409, "OTHER_STORE", "Cette adresse correspond à un autre magasin.")
    for report in body.reports:
        data = report.model_dump()
        data["retryable"] = report.direction == "OUTGOING" and report.retryable
        saved = db.scalar(
            insert(StoreSyncConflict)
            .values(store_id=link.store_id, device_id=device_id, reported_by=actor.id, **data)
            .on_conflict_do_nothing(index_elements=[StoreSyncConflict.id])
            .returning(StoreSyncConflict.id)
        )
        if saved is None:
            previous = db.get(StoreSyncConflict, report.id)
            if previous is None or previous.device_id != device_id or any(
                getattr(previous, key) != value for key, value in data.items()
            ):
                raise problem(409, "STORE_CONFLICT_ID_USED", "Ce numéro de signalement est déjà utilisé.")
        else:
            audit(
                db, actor, "store.conflict_reported", report.id,
                operation_id=str(report.operation_id), device_id=str(device_id), direction=report.direction,
            )
    confirmed = [item.id for item in body.reports]
    decisions = db.scalars(select(StoreSyncConflict).where(
        StoreSyncConflict.store_id == link.store_id, StoreSyncConflict.device_id == device_id,
        StoreSyncConflict.id.in_([*body.awaiting, *confirmed]), StoreSyncConflict.decision.is_not(None),
    )).all()
    result = ExchangeResult(confirmed=confirmed, decisions=[Verdict.model_validate(item) for item in decisions])
    db.commit()
    return result


@router.get("/store-conflicts", response_model=list[ConflictView])
def list_conflicts(actor: Owner, db: Db) -> list[ConflictView]:
    rows = db.execute(
        select(StoreSyncConflict, StoreDevice.name).join(StoreDevice)
        .where(StoreSyncConflict.store_id == actor.store_id)
        .order_by(StoreSyncConflict.decision.is_not(None), StoreSyncConflict.reported_at.desc())
        .limit(200)
    ).all()
    return [
        ConflictView(
            id=case.id, operation_id=case.operation_id, direction=case.direction, reference=case.reference,
            author=case.author, reason=case.reason, evidence=case.evidence, retryable=case.retryable,
            device_id=case.device_id, device_name=name, reported_at=case.reported_at,
            decision=case.decision, decision_note=case.decision_note, decided_at=case.decided_at,
        )
        for case, name in rows
    ]


@router.post("/store-conflicts/{conflict_id}/decision", response_model=Verdict)
def decide(conflict_id: UUID, body: DecisionInput, actor: Owner, db: Db) -> Verdict:
    case = db.scalar(
        select(StoreSyncConflict)
        .where(StoreSyncConflict.id == conflict_id, StoreSyncConflict.store_id == actor.store_id)
        .with_for_update()
    )
    if case is None:
        raise problem(404, "STORE_CONFLICT_NOT_FOUND", "Ce signalement est introuvable.")
    if case.decision is not None:
        if (case.decision, case.decision_note) != (body.decision, body.note):
            raise problem(409, "STORE_CONFLICT_DECIDED", "Une décision figure déjà au journal pour ce conflit.")
        return Verdict.model_validate(case)
    if body.decision == "RETRY" and not case.retryable:
        raise problem(409, "STORE_CONFLICT_MANUAL_REVIEW", "Cette opération demande un rapprochement manuel.")
    case.decision = body.decision
    case.decision_note = body.note
    case.decided_by = actor.id
    case.decided_at = datetime.now(timezone.utc)
    audit(
        db, actor, "store.conflict_decided", conflict_id, decision=body.decision, note=body.note,
        operation_id=str(case.operation_id), device_id=str(case.device_id),
    )
    result = Verdict.model_validate(case)
    db.commit()
    return result
