from decimal import Decimal
from uuid import UUID, uuid4

import pytest
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import Location, OutboxEvent, StockMovement
from app.seed import provision_user
from conftest import API, TEST_PASSWORD
from test_sales import new_product, stock


@pytest.fixture
def shared_store(pilot):
    product = new_product(pilot)
    with Session(pilot.engine) as db, db.begin():
        provision_user(db, "magasinier", TEST_PASSWORD, "Magasinier", "STOCK_KEEPER")
        provision_user(db, "caissier", TEST_PASSWORD, "Caissier", "CASHIER")

    def link(login):
        account = pilot.client.post(f"{API}/auth/login", json={"login": login, "password": TEST_PASSWORD})
        assert account.status_code == 200, account.text
        grant = pilot.client.post(f"{API}/devices/pairing-codes", json={"login": login})
        assert grant.status_code == 201, grant.text
        headers = {"Authorization": f"Bearer {account.json()['access_token']}"}
        device_id = str(uuid4())
        paired = pilot.client.post(f"{API}/devices/associate", headers=headers, json={
            "device_id": device_id, "name": f"Téléphone {login}", "code": grant.json()["code"],
        })
        assert paired.status_code == 200, paired.text
        return f"{API}/devices/{device_id}", headers

    keeper, cashier = link("magasinier"), link("caissier")
    for path, headers in (keeper, cashier):
        response = pilot.client.get(f"{path}/starting-stock", headers=headers)
        assert response.status_code == 200, response.text
        assert response.json()["position"] == 1
        assert response.json()["balances"][0]["on_hand_qty"] == "10.000000"
    return product, response.json()["device"]["store_id"], keeper, cashier


def _submit(pilot, device, body):
    path, headers = device
    return pilot.client.post(f"{path}/operations", headers=headers, json=body)


def _changes(pilot, device, store, after=1, limit=100):
    path, headers = device
    result = pilot.client.get(f"{path}/changes", headers=headers, params={
        "store_id": store, "after": after, "limit": limit,
    })
    assert result.status_code == 200, result.text
    return result.json()


def _line(pilot, product, quantity):
    return {"location_id": pilot.location_id, "product_id": product, "quantity": quantity}


def _payment(amount):
    return {"id": str(uuid4()), "method": "cash", "amount_minor": amount}


def test_receive_twenty_and_sell_two_once_across_devices(pilot, shared_store):
    product, store_id, keeper, cashier = shared_store
    receipt = {
        "store_id": store_id, "id": str(uuid4()), "kind": "RECEIPT", "reference": "REC-001",
        "stock": [_line(pilot, product, "20")],
    }
    assert _submit(pilot, cashier, receipt).status_code == 403
    received = _submit(pilot, keeper, receipt)
    assert received.status_code == 200, received.text
    assert _submit(pilot, keeper, receipt).json() == received.json()

    payment = _payment(1_100_000)
    sale = {
        "store_id": store_id, "id": str(uuid4()), "kind": "SALE", "reference": "VTE-002",
        "stock": [_line(pilot, product, "-2")], "total_minor": 1_100_000, "payments": [payment],
    }
    assert _submit(pilot, keeper, sale).status_code == 403
    sold = _submit(pilot, cashier, sale)
    assert sold.status_code == 200, sold.text
    assert _submit(pilot, cashier, sale).json() == sold.json()
    different = _submit(pilot, cashier, {**sale, "reference": "VTE-003"})
    assert different.status_code == 409
    assert different.json()["detail"]["code"] == "REPLAY_CONFLICT"
    assert stock(pilot, product) == Decimal(28)

    first = _changes(pilot, cashier, store_id, limit=1)
    assert first == {"changes": [received.json()], "has_more": True}
    assert _changes(pilot, cashier, store_id, after=2) == {"changes": [sold.json()], "has_more": False}
    assert _changes(pilot, cashier, store_id, after=3) == {"changes": [], "has_more": False}
    keeper_feed = _changes(pilot, keeper, store_id)["changes"]
    assert [change["position"] for change in keeper_feed] == [2, 3]
    assert keeper_feed[1]["operation"]["stock"] == sold.json()["operation"]["stock"]
    assert keeper_feed[1]["operation"]["payments"] == []
    assert keeper_feed[1]["operation"]["total_minor"] is None
    with Session(pilot.engine) as db:
        assert db.scalar(select(func.count()).select_from(StockMovement)) == 3
        changes = db.scalars(select(OutboxEvent).where(OutboxEvent.store_position.is_not(None))).all()
        assert [p for event in changes for p in event.payload["operation"]["payments"]] == [payment]


def test_rejected_sale_changes_neither_stock_nor_journal(pilot, shared_store):
    product, store_id, _, cashier = shared_store
    response = _submit(pilot, cashier, {
        "store_id": store_id, "id": str(uuid4()), "kind": "SALE", "reference": "VTE-003",
        "stock": [_line(pilot, product, "-2"), _line(pilot, product, "-9")],
        "total_minor": 6_050_000, "payments": [_payment(6_050_000)],
    })
    assert response.status_code == 409, response.text
    assert response.json()["detail"]["code"] == "INSUFFICIENT_STOCK"
    assert stock(pilot, product) == Decimal(10)
    assert _changes(pilot, cashier, store_id) == {"changes": [], "has_more": False}
    path, headers = cashier
    stale = pilot.client.get(f"{path}/changes", headers=headers, params={"store_id": store_id, "after": 2})
    assert stale.status_code == 409
    assert stale.json()["detail"]["code"] == "STORE_CURSOR_CHANGED"
    with Session(pilot.engine) as db:
        assert db.scalar(select(func.count()).select_from(StockMovement)) == 1


def test_transfer_between_locations_is_shared_once(pilot, shared_store):
    product, store_id, keeper, cashier = shared_store
    with Session(pilot.engine) as db, db.begin():
        depot = Location(
            store_id=UUID(store_id), code="DEP-01", name="Dépôt", location_type="WAREHOUSE"
        )
        db.add(depot)
        db.flush()
        depot_id = str(depot.id)

    def balance(location_id):
        result = pilot.client.get(
            f"{API}/stock", params={"location_id": location_id, "product_id": product}
        )
        assert result.status_code == 200, result.text
        return Decimal(result.json()["on_hand_qty"])

    transfer = {
        "store_id": store_id, "id": str(uuid4()), "kind": "TRANSFER", "reference": "TRF-001",
        "stock": [
            _line(pilot, product, "-3"),
            {"location_id": depot_id, "product_id": product, "quantity": "3"},
        ],
    }
    assert _submit(pilot, cashier, transfer).status_code == 403
    accepted = _submit(pilot, keeper, transfer)
    assert accepted.status_code == 200, accepted.text
    assert _submit(pilot, keeper, transfer).json() == accepted.json()

    unbalanced = _submit(pilot, keeper, {
        **transfer, "id": str(uuid4()),
        "stock": [
            _line(pilot, product, "-3"),
            {"location_id": depot_id, "product_id": product, "quantity": "4"},
        ],
    })
    assert unbalanced.status_code == 422
    assert unbalanced.json()["detail"]["code"] == "INVALID_STORE_OPERATION"

    assert balance(pilot.location_id) == Decimal(7)
    assert balance(depot_id) == Decimal(3)
    changes = _changes(pilot, keeper, store_id)["changes"]
    assert changes[-1]["operation"]["kind"] == "TRANSFER"


def test_adjustment_moves_stock_and_is_shared_once(pilot, shared_store):
    product, store_id, keeper, cashier = shared_store

    def balance():
        result = pilot.client.get(
            f"{API}/stock", params={"location_id": pilot.location_id, "product_id": product}
        )
        assert result.status_code == 200, result.text
        return Decimal(result.json()["on_hand_qty"])

    adjustment = {
        "store_id": store_id, "id": str(uuid4()), "kind": "ADJUSTMENT", "reference": "INV-001",
        "stock": [_line(pilot, product, "-3")],
    }
    assert _submit(pilot, cashier, adjustment).status_code == 403
    accepted = _submit(pilot, keeper, adjustment)
    assert accepted.status_code == 200, accepted.text
    assert _submit(pilot, keeper, adjustment).json() == accepted.json()

    refill = {
        **adjustment, "id": str(uuid4()), "reference": "INV-002",
        "stock": [_line(pilot, product, "2")],
    }
    assert _submit(pilot, keeper, refill).status_code == 200

    zero = _submit(pilot, keeper, {
        **adjustment, "id": str(uuid4()),
        "stock": [_line(pilot, product, "0")],
    })
    assert zero.status_code == 422
    assert zero.json()["detail"]["code"] == "INVALID_STORE_OPERATION"

    with_payment = _submit(pilot, keeper, {
        **adjustment, "id": str(uuid4()), "payments": [_payment(100)],
    })
    assert with_payment.status_code == 422

    assert balance() == Decimal(9)
    changes = _changes(pilot, keeper, store_id)["changes"]
    assert [change["operation"]["kind"] for change in changes] == ["ADJUSTMENT", "ADJUSTMENT"]
    assert changes[0]["operation"]["reference"] == "INV-001"


def test_delivery_and_sale_document_are_shared_once(pilot, shared_store):
    product, store_id, keeper, cashier = shared_store
    document = {
        "id": str(uuid4()),
        "document_number": "VTE-LIV-001",
        "document_type": "SALE",
        "status": "VALIDATED",
        "sale_channel": "RETAIL",
        "payment_mode": "CASH",
        "customer_id": None,
        "location_id": pilot.location_id,
        "document_date": "2026-12-16T10:00:00+00:00",
        "valid_until": None,
        "subtotal_minor": 550_000,
        "discount_total_minor": 0,
        "tax_total_minor": 0,
        "grand_total_minor": 550_000,
        "notes": None,
        "created_by": "Caissier",
        "validated_at": "2026-12-16T10:00:00+00:00",
        "credit_due_on": None,
        "created_at": "2026-12-16T09:59:00+00:00",
        "updated_at": "2026-12-16T10:00:00+00:00",
        "lines": [
            {
                "id": str(uuid4()),
                "product_id": product,
                "quantity": 1,
                "unit_price_minor": 550_000,
                "discount_rate": 0,
                "tax_rate": 0,
                "line_subtotal_minor": 550_000,
                "line_discount_minor": 0,
                "line_tax_minor": 0,
                "line_total_minor": 550_000,
                "entered_unit": None,
                "entered_quantity": None,
                "entered_unit_price_minor": None,
                "stock_factor": 1,
            }
        ],
    }
    sale = {
        "store_id": store_id, "id": document["id"], "kind": "SALE", "reference": "VTE-LIV-001",
        "stock": [_line(pilot, product, "-1")], "total_minor": 550_000,
        "payments": [_payment(550_000)], "document": document,
    }
    assert _submit(pilot, keeper, sale).status_code == 403
    accepted = _submit(pilot, cashier, sale)
    assert accepted.status_code == 200, accepted.text
    assert accepted.json()["operation"]["document"]["id"] == document["id"]

    sale_line = document["lines"][0]["id"]
    delivery = {
        "store_id": store_id, "id": str(uuid4()), "kind": "DELIVERY", "reference": "LIV-001",
        "delivery": {
            "id": str(uuid4()),
            "delivery_number": "LIV-001",
            "sale_document_id": document["id"],
            "sale_document": document,
            "partner": None,
            "status": "IN_TRANSIT",
            "recipient_name": "Client test",
            "recipient_phone": None,
            "delivery_address": "Marché central",
            "planned_at": None,
            "dispatched_at": "2026-12-16T11:00:00+00:00",
            "delivered_at": None,
            "received_by": None,
            "failure_reason": None,
            "notes": None,
            "created_by": "Caissier",
            "created_at": "2026-12-16T10:30:00+00:00",
            "updated_at": "2026-12-16T11:00:00+00:00",
            "lines": [{"id": str(uuid4()), "sale_line_id": sale_line, "quantity": 1}],
            "events": [
                {"id": str(uuid4()), "old_status": None, "new_status": "PREPARING",
                 "event_note": "Créée", "event_by": "Caissier", "event_at": "2026-12-16T10:30:00+00:00"},
                {"id": str(uuid4()), "old_status": "PREPARING", "new_status": "IN_TRANSIT",
                 "event_note": None, "event_by": "Caissier", "event_at": "2026-12-16T11:00:00+00:00"},
            ],
        },
    }
    assert _submit(pilot, keeper, delivery).status_code == 403
    with_stock = _submit(pilot, cashier, {**delivery, "id": str(uuid4()), "stock": [_line(pilot, product, "-1")]})
    assert with_stock.status_code == 422
    accepted_delivery = _submit(pilot, cashier, delivery)
    assert accepted_delivery.status_code == 200, accepted_delivery.text
    assert _submit(pilot, cashier, delivery).json() == accepted_delivery.json()

    changes = _changes(pilot, cashier, store_id)["changes"]
    assert [change["operation"]["kind"] for change in changes] == ["SALE", "DELIVERY"]
    keeper_feed = _changes(pilot, keeper, store_id)["changes"]
    assert keeper_feed[-1]["operation"]["delivery"] is None
    assert keeper_feed[-1]["operation"]["document"] is None


def test_later_payment_cannot_be_duplicated_or_exceed_the_sale(pilot, shared_store):
    product, store_id, _, cashier = shared_store
    sale = {
        "store_id": store_id, "id": str(uuid4()), "kind": "SALE", "reference": "VTE-004",
        "stock": [_line(pilot, product, "-1")], "total_minor": 550_000,
        "payments": [_payment(150_000)],
    }
    assert _submit(pilot, cashier, sale).status_code == 200
    balance = {
        "store_id": store_id, "id": str(uuid4()), "kind": "PAYMENT", "reference": "SOLDE-004",
        "sale_id": sale["id"], "payments": [_payment(400_000)],
    }
    accepted = _submit(pilot, cashier, balance)
    assert accepted.status_code == 200, accepted.text
    assert _submit(pilot, cashier, balance).json() == accepted.json()
    duplicate = _submit(pilot, cashier, {**balance, "id": str(uuid4())})
    assert duplicate.status_code == 409
    assert duplicate.json()["detail"]["code"] == "PAYMENT_ALREADY_SHARED"
    excess = _submit(pilot, cashier, {**balance, "id": str(uuid4()), "payments": [_payment(1)]})
    assert excess.status_code == 409
    assert excess.json()["detail"]["code"] == "STORE_PAYMENT_EXCESS"
    assert [change["operation"]["kind"] for change in _changes(pilot, cashier, store_id)["changes"]] == [
        "SALE", "PAYMENT",
    ]
