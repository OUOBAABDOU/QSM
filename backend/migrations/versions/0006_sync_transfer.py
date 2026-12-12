"""Autoriser les opérations de transfert partagées entre appareils."""

import sqlalchemy as sa
from alembic import op


revision = "0006"
down_revision = "0005"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.drop_constraint("ck_stock_operation_kind", "stock_operations", type_="check")
    op.create_check_constraint(
        "ck_stock_operation_kind",
        "stock_operations",
        "kind IN ('OPENING','ADJUSTMENT','RECEIPT','SALE','SYNC_SALE','SYNC_TRANSFER')",
    )


def downgrade() -> None:
    op.drop_constraint("ck_stock_operation_kind", "stock_operations", type_="check")
    op.create_check_constraint(
        "ck_stock_operation_kind",
        "stock_operations",
        "kind IN ('OPENING','ADJUSTMENT','RECEIPT','SALE','SYNC_SALE')",
    )
