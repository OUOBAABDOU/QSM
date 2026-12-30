from sqlalchemy.orm import Session

from app.seed import provision_user
from conftest import API, TEST_PASSWORD


def test_installation_and_user_preferences_are_scoped(pilot):
    with Session(pilot.engine) as db, db.begin():
        provision_user(db, "caissier", TEST_PASSWORD, "Caissier", "CASHIER")
    login = pilot.client.post(
        f"{API}/auth/login", json={"login": "caissier", "password": TEST_PASSWORD}
    )
    cashier = {"Authorization": f"Bearer {login.json()['access_token']}"}
    profile = {
        "business_name": "Boutique sans immatriculation",
        "activity_profile": "retail",
        "language": "fr",
        "currency": "xof",
    }
    url = f"{API}/settings/installation"
    assert pilot.client.put(url, headers=cashier, json=profile).status_code == 403
    saved = pilot.client.put(url, json=profile)
    assert saved.status_code == 200
    assert saved.json()["currency"] == "XOF"
    assert pilot.client.get(url, headers=cashier).json() == saved.json()
    mode = f"{API}/settings/interface"
    assert pilot.client.put(mode, headers=cashier, json={"mode": "simplified"}).status_code == 200
    assert pilot.client.get(mode, headers=cashier).json()["mode"] == "simplified"
    assert pilot.client.get(mode).json()["mode"] == "advanced"
    assert pilot.client.put(mode, json={"mode": "unknown"}).status_code == 422
    assert pilot.client.put(url, json={**profile, "currency": "invalid"}).status_code == 422
