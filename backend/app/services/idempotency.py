import json
from hashlib import sha256
from typing import Annotated
from uuid import UUID

from fastapi import Header
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.errors import problem
from app.models import IdempotencyKey, User


RequestKey = Annotated[UUID, Header(alias="Idempotency-Key")]


def claim(
    db: Session, actor: User, operation: str, key: UUID, payload: dict
) -> IdempotencyKey:
    fingerprint = sha256(json.dumps(payload, sort_keys=True).encode("utf-8")).hexdigest()
    row = db.scalar(
        insert(IdempotencyKey)
        .values(
            store_id=actor.store_id,
            operation=operation,
            request_key=key,
            request_hash=fingerprint,
            actor_id=actor.id,
        )
        .on_conflict_do_nothing(index_elements=["store_id", "operation", "request_key"])
        .returning(IdempotencyKey)
    )
    if row is not None:
        return row
    # PostgreSQL attend le commit de la requête concurrente sur la clé unique.
    previous = db.get(IdempotencyKey, (actor.store_id, operation, key))
    if previous is None or previous.actor_id != actor.id or previous.request_hash != fingerprint:
        raise problem(409, "REPLAY_CONFLICT", "Cette clé correspond à une autre opération.")
    if previous.result is None:
        raise RuntimeError("Résultat d’une opération confirmée introuvable.")
    return previous

