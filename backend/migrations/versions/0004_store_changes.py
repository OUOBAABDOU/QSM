"""Ordonner les opérations partagées du magasin."""

import sqlalchemy as sa
from alembic import op


revision = "0004"
down_revision = "0003"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("stores", sa.Column("sync_position", sa.BigInteger(), server_default="0", nullable=False))
    op.add_column("outbox_events", sa.Column("store_position", sa.BigInteger()))
    op.create_unique_constraint("uq_outbox_store_position", "outbox_events", ["store_id", "store_position"])
    op.drop_constraint("ck_stock_operation_kind", "stock_operations", type_="check")
    op.create_check_constraint(
        "ck_stock_operation_kind", "stock_operations",
        "kind IN ('OPENING','ADJUSTMENT','RECEIPT','SALE','SYNC_SALE')",
    )


def downgrade() -> None:
    op.drop_constraint("ck_stock_operation_kind", "stock_operations", type_="check")
    op.execute("UPDATE stock_operations SET kind = 'ADJUSTMENT' WHERE kind = 'SYNC_SALE'")
    op.create_check_constraint(
        "ck_stock_operation_kind", "stock_operations", "kind IN ('OPENING','ADJUSTMENT','RECEIPT','SALE')",
    )
    op.drop_constraint("uq_outbox_store_position", "outbox_events", type_="unique")
    op.drop_column("outbox_events", "store_position")
    op.drop_column("stores", "sync_position")
