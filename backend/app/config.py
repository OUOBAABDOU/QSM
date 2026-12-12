import os

from sqlalchemy.engine import URL, make_url


def database_url(value: str | None = None) -> URL:
    configured = value or os.environ.get("DATABASE_URL")
    if not configured:
        raise RuntimeError("Configurer DATABASE_URL pour le pilote QSM.")
    url = make_url(configured)
    if url.drivername != "postgresql+psycopg":
        raise RuntimeError("Utiliser une URL PostgreSQL avec le pilote psycopg.")
    return url

