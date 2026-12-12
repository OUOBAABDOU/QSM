from alembic import context

from app.config import database_url
from app.db import make_engine
from app.models import Base


def migrate_online(connection):
    context.configure(connection=connection, target_metadata=Base.metadata, compare_type=True)
    with context.begin_transaction():
        context.run_migrations()


if context.is_offline_mode():
    context.configure(
        url=database_url(),
        target_metadata=Base.metadata,
        literal_binds=True,
        dialect_opts={"paramstyle": "named"},
    )
    with context.begin_transaction():
        context.run_migrations()
else:
    connection = context.config.attributes.get("connection")
    if connection is not None:
        migrate_online(connection)
    else:
        engine = make_engine()
        try:
            with engine.connect() as connection:
                migrate_online(connection)
        finally:
            engine.dispose()

