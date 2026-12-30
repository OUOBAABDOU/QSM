from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone

from sqlalchemy import update
from sqlalchemy.orm import Session

from app.models import AuthAttemptLimit
from conftest import API, TEST_PASSWORD


def test_pairing_limit_is_shared_and_expires(pilot):
    def attempt(_):
        return pilot.client.post(
            f"{API}/auth/pairing", json={"code": "0000-0000-0000"}
        )

    with ThreadPoolExecutor(max_workers=5) as pool:
        responses = list(pool.map(attempt, range(16)))
    assert sum(response.status_code == 404 for response in responses) == 15
    limited = next(response for response in responses if response.status_code == 429)
    assert limited.headers["Retry-After"] == "60"
    assert limited.json()["detail"]["code"] == "TOO_MANY_ATTEMPTS"
    with Session(pilot.engine) as db, db.begin():
        db.execute(update(AuthAttemptLimit).values(
            expires_at=datetime.now(timezone.utc) - timedelta(seconds=1)
        ))
    assert attempt(0).status_code == 404


def test_owner_can_revoke_other_sessions_without_revoking_current(pilot):
    other = pilot.client.post(
        f"{API}/auth/login",
        json={"login": "proprietaire", "password": TEST_PASSWORD},
    )
    assert other.status_code == 200
    other_headers = {"Authorization": f"Bearer {other.json()['access_token']}"}
    response = pilot.client.post(f"{API}/auth/logout-others")
    assert response.status_code == 204
    assert pilot.client.get(f"{API}/cash-sessions").status_code == 200
    assert pilot.client.get(f"{API}/cash-sessions", headers=other_headers).status_code == 401
