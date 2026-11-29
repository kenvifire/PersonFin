from datetime import datetime
from typing import TYPE_CHECKING

from sqlalchemy import DateTime, ForeignKey, String, func
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db import Base

if TYPE_CHECKING:
    from app.models.connection import Connection
    from app.models.snapshot import Snapshot


class Account(Base):
    __tablename__ = "accounts"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    name: Mapped[str] = mapped_column(String, nullable=False)
    institution: Mapped[str] = mapped_column(String, nullable=False)
    # Free string (e.g. "brokerage", "cash", "rrsp", "crypto") rather than a
    # DB enum, so new account types don't need a migration. Validated at the
    # schema layer instead.
    account_type: Mapped[str] = mapped_column(String, nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now(), nullable=False)

    # The following three columns stay null for manually-entered accounts
    # (screenshot/PDF upload) and are only populated for accounts synced via
    # a linked Connection (see app.models.connection).
    connection_id: Mapped[int | None] = mapped_column(
        ForeignKey("connections.id", ondelete="SET NULL"), nullable=True
    )
    external_account_id: Mapped[str | None] = mapped_column(String, nullable=True)
    country: Mapped[str | None] = mapped_column(String, nullable=True)

    snapshots: Mapped[list["Snapshot"]] = relationship(
        back_populates="account", cascade="all, delete-orphan"
    )
    connection: Mapped["Connection | None"] = relationship(back_populates="accounts")
