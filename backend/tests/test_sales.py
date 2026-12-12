from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from threading import Barrier
from uuid import UUID, uuid4

from sqlalchemy import func, select, text
from sqlalchemy.orm import Session

from app.models import AuditEvent, CashRegister, IdempotencyKey, OutboxEvent, Payment, StockMovement
from app.seed import provision_user
from conftest import API, TEST_PASSWORD


def new_product(pilot, quantity=10):
    created = pilot.client.post(
        f"{API}/products",
        json={
            "sku": "CIM-50",
            "name": "Sac de ciment",
            "stock_unit": "sac",
            "retail_minor": 550_000,
            "codes": [
                {"code": "CIM50", "unit": "sac"},
                {"code": "CIM50-2", "unit": "paquet", "stock_factor": "2"},
            ],
        },
    )
    assert created.status_code == 201, created.text
    product_id = created.json()["id"]
    opening = pilot.client.post(
        f"{API}/stock/adjustments",
        headers={"Idempotency-Key": str(uuid4())},
        json={
            "location_id": pilot.location_id,
            "product_id": product_id,
            "kind": "OPENING",
            "quantity": quantity,
            "reason": "Stock de départ du test",
        },
    )
    assert opening.status_code == 201, opening.text
    return product_id


def draft(pilot, product_id, *, quantity=2, code="CIM50", cash_session_id=None, headers=None):
    created = pilot.client.post(
        f"{API}/sales", headers=headers,
        json={"cash_session_id": cash_session_id or pilot.session_id},
    )
    assert created.status_code == 201, created.text
    sale = created.json()
    lines = pilot.client.put(
        f"{API}/sales/{sale['id']}/lines",
        headers=headers,
        json={
            "expected_version": sale["version"],
            "lines": [{"product_id": product_id, "code": code, "quantity": quantity}],
        },
    )
    assert lines.status_code == 200, lines.text
    return lines.json()


def confirm(pilot, sale, key, *, received=1_200_000, headers=None):
    return pilot.client.post(
        f"{API}/sales/{sale['id']}/confirm",
        headers={"Idempotency-Key": str(key), **(headers or {})},
        json={"expected_version": sale["version"], "received_minor": received},
    )


def stock(pilot, product_id):
    result = pilot.client.get(
        f"{API}/stock", params={"location_id": pilot.location_id, "product_id": product_id}
    )
    assert result.status_code == 200, result.text
    return Decimal(result.json()["on_hand_qty"])


def test_stock_is_shared_between_magasinier_and_cashier(pilot):
    product = new_product(pilot)
    with Session(pilot.engine) as db, db.begin():
        keeper = provision_user(db, "magasinier", TEST_PASSWORD, "Magasinier", "STOCK_KEEPER")
        keeper_id = keeper.id
        provision_user(db, "caissier", TEST_PASSWORD, "Caissier", "CASHIER")

    def sign_in(login):
        response = pilot.client.post(
            f"{API}/auth/login", json={"login": login, "password": TEST_PASSWORD}
        )
        assert response.status_code == 200, response.text
        return {"Authorization": f"Bearer {response.json()['access_token']}"}

    def read_levels(headers, expected):
        response = pilot.client.get(
            f"{API}/stock/levels", headers=headers,
            params={"location_id": pilot.location_id, "q": "CIM50-2"},
        )
        assert response.status_code == 200, response.text
        page = response.json()
        assert page["locations"][0]["id"] == pilot.location_id
        assert page["has_more"] is False
        item, = page["items"]
        assert (item["product_id"], item["sku"], item["stock_unit"]) == (product, "CIM-50", "sac")
        assert Decimal(item["on_hand_qty"]) == expected

    owner = sign_in("magasinier")
    cashier = sign_in("caissier")
    read_levels(owner, 10)
    body = {
        "location_id": pilot.location_id,
        "product_id": product,
        "kind": "RECEIPT",
        "quantity": "20",
        "reason": "Bon de livraison 123",
    }
    key_header = {"Idempotency-Key": str(uuid4())}
    denied = pilot.client.post(f"{API}/stock/adjustments", headers={**cashier, **key_header}, json=body)
    assert denied.status_code == 403
    invalid = pilot.client.post(
        f"{API}/stock/adjustments", headers={**owner, **key_header}, json={**body, "quantity": "-20"}
    )
    assert invalid.status_code == 422
    received = pilot.client.post(f"{API}/stock/adjustments", headers={**owner, **key_header}, json=body)
    assert received.status_code == 201, received.text
    repeated = pilot.client.post(f"{API}/stock/adjustments", headers={**owner, **key_header}, json=body)
    assert repeated.json() == received.json()
    read_levels(cashier, 30)
    sale = draft(pilot, product, headers=cashier)
    sold = confirm(pilot, sale, uuid4(), headers=cashier)
    assert sold.status_code == 200, sold.text
    read_levels(owner, 28)
    read_levels(cashier, 28)
    with Session(pilot.engine) as db:
        audit = db.scalars(select(AuditEvent).where(AuditEvent.action == "stock.received")).one()
        assert audit.actor_id == keeper_id


def test_sale_of_two_sacks_replays_same_ticket_and_debits_stock_once(pilot):
    product = new_product(pilot)
    assert pilot.client.get(f"{API}/products", params={"code": "CIM50"}).json()["id"] == product
    sale = draft(pilot, product)
    key = uuid4()
    receipt = confirm(pilot, sale, key)
    assert receipt.status_code == 200, receipt.text
    assert receipt.json()["status"] == "CONFIRMED"
    assert receipt.json()["confirmed_by"] == str(pilot.actor_id)
    assert receipt.json()["payment"]["amount_minor"] == 1_100_000
    assert receipt.json()["payment"]["change_minor"] == 100_000
    assert stock(pilot, product) == 8
    assert confirm(pilot, sale, key).json() == receipt.json()
    assert pilot.client.get(f"{API}/sales/{sale['id']}").json() == receipt.json()
    assert confirm(pilot, sale, key, received=1_300_000).json()["detail"]["code"] == "REPLAY_CONFLICT"
    assert confirm(pilot, sale, uuid4()).json()["detail"]["code"] == "SALE_ALREADY_CONFIRMED"
    assert stock(pilot, product) == 8
    with Session(pilot.engine) as db:
        assert db.scalar(select(func.count()).select_from(Payment)) == 1
        assert db.scalar(select(func.count()).select_from(StockMovement)) == 2
        assert db.scalar(select(func.sum(StockMovement.delta_qty))) == 8
        event = db.scalars(select(AuditEvent).where(AuditEvent.action == "sale.confirmed")).one()
        assert event.actor_id == pilot.actor_id
        assert db.scalar(
            select(func.count()).select_from(OutboxEvent).where(OutboxEvent.event_type == "sale.confirmed")
        ) == 1


def test_competing_sales_cannot_both_sell_the_last_item(pilot):
    product = new_product(pilot, quantity=1)
    with Session(pilot.engine) as db, db.begin():
        register = CashRegister(location_id=UUID(pilot.location_id), name="Caisse secondaire")
        db.add(register)
        db.flush()
        register_id = str(register.id)
    opened = pilot.client.post(f"{API}/cash-sessions", json={"register_id": register_id})
    assert opened.status_code == 201, opened.text
    sales = [
        draft(pilot, product, quantity=1),
        draft(pilot, product, quantity=1, cash_session_id=opened.json()["id"]),
    ]
    ready = Barrier(2)

    def sell(sale):
        ready.wait(timeout=10)
        return confirm(pilot, sale, uuid4(), received=550_000)

    with ThreadPoolExecutor(max_workers=2) as workers:
        replies = list(workers.map(sell, sales))
    assert sorted(response.status_code for response in replies) == [200, 409]
    rejected = next(response for response in replies if response.status_code == 409)
    assert rejected.json()["detail"]["code"] == "INSUFFICIENT_STOCK"
    assert stock(pilot, product) == 0
    with Session(pilot.engine) as db:
        assert db.scalar(select(func.count()).select_from(Payment)) == 1


def test_failure_to_write_audit_rolls_back_checkout_and_allows_retry(pilot):
    product = new_product(pilot)
    sale = draft(pilot, product)
    with pilot.engine.begin() as db:
        db.execute(text("ALTER TABLE audit_events ADD CONSTRAINT test_audit_failure CHECK (action <> 'sale.confirmed')"))
    key = uuid4()
    assert confirm(pilot, sale, key).status_code == 500
    assert stock(pilot, product) == 10
    assert pilot.client.get(f"{API}/sales/{sale['id']}").json()["status"] == "DRAFT"
    with Session(pilot.engine) as db:
        assert db.scalar(select(func.count()).select_from(Payment)) == 0
        assert db.scalar(select(func.count()).select_from(StockMovement)) == 1
        assert db.get(IdempotencyKey, (db.scalar(select(AuditEvent.store_id).limit(1)), "sale.confirm", key)) is None
    with pilot.engine.begin() as db:
        db.execute(text("ALTER TABLE audit_events DROP CONSTRAINT test_audit_failure"))
    assert confirm(pilot, sale, key).status_code == 200
    assert stock(pilot, product) == 8


def test_unit_conversion_and_cash_closure_use_paid_amount_and_real_operator(pilot):
    product = new_product(pilot)
    sale = draft(pilot, product, quantity=2, code="CIM50-2")
    assert Decimal(sale["lines"][0]["stock_qty"]) == 4
    assert sale["total_minor"] == 2_200_000
    assert confirm(pilot, sale, uuid4(), received=2_250_000).status_code == 200
    assert stock(pilot, product) == 6
    with Session(pilot.engine) as db, db.begin():
        closer = provision_user(db, "operateur", TEST_PASSWORD, "Opérateur test", "CASHIER")
        closer_id = closer.id
    logged = pilot.client.post(f"{API}/auth/login", json={"login": "operateur", "password": TEST_PASSWORD})
    assert logged.status_code == 200
    close = pilot.client.post(
        f"{API}/cash-sessions/{pilot.session_id}/close",
        headers={"Authorization": f"Bearer {logged.json()['access_token']}"},
        json={"counted_minor": 2_295_000},
    )
    assert close.status_code == 200, close.text
    assert close.json()["opened_by"] == str(pilot.actor_id)
    assert close.json()["closed_by"] == str(closer_id)
    assert close.json()["expected_minor"] == 2_300_000
    assert close.json()["difference_minor"] == -5_000


def test_stock_user_cannot_confirm_sale_and_opening_cannot_be_posted_twice(pilot):
    product = new_product(pilot)
    sale = draft(pilot, product)
    with Session(pilot.engine) as db, db.begin():
        provision_user(db, "magasinier", TEST_PASSWORD, "Magasinier test", "STOCK_KEEPER")
    logged = pilot.client.post(f"{API}/auth/login", json={"login": "magasinier", "password": TEST_PASSWORD})
    assert logged.status_code == 200
    denied = confirm(pilot, sale, uuid4(), headers={"Authorization": f"Bearer {logged.json()['access_token']}"})
    assert denied.status_code == 403
    opening = pilot.client.post(
        f"{API}/stock/adjustments",
        headers={"Idempotency-Key": str(uuid4())},
        json={
            "location_id": pilot.location_id, "product_id": product,
            "kind": "OPENING", "quantity": 10, "reason": "Stock déjà ouvert",
        },
    )
    assert opening.status_code == 409, opening.text
    assert stock(pilot, product) == 10
    invalid = pilot.client.post(f"{API}/auth/login", json={"login": "absent", "password": TEST_PASSWORD})
    assert invalid.status_code == 401
