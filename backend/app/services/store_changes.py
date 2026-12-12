from datetime import datetime, timezone
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import OutboxEvent, Store, User


def lock_store(db: Session, store_id: UUID) -> Store:
    # Hold the store lock until commit so another operation cannot publish
    # a later position while this operation is still invisible to readers.
    # FOR NO KEY UPDATE also allows idempotency claims to reference the store.
    return db.scalars(select(Store).where(Store.id == store_id).with_for_update(key_share=True)).one()


def publish_change(
    db: Session, store: Store, actor: User, operation: dict, *, sale_id: UUID | None = None,
) -> OutboxEvent:
    operation_id = UUID(operation["id"])
    store.sync_position += 1
    event = OutboxEvent(
        id=operation_id,
        store_id=store.id,
        event_type="store.operation",
        aggregate_id=sale_id or operation_id,
        store_position=store.sync_position,
        occurred_at=datetime.now(timezone.utc),
        payload={"actor": actor.display_name, "operation": operation},
    )
    db.add(event)
    return event
