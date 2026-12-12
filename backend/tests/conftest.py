import os
from dataclasses import dataclass
from pathlib import Path
from uuid import UUID, uuid4

import pytest
from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient
from sqlalchemy import Engine
from sqlalchemy.orm import Session
from sqlalchemy.schema import CreateSchema, DropSchema

from app.config import database_url
from app.db import make_engine
from app.main import create_app
from app.seed import provision_user


API = "/api/v1"
TEST_PASSWORD = "Compte-test-QSM-vente!"


@dataclass
class Pilot:
    client: TestClient
    engine: Engine
    actor_id: UUID
    register_id: str
    location_id: str
    session_id: str


@pytest.fixture
def pilot():
    base_url = os.environ.get("QSM_TEST_DATABASE_URL")
    if not base_url:
        pytest.skip("Configurer QSM_TEST_DATABASE_URL pour les tests PostgreSQL.")

    schema = f"qsm_test_{uuid4().hex}"
    admin = make_engine(base_url)
    with admin.begin() as db:
        db.execute(CreateSchema(schema))
    url = database_url(base_url).update_query_dict({"options": f"-csearch_path={schema}"})
    scoped_url = url.render_as_string(hide_password=False)
    engine = make_engine(scoped_url)
    try:
        config = Config(str(Path(__file__).resolve().parents[1] / "alembic.ini"))
        with engine.begin() as db:
            config.attributes["connection"] = db
            command.upgrade(config, "head")
        with Session(engine) as db, db.begin():
            actor = provision_user(db, "proprietaire", TEST_PASSWORD, "Propriétaire test", "OWNER")
            actor_id = actor.id
        with TestClient(create_app(scoped_url), raise_server_exceptions=False) as client:
            login = client.post(f"{API}/auth/login", json={"login": "proprietaire", "password": TEST_PASSWORD})
            assert login.status_code == 200, login.text
            client.headers["Authorization"] = f"Bearer {login.json()['access_token']}"
            register = client.get(f"{API}/cash-registers").json()[0]
            cash = client.post(
                f"{API}/cash-sessions", json={"register_id": register["id"], "opening_minor": 100_000}
            )
            assert cash.status_code == 201, cash.text
            yield Pilot(client, engine, actor_id, register["id"], register["location_id"], cash.json()["id"])
    finally:
        engine.dispose()
        try:
            with admin.begin() as db:
                db.execute(DropSchema(schema, cascade=True))
        finally:
            admin.dispose()

