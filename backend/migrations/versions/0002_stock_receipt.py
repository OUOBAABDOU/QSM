"""Autoriser les réceptions directes de stock."""

from alembic import op


revision = "0002"
down_revision = "0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.drop_constraint("ck_stock_operation_kind", "stock_operations", type_="check")
    op.create_check_constraint(
        "ck_stock_operation_kind",
        "stock_operations",
        "kind IN ('OPENING','ADJUSTMENT','RECEIPT','SALE')",
    )


def downgrade() -> None:
    op.drop_constraint("ck_stock_operation_kind", "stock_operations", type_="check")
    op.create_check_constraint(
        "ck_stock_operation_kind",
        "stock_operations",
        "kind IN ('OPENING','ADJUSTMENT','SALE')",
    )
