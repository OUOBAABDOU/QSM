from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from threading import Barrier
from uuid import uuid4

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import AuditEvent, OfflineStockQuota, OutboxEvent, StoreSyncConflict
from conftest import API
from test_sales import stock
from test_store_sync import _changes, _line, _payment, _submit, shared_store  # noqa: F401


REGISTER = "cash_register_main"


def _device_id(device):
    return device[0].rsplit("/", maxsplit=1)[1]


def _activate(pilot, device, store_id):
    path, headers = device
    access = pilot.client.post(f"{path}/sync-access", headers=headers, json={"store_id": store_id})
    assert access.status_code == 200, access.text
    return path, {"Authorization": f"Bearer {access.json()['token']}"}


def _publish(pilot, device, store_id):
    path, headers = device
    response = pilot.client.put(f"{path}/offline-stock", headers=headers, json={
        "store_id": store_id, "registers": [{"register_id": REGISTER, "name": "Caisse principale"}],
    })
    assert response.status_code == 200, response.text
    return response.json()


def _grant(pilot, device, product, quantity, key=None):
    return pilot.client.post(f"{API}/offline-stock/grants", headers={"Idempotency-Key": key or str(uuid4())}, json={
        "device_id": _device_id(device), "register_id": REGISTER, "location_id": pilot.location_id,
        "product_id": product, "quantity": quantity,
    })


def _sale(pilot, device, store, product, quantity):
    total = quantity * 550_000
    return {
        "store_id": store, "id": str(uuid4()), "kind": "SALE", "reference": "VTE-HORS-RESEAU",
        "stock": [_line(pilot, product, str(-quantity))],
        "total_minor": total, "payments": [_payment(total)],
        "offline_sale": {"device_id": _device_id(device), "register_id": REGISTER},
    }


def test_reconnect_with_device_access_replays_sale_and_receipt_once(pilot, shared_store):
    product, store_id, keeper_session, cashier_session = shared_store
    keeper = _activate(pilot, keeper_session, store_id)
    cashier = _activate(pilot, cashier_session, store_id)
    assert _publish(pilot, cashier, store_id) == []
    key = str(uuid4())
    grant = _grant(pilot, cashier, product, "2", key)
    assert grant.status_code == 200, grant.text
    assert _grant(pilot, cashier, product, "2", key).json() == grant.json()
    assert Decimal(_publish(pilot, cashier, store_id)[0]["granted_qty"]) == 2

    for _, headers in (keeper_session, cashier_session):
        assert pilot.client.post(f"{API}/auth/logout", headers=headers).status_code == 204
    assert pilot.client.post(f"{cashier[0]}/sync-access", headers=cashier[1],
                             json={"store_id": store_id}).status_code == 401
    assert pilot.client.get(f"{API}/offline-stock", headers=cashier[1]).status_code == 401
    assert pilot.client.get(f"{keeper[0]}/changes", headers=cashier[1],
                            params={"store_id": store_id}).status_code == 401
    assert pilot.client.get(f"{cashier[0]}/changes", headers=cashier_session[1],
                            params={"store_id": store_id}).status_code == 401

    sale = _sale(pilot, cashier, store_id, product, 2)
    receipt = {
        "store_id": store_id, "id": str(uuid4()), "kind": "RECEIPT", "reference": "REC-HORS-RESEAU",
        "stock": [_line(pilot, product, "20")],
    }
    sold = _submit(pilot, cashier, sale)
    received = _submit(pilot, keeper, receipt)
    assert sold.status_code == received.status_code == 200, (sold.text, received.text)
    assert _submit(pilot, cashier, sale).json() == sold.json()
    assert _submit(pilot, keeper, receipt).json() == received.json()
    assert stock(pilot, product) == 28
    cashier_changes = _changes(pilot, cashier, store_id)["changes"]
    assert [row["operation"]["id"] for row in cashier_changes] == [sale["id"], receipt["id"]]
    assert [p["amount_minor"] for row in cashier_changes for p in row["operation"]["payments"]] == [1_100_000]
    assert Decimal(_publish(pilot, cashier, store_id)[0]["used_qty"]) == 2


def test_two_registers_cannot_be_granted_the_last_item(pilot, shared_store):
    product, store_id, _, cashier_session = shared_store
    second_device = str(uuid4())
    grant_code = pilot.client.post(f"{API}/devices/pairing-codes", json={"login": "caissier"})
    paired = pilot.client.post(f"{API}/devices/associate", headers=cashier_session[1], json={
        "device_id": second_device, "name": "Deuxième téléphone", "code": grant_code.json()["code"],
    })
    assert paired.status_code == 200, paired.text
    second_session = (f"{API}/devices/{second_device}", cashier_session[1])
    first = _activate(pilot, cashier_session, store_id)
    second = _activate(pilot, second_session, store_id)
    assert not _publish(pilot, first, store_id)
    assert not _publish(pilot, second, store_id)
    last_item = {
        **_line(pilot, product, "-9"), "kind": "ADJUSTMENT", "reason": "Préparer le dernier sac",
    }
    assert pilot.client.post(f"{API}/stock/adjustments", headers={"Idempotency-Key": str(uuid4())},
                             json=last_item).status_code == 201

    barrier = Barrier(2)

    def request_grant(device):
        barrier.wait(timeout=10)
        return _grant(pilot, device, product, "1")

    with ThreadPoolExecutor(max_workers=2) as executor:
        results = list(executor.map(request_grant, (first, second)))
    assert sorted(response.status_code for response in results) == [200, 409], [r.text for r in results]
    granted, other = (first, second) if results[0].status_code == 200 else (second, first)
    control = pilot.client.get(f"{API}/offline-stock")
    assert control.status_code == 200, control.text
    assert len(control.json()["registers"]) == 2
    assert Decimal(control.json()["stock"][0]["free_qty"]) == 0
    assert not _publish(pilot, other, store_id)
    assert Decimal(_publish(pilot, granted, store_id)[0]["granted_qty"]) == 1

    sale = _sale(pilot, granted, store_id, product, 1)
    stolen_quota = _submit(pilot, other, sale)
    assert stolen_quota.status_code == 409, stolen_quota.text
    assert stolen_quota.json()["detail"]["code"] == "OFFLINE_DEVICE_CHANGED"
    refused = _submit(pilot, other, _sale(pilot, other, store_id, product, 1))
    assert refused.status_code == 409, refused.text
    assert refused.json()["detail"]["code"] == "OFFLINE_QUOTA_EXCEEDED"
    legacy_sale = _sale(pilot, other, store_id, product, 1)
    del legacy_sale["offline_sale"]
    legacy = _submit(pilot, other, legacy_sale)
    assert legacy.status_code == 409 and legacy.json()["detail"]["code"] == "STOCK_RESERVED_OFFLINE"
    adjustment = pilot.client.post(f"{API}/stock/adjustments", headers={"Idempotency-Key": str(uuid4())},
                                   json={**last_item, "quantity": "-1"})
    assert adjustment.status_code == 409, adjustment.text
    assert adjustment.json()["detail"]["code"] == "STOCK_RESERVED_OFFLINE"
    assert _submit(pilot, granted, sale).status_code == 200
    assert stock(pilot, product) == 0
    with Session(pilot.engine) as db:
        quota = db.scalars(select(OfflineStockQuota)).one()
        assert quota.used_qty == quota.granted_qty == 1


def test_owner_decides_once_and_original_sale_can_be_retried(pilot, shared_store):
    product, store_id, keeper_session, cashier_session = shared_store
    keeper = _activate(pilot, keeper_session, store_id)
    cashier = _activate(pilot, cashier_session, store_id)
    _publish(pilot, cashier, store_id)
    sale = _sale(pilot, cashier, store_id, product, 1)
    refused = _submit(pilot, cashier, sale)
    assert refused.status_code == 409, refused.text
    report = {
        "id": str(uuid4()), "operation_id": sale["id"], "direction": "OUTGOING",
        "reference": sale["reference"], "author": "Caissier", "reason": refused.json()["detail"]["message"],
        "evidence": {"kind": "SALE", "stock": sale["stock"], "payments": sale["payments"]}, "retryable": True,
    }

    def exchange(device, **fields):
        response = pilot.client.post(f"{device[0]}/conflicts/exchange", headers=device[1],
                                     json={"store_id": store_id, **fields})
        assert response.status_code == 200, response.text
        return response.json()

    assert exchange(cashier, reports=[report]) == {"confirmed": [report["id"]], "decisions": []}
    assert exchange(cashier, reports=[report]) == {"confirmed": [report["id"]], "decisions": []}
    assert stock(pilot, product) == 10
    cases = pilot.client.get(f"{API}/store-conflicts")
    assert cases.status_code == 200, cases.text
    assert len(cases.json()) == 1
    assert cases.json()[0]["evidence"] == report["evidence"]
    assert pilot.client.get(f"{API}/store-conflicts", headers=cashier_session[1]).status_code == 403
    decision_path = f"{API}/store-conflicts/{report['id']}/decision"
    verdict = {"decision": "RETRY", "note": "Attribution vérifiée, relancer la même vente."}
    decided = pilot.client.post(decision_path, json=verdict)
    assert decided.status_code == 200, decided.text
    assert pilot.client.post(decision_path, json=verdict).json() == decided.json()
    assert pilot.client.post(decision_path, json={**verdict, "note": "Autre décision"}).status_code == 409
    assert exchange(keeper, awaiting=[report["id"]])["decisions"] == []
    assert exchange(cashier, awaiting=[report["id"]])["decisions"] == [decided.json()]
    incoming = {**report, "id": str(uuid4()), "direction": "INCOMING", "retryable": False}
    assert exchange(keeper, reports=[incoming])["confirmed"] == [incoming["id"]]
    incoming_path = f"{API}/store-conflicts/{incoming['id']}/decision"
    assert pilot.client.post(incoming_path, json=verdict).status_code == 409
    reconciled = pilot.client.post(incoming_path, json={
        "decision": "RESOLVED", "note": "Référence rapprochée lors du contrôle.",
    })
    assert reconciled.status_code == 200, reconciled.text
    assert exchange(keeper, awaiting=[incoming["id"]])["decisions"] == [reconciled.json()]
    assert stock(pilot, product) == 10
    assert _grant(pilot, cashier, product, "1").status_code == 200
    accepted = _submit(pilot, cashier, sale)
    assert accepted.status_code == 200, accepted.text
    assert _submit(pilot, cashier, sale).json() == accepted.json()
    with Session(pilot.engine) as db:
        assert len(db.scalars(select(StoreSyncConflict)).all()) == 2
        assert len(db.scalars(select(AuditEvent).where(AuditEvent.action == "store.conflict_decided")).all()) == 2
        events = db.scalars(select(OutboxEvent).where(OutboxEvent.store_position.is_not(None))).all()
        assert [p for event in events for p in event.payload["operation"]["payments"]] == sale["payments"]
