from datetime import datetime, timedelta, timezone
from hashlib import sha256
from secrets import token_urlsafe
from typing import Annotated

from fastapi import APIRouter, Depends, Request, Response
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pwdlib import PasswordHash
from pydantic import StringConstraints
from sqlalchemy import delete, select

from app.db import Db
from app.errors import problem
from app.models import AuthSession, DevicePairingCode, User
from app.schemas import AccessToken, LoginInput, RequestBody
from app.services.events import audit
from app.services.auth_limits import check_auth_limit


router = APIRouter(prefix="/auth", tags=["Identification"])
passwords = PasswordHash.recommended()
unknown_account_hash = passwords.hash(token_urlsafe(32))
bearer = HTTPBearer(auto_error=False)
Credentials = Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)]


def token_hash(token: str) -> str:
    return sha256(token.encode("utf-8")).hexdigest()


def current_user(db: Db, credentials: Credentials) -> User:
    if credentials is not None and len(credentials.credentials) <= 128:
        user = db.scalar(
            select(User)
            .join(AuthSession, AuthSession.user_id == User.id)
            .where(
                AuthSession.token_hash == token_hash(credentials.credentials),
                AuthSession.expires_at > datetime.now(timezone.utc),
                User.active.is_(True),
            )
        )
        if user is not None:
            return user
    raise problem(401, "SESSION_REQUIRED", "Connecte-toi au serveur de vente QSM.")


Actor = Annotated[User, Depends(current_user)]


def require_owner(actor: Actor) -> User:
    if actor.role != "OWNER":
        raise problem(403, "OWNER_REQUIRED", "Cette opération demande le compte propriétaire du magasin.")
    return actor


Owner = Annotated[User, Depends(require_owner)]


def require_cashier(actor: Actor) -> User:
    if actor.role not in {"OWNER", "CASHIER"}:
        raise problem(403, "CASH_PERMISSION_REQUIRED", "Cette opération demande le droit de gérer la caisse.")
    return actor


def require_stock_manager(actor: Actor) -> User:
    if actor.role not in {"OWNER", "STOCK_KEEPER"}:
        raise problem(403, "STOCK_PERMISSION_REQUIRED", "Cette opération demande le droit de gérer le stock.")
    return actor


Cashier = Annotated[User, Depends(require_cashier)]
StockManager = Annotated[User, Depends(require_stock_manager)]


@router.post("/login", response_model=AccessToken)
def login(body: LoginInput, db: Db, request: Request) -> AccessToken:
    check_auth_limit(db, request, "password", 30)
    user = db.scalar(select(User).where(User.login == body.login))
    valid = passwords.verify(
        body.password.get_secret_value(),
        user.password_hash if user else unknown_account_hash,
    )
    if not valid or user is None or not user.active:
        raise problem(401, "INVALID_LOGIN", "Identifiant ou mot de passe incorrect.")
    now = datetime.now(timezone.utc)
    expires = now + timedelta(hours=8)
    token = token_urlsafe(32)
    db.execute(
        delete(AuthSession).where(AuthSession.user_id == user.id, AuthSession.expires_at <= now)
    )
    db.add(AuthSession(token_hash=token_hash(token), user_id=user.id, expires_at=expires))
    db.commit()
    return AccessToken(
        access_token=token,
        expires_at=expires,
        login=user.login,
        display_name=user.display_name,
        role=user.role,
    )


class PairingInput(RequestBody):
    code: Annotated[
        str,
        StringConstraints(pattern=r"^[0-9A-Fa-f]{4}-?[0-9A-Fa-f]{4}-?[0-9A-Fa-f]{4}$"),
    ]


@router.post("/pairing", response_model=AccessToken)
def pairing_login(body: PairingInput, db: Db, request: Request) -> AccessToken:
    check_auth_limit(db, request, "pairing", 15)
    digest = sha256(body.code.replace("-", "").upper().encode("ascii")).hexdigest()
    grant = db.scalar(
        select(DevicePairingCode)
        .where(DevicePairingCode.digest == digest)
        .with_for_update()
    )
    now = datetime.now(timezone.utc)
    if (
        grant is None
        or grant.expires_at <= now
        or grant.claimed_at is not None
        or grant.device_id is not None
    ):
        raise problem(404, "PAIRING_CODE_NOT_FOUND", "Ce code d’association est invalide ou a expiré.")
    grant.claimed_at = now
    user = db.get(User, grant.user_id)
    if user is None or not user.active:
        raise problem(404, "PAIRING_CODE_NOT_FOUND", "Ce code d’association est invalide ou a expiré.")
    expires = now + timedelta(hours=8)
    token = token_urlsafe(32)
    db.execute(
        delete(AuthSession).where(AuthSession.user_id == user.id, AuthSession.expires_at <= now)
    )
    db.add(AuthSession(token_hash=token_hash(token), user_id=user.id, expires_at=expires))
    audit(db, user, "auth.pairing_login", user.id)
    db.commit()
    return AccessToken(
        access_token=token,
        expires_at=expires,
        login=user.login,
        display_name=user.display_name,
        role=user.role,
    )


@router.post("/logout", status_code=204)
def logout(db: Db, credentials: Credentials, actor: Actor) -> Response:
    if credentials is not None:
        db.execute(
            delete(AuthSession).where(
                AuthSession.token_hash == token_hash(credentials.credentials),
                AuthSession.user_id == actor.id,
            )
        )
        db.commit()
    return Response(status_code=204)


@router.post("/logout-others", status_code=204)
def logout_other_sessions(db: Db, credentials: Credentials, actor: Owner) -> Response:
    if credentials is None:
        raise problem(401, "SESSION_REQUIRED", "Connecte-toi au serveur de vente QSM.")
    current_hash = token_hash(credentials.credentials)
    revoked = db.execute(
        delete(AuthSession).where(
            AuthSession.user_id == actor.id,
            AuthSession.token_hash != current_hash,
        )
    ).rowcount or 0
    audit(db, actor, "auth.other_sessions_revoked", actor.id, count=revoked)
    db.commit()
    return Response(status_code=204)

