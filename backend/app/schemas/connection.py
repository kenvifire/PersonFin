"""Pydantic schemas for the `/connections` API."""

from datetime import datetime

from pydantic import BaseModel


class ConnectionIn(BaseModel):
    setup_token: str


class ExternalAccountOut(BaseModel):
    """One balance discovered from the bank-sync provider after claiming
    a connection, not yet linked to any `Account`."""

    external_account_id: str
    name: str
    currency: str
    balance: float


class ConnectionCreateOut(BaseModel):
    connection_id: int
    accounts: list[ExternalAccountOut]


class ConnectionOut(BaseModel):
    id: int
    provider: str
    created_at: datetime
    last_synced_at: datetime | None
    last_sync_error: str | None

    model_config = {"from_attributes": True}


class ConnectionSyncOut(BaseModel):
    """Result of a sync run (`POST /connections/{id}/sync`). 200 even when
    `last_sync_error` is set — the sync ran, this just reports whether it
    succeeded."""

    last_synced_at: datetime | None
    last_sync_error: str | None


class LinkAccountIn(BaseModel):
    """One external account the user chose to link, turned into a real
    `Account` row by `POST /connections/{id}/link-accounts`."""

    external_account_id: str
    name: str
    institution: str
    account_type: str
    country: str
