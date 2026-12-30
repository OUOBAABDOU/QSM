"""Limites partagées des tentatives d’authentification."""

import sqlalchemy as sa
from alembic import op

revision = "0008"
down_revision = "0007"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "auth_attempt_limits",
        sa.Column("key", sa.String(64), primary_key=True),
        sa.Column("attempts", sa.Integer(), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_auth_attempt_limits_expires_at", "auth_attempt_limits", ["expires_at"])


def downgrade() -> None:
    op.drop_table("auth_attempt_limits")
