from datetime import datetime, timedelta, timezone
from uuid import uuid4

from sqlalchemy import update
from sqlalchemy.orm import Session

from app.models import DevicePairingCode
from app.seed import provision_user
from conftest import API, TEST_PASSWORD


def test_two_accounts_start_from_the_same_stock_after_pairing(pilot):
    with Session(pilot.engine) as db, db.begin():
        provision_user(db, "magasinier", TEST_PASSWORD, "Magasinier", "STOCK_KEEPER")
        provision_user(db, "caissier", TEST_PASSWORD, "Caissier", "CASHIER")

    def sign_in(login):
        response = pilot.client.post(f"{API}/auth/login", json={"login": login, "password": TEST_PASSWORD})
        assert response.status_code == 200
        return {"Authorization": f"Bearer {response.json()['access_token']}"}

    catalogue = pilot.client.post(f"{API}/products", json={
        "sku": "CIM-TEST",
        "name": "Ciment essai",
        "stock_unit": "sac",
        "retail_minor": 550_000,
        "codes": [
            {"code": "CIM50", "unit": "sac"},
            {"code": "CIM50X2", "unit": "carton", "stock_factor": "2"},
        ],
    })
    assert catalogue.status_code == 201
    opening = pilot.client.post(
        f"{API}/stock/adjustments",
        headers={"Idempotency-Key": str(uuid4())},
        json={
            "location_id": pilot.location_id, "product_id": catalogue.json()["id"],
            "kind": "OPENING", "quantity": "28", "reason": "Stock de départ",
        },
    )
    assert opening.status_code == 201

    keeper = sign_in("magasinier")
    cashier = sign_in("caissier")
    grants = f"{API}/devices/pairing-codes"
    assert pilot.client.post(grants, headers=keeper, json={"login": "caissier"}).status_code == 403
    keeper_code = pilot.client.post(grants, json={"login": "magasinier"}).json()["code"]
    cashier_code = pilot.client.post(grants, json={"login": "caissier"}).json()["code"]
    keeper_id, cashier_id = str(uuid4()), str(uuid4())
    body = {"device_id": keeper_id, "name": "Téléphone magasin", "code": keeper_code}
    url = f"{API}/devices/associate"

    assert pilot.client.post(url, headers=cashier, json=body).status_code == 404
    assert pilot.client.post(
        url, headers=keeper, json={**body, "expected_store_id": str(uuid4())},
    ).status_code == 409
    paired = pilot.client.post(url, headers=keeper, json=body)
    assert paired.status_code == 200
    assert pilot.client.post(url, headers=keeper, json=body).json() == paired.json()
    assert pilot.client.post(url, headers=keeper, json={**body, "device_id": str(uuid4())}).status_code == 409
    cashier_pairing = pilot.client.post(url, headers=cashier, json={
        "device_id": cashier_id, "name": "Téléphone caisse", "code": cashier_code,
    })
    assert cashier_pairing.status_code == 200
    assert cashier_pairing.json()["store_id"] == paired.json()["store_id"]
    assert paired.json()["role"] == "STOCK_KEEPER"
    assert cashier_pairing.json()["role"] == "CASHIER"

    assert pilot.client.get(f"{API}/devices/{keeper_id}", headers=cashier).status_code == 404
    verification = pilot.client.get(f"http://pc-qsm{API}/devices/{keeper_id}", headers=keeper)
    assert verification.status_code == 200
    assert verification.json() == paired.json()

    keeper_stock = pilot.client.get(f"{API}/devices/{keeper_id}/starting-stock", headers=keeper)
    cashier_stock = pilot.client.get(f"{API}/devices/{cashier_id}/starting-stock", headers=cashier)
    assert keeper_stock.status_code == cashier_stock.status_code == 200
    snapshot = keeper_stock.json()
    for collection in ("products", "locations", "balances"):
        assert snapshot[collection] == cashier_stock.json()[collection]
    assert snapshot["locations"][0]["code"] == "MAG-01"
    assert snapshot["balances"][0]["on_hand_qty"] == "28.000000"
    assert snapshot["products"][0]["codes"][1] == {
        "code": "CIM50X2", "unit": "carton", "stock_factor": "2.000000",
    }


def test_pairing_code_opens_a_session_without_password(pilot):
    grant = pilot.client.post(f"{API}/devices/pairing-codes", json={"login": "proprietaire"})
    assert grant.status_code == 201
    code = grant.json()["code"]

    session = pilot.client.post(f"{API}/auth/pairing", json={"code": code})
    assert session.status_code == 200
    assert session.json()["role"] == "OWNER"
    assert session.json()["display_name"] == "Propriétaire test"

    paired = pilot.client.post(
        f"{API}/devices/associate",
        headers={"Authorization": f"Bearer {session.json()['access_token']}"},
        json={"device_id": str(uuid4()), "name": "Caisse QR", "code": code},
    )
    assert paired.status_code == 200

    assert pilot.client.post(f"{API}/auth/pairing", json={"code": "AAAA-BBBB-CCCC"}).status_code == 404
    assert pilot.client.post(f"{API}/auth/pairing", json={"code": "invalide"}).status_code == 422
    assert pilot.client.post(f"{API}/auth/pairing", json={"code": code}).status_code == 404


def test_expired_code_cannot_register_a_new_device(pilot):
    grant = pilot.client.post(f"{API}/devices/pairing-codes", json={"login": "proprietaire"})
    assert grant.status_code == 201
    with Session(pilot.engine) as db, db.begin():
        db.execute(update(DevicePairingCode).values(expires_at=datetime.now(timezone.utc) - timedelta(seconds=1)))
    expired = pilot.client.post(f"{API}/devices/associate", json={
        "device_id": str(uuid4()), "name": "Téléphone", "code": grant.json()["code"],
    })
    assert expired.status_code == 409
    assert expired.json()["detail"]["code"] == "PAIRING_CODE_EXPIRED"
