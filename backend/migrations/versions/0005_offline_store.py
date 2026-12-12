"""Réserver du stock aux caisses et suivre la reprise du magasin."""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB


revision = "0005"
down_revision = "0004"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "device_sync_access",
        sa.Column("device_id", sa.Uuid(), sa.ForeignKey("store_devices.id"), primary_key=True),
        sa.Column("token_hash", sa.String(64), nullable=False, unique=True),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_table(
        "offline_registers",
        sa.Column("device_id", sa.Uuid(), sa.ForeignKey("store_devices.id"), primary_key=True),
        sa.Column("register_id", sa.String(64), primary_key=True),
        sa.Column("name", sa.String(120), nullable=False),
        sa.Column("location_id", sa.Uuid(), sa.ForeignKey("locations.id")),
        sa.Column("active", sa.Boolean(), nullable=False, server_default=sa.true()),
    )
    op.create_table(
        "offline_stock_quotas",
        sa.Column("device_id", sa.Uuid(), primary_key=True),
        sa.Column("register_id", sa.String(64), primary_key=True),
        sa.Column("location_id", sa.Uuid(), sa.ForeignKey("locations.id"), primary_key=True),
        sa.Column("product_id", sa.Uuid(), sa.ForeignKey("products.id"), primary_key=True),
        sa.Column("granted_qty", sa.Numeric(18, 6), nullable=False),
        sa.Column("used_qty", sa.Numeric(18, 6), nullable=False, server_default="0"),
        sa.ForeignKeyConstraint(
            ["device_id", "register_id"], ["offline_registers.device_id", "offline_registers.register_id"],
        ),
        sa.CheckConstraint("granted_qty > 0 AND used_qty >= 0 AND used_qty <= granted_qty", name="ck_offline_stock_quota"),
    )
    op.create_index("ix_offline_stock_quota_stock", "offline_stock_quotas", ["location_id", "product_id"])
    op.create_table(
        "store_sync_conflicts",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("store_id", sa.Uuid(), sa.ForeignKey("stores.id"), nullable=False),
        sa.Column("device_id", sa.Uuid(), sa.ForeignKey("store_devices.id"), nullable=False),
        sa.Column("operation_id", sa.Uuid(), nullable=False),
        sa.Column("direction", sa.String(8), nullable=False),
        sa.Column("reference", sa.String(240), nullable=False),
        sa.Column("author", sa.String(120), nullable=False),
        sa.Column("reason", sa.String(800), nullable=False),
        sa.Column("evidence", JSONB(), nullable=False),
        sa.Column("retryable", sa.Boolean(), nullable=False),
        sa.Column("reported_by", sa.Uuid(), sa.ForeignKey("users.id"), nullable=False),
        sa.Column("reported_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("decision", sa.String(8)),
        sa.Column("decision_note", sa.String(800)),
        sa.Column("decided_by", sa.Uuid(), sa.ForeignKey("users.id")),
        sa.Column("decided_at", sa.DateTime(timezone=True)),
        sa.CheckConstraint("direction IN ('OUTGOING','INCOMING')", name="ck_sync_conflict_direction"),
        sa.CheckConstraint("decision IN ('RETRY','RESOLVED')", name="ck_sync_conflict_decision"),
    )
    op.create_index("ix_sync_conflict_store_date", "store_sync_conflicts", ["store_id", "reported_at"])


def downgrade() -> None:
    op.drop_table("store_sync_conflicts")
    op.drop_table("offline_stock_quotas")
    op.drop_table("offline_registers")
    op.drop_table("device_sync_access")
