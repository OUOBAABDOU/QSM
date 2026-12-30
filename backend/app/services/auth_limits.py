from datetime import datetime, timedelta, timezone
from hashlib import sha256

from fastapi import HTTPException, Request
from sqlalchemy import case, delete
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.models import AuthAttemptLimit


def check_auth_limit(db: Session, request: Request, scope: str, limit: int) -> None:
    # Only the peer address supplied by the ASGI server is trusted.
    peer = request.client.host if request.client else "unknown"
    key = sha256(f"{scope}:{peer}".encode()).hexdigest()
    now = datetime.now(timezone.utc)
    expires = now + timedelta(minutes=1)
    expired = AuthAttemptLimit.expires_at <= now
    db.execute(delete(AuthAttemptLimit).where(AuthAttemptLimit.expires_at <= now))
    statement = insert(AuthAttemptLimit).values(key=key, attempts=1, expires_at=expires)
    accepted = db.scalar(
        statement.on_conflict_do_update(
            index_elements=[AuthAttemptLimit.key],
            set_={
                "attempts": case((expired, 1), else_=AuthAttemptLimit.attempts + 1),
                "expires_at": case((expired, expires), else_=AuthAttemptLimit.expires_at),
            },
            where=expired | (AuthAttemptLimit.attempts < limit),
        ).returning(AuthAttemptLimit.attempts)
    )
    # Persist attempts even when the subsequent authentication fails.
    db.commit()
    if accepted is None:
        raise HTTPException(
            429,
            detail={"code": "TOO_MANY_ATTEMPTS", "message": "Trop de tentatives. Réessaie dans une minute."},
            headers={"Retry-After": "60"},
        )
