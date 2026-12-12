from uuid import UUID

from sqlalchemy.orm import Session

from app.models import AuditEvent, OutboxEvent, User


def audit(db: Session, actor: User, action: str, entity_id: UUID, **details) -> None:
    db.add(
        AuditEvent(
            store_id=actor.store_id,
            actor_id=actor.id,
            action=action,
            entity_id=entity_id,
            details=details,
        )
    )


def emit(db: Session, actor: User, event_type: str, aggregate_id: UUID, **payload) -> None:
    db.add(
        OutboxEvent(
            store_id=actor.store_id,
            event_type=event_type,
            aggregate_id=aggregate_id,
            payload={"actor_id": str(actor.id), **payload},
        )
    )

