"""Profil d’activité et préférences d’interface USMS."""

import sqlalchemy as sa
from alembic import op

revision = "0009"
down_revision = "0008"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "store_configurations",
        sa.Column("store_id", sa.Uuid(), sa.ForeignKey("stores.id"), primary_key=True),
        sa.Column("activity_profile", sa.String(32), nullable=False),
        sa.Column("language", sa.String(2), nullable=False),
        sa.Column("currency", sa.String(3), nullable=False),
        sa.CheckConstraint("language IN ('fr','en')", name="ck_store_language"),
    )
    op.create_table(
        "interface_preferences",
        sa.Column("user_id", sa.Uuid(), sa.ForeignKey("users.id"), primary_key=True),
        sa.Column("mode", sa.String(12), nullable=False),
        sa.CheckConstraint("mode IN ('simplified','advanced')", name="ck_interface_mode"),
    )


def downgrade() -> None:
    op.drop_table("interface_preferences")
    op.drop_table("store_configurations")
