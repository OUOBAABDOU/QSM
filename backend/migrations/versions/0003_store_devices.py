"""Associer les appareils du magasin."""

import sqlalchemy as sa
from alembic import op


revision = "0003"
down_revision = "0002"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "locations",
        sa.Column("location_type", sa.String(12), nullable=False, server_default="STORE"),
    )
    op.create_check_constraint("ck_location_type", "locations", "location_type IN ('STORE','WAREHOUSE')")
    op.create_table(
        "store_devices",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("store_id", sa.Uuid(), sa.ForeignKey("stores.id"), nullable=False),
        sa.Column("user_id", sa.Uuid(), sa.ForeignKey("users.id"), nullable=False),
        sa.Column("name", sa.String(120), nullable=False),
        sa.Column("paired_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
    )
    op.create_table(
        "device_pairing_codes",
        sa.Column("digest", sa.String(64), primary_key=True),
        sa.Column("store_id", sa.Uuid(), sa.ForeignKey("stores.id"), nullable=False),
        sa.Column("user_id", sa.Uuid(), sa.ForeignKey("users.id"), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("device_id", sa.Uuid(), sa.ForeignKey("store_devices.id")),
    )


def downgrade() -> None:
    op.drop_table("device_pairing_codes")
    op.drop_table("store_devices")
    op.drop_constraint("ck_location_type", "locations", type_="check")
    op.drop_column("locations", "location_type")
