"""connections: one per linked bank-sync credential, plus sync columns on accounts

Revision ID: 0004_connections
Revises: 0003_uploads
Create Date: 2026-11-29

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa

# revision identifiers, used by Alembic.
revision: str = "0004_connections"
down_revision: Union[str, Sequence[str], None] = "0003_uploads"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Upgrade schema."""
    op.create_table(
        "connections",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("provider", sa.String(), nullable=False),
        sa.Column("access_token_encrypted", sa.String(), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.func.now(), nullable=False),
        sa.Column("last_synced_at", sa.DateTime(), nullable=True),
        sa.Column("last_sync_error", sa.String(), nullable=True),
    )
    op.create_index("ix_connections_user_id", "connections", ["user_id"])

    # batch_alter_table (rather than plain op.add_column) so this also works
    # against SQLite, which can't ALTER a table to add a FK constraint
    # in-place; it's a no-op wrapper on Postgres, the production dialect.
    with op.batch_alter_table("accounts") as batch_op:
        batch_op.add_column(
            sa.Column(
                "connection_id",
                sa.Integer(),
                sa.ForeignKey(
                    "connections.id", ondelete="SET NULL", name="fk_accounts_connection_id_connections"
                ),
                nullable=True,
            )
        )
        batch_op.add_column(sa.Column("external_account_id", sa.String(), nullable=True))
        batch_op.add_column(sa.Column("country", sa.String(), nullable=True))


def downgrade() -> None:
    """Downgrade schema."""
    with op.batch_alter_table("accounts") as batch_op:
        batch_op.drop_column("country")
        batch_op.drop_column("external_account_id")
        batch_op.drop_column("connection_id")
    op.drop_table("connections")
