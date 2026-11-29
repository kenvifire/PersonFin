"""HTTP layer for linking a bank account via a `BankSyncProvider` (e.g.
SimpleFIN). Follows `accounts.py`'s ownership-scoping style: every route
scopes its query to `current_user.id`, so a connection id that belongs
to another user is indistinguishable from a nonexistent one and
returns 404.

Linking is a two-step flow, deliberately split across two endpoints:
`POST /connections` claims the setup token, stores the resulting
`Connection`, and returns every external account the provider
discovered — nothing is written to `accounts` yet. The caller then
picks which of those to keep via `POST /connections/{id}/link-accounts`,
which is what actually creates `Account` rows. This keeps "claim and
discover" (a provider round-trip) separate from "the user's selection"
(a plain DB write), and lets a user re-run discovery without creating
duplicate accounts for balances they don't want tracked.

`BankSyncError` raised by the provider is handled globally in
`app/main.py` (mirroring `FXRateUnavailable`), not caught here.
"""

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from app.auth.dependencies import get_current_user
from app.crypto import encrypt_token
from app.db import get_db
from app.models import Account, Connection, User
from app.schemas.account import AccountOut
from app.schemas.connection import (
    ConnectionCreateOut,
    ConnectionIn,
    ConnectionOut,
    ConnectionSyncOut,
    ExternalAccountOut,
    LinkAccountIn,
)
from app.services.bank_sync import BankSyncProvider, get_bank_sync_provider
from app.services.fx import FXRateProvider, get_fx_provider
from app.services.sync_runner import sync_connection

router = APIRouter(prefix="/connections", tags=["connections"])


def _get_owned_connection_or_404(connection_id: int, current_user: User, db: Session) -> Connection:
    connection = (
        db.query(Connection)
        .filter(Connection.id == connection_id, Connection.user_id == current_user.id)
        .first()
    )
    if connection is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Connection not found")
    return connection


@router.post("", response_model=ConnectionCreateOut, status_code=status.HTTP_201_CREATED)
def create_connection(
    payload: ConnectionIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    provider: BankSyncProvider = Depends(get_bank_sync_provider),
) -> ConnectionCreateOut:
    access_url = provider.claim(payload.setup_token)
    access_token_encrypted = encrypt_token(access_url)

    # Nothing is persisted until discovery actually succeeds: a transient
    # `fetch_balances` failure right after a successful claim must not leave
    # a dangling `Connection` row with no accounts and no way for the user
    # to retry discovery or delete it.
    #
    # `errlist` errors aren't surfaced here — there's no `Connection` row
    # yet to record them on, and this call is just discovery (nothing is
    # linked/synced yet); they'll be picked up on the first real sync
    # (`sync_connection`) once the user links an account.
    balances, _errlist_errors = provider.fetch_balances(access_url)

    connection = Connection(
        user_id=current_user.id,
        provider="simplefin",
        access_token_encrypted=access_token_encrypted,
    )
    db.add(connection)
    db.commit()
    db.refresh(connection)

    return ConnectionCreateOut(
        connection_id=connection.id,
        accounts=[
            ExternalAccountOut(
                external_account_id=balance.external_account_id,
                name=balance.name,
                currency=balance.currency,
                balance=balance.balance,
            )
            for balance in balances
        ],
    )


@router.post("/{connection_id}/link-accounts", response_model=list[AccountOut])
def link_accounts(
    connection_id: int,
    payload: list[LinkAccountIn],
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[Account]:
    """Creates one `Account` per selection — except when the user is
    effectively *reconnecting* a bank they already linked before (e.g.
    after a broken connection): if an `Account` already exists for this
    user with the same `external_account_id`, it's re-pointed at this new
    `connection_id` instead of creating a second row for the same real
    external account. Without this, reconnecting would duplicate the
    account and double-count its balance in net worth — and the old,
    now-orphaned row can't be cleaned up afterwards (it has snapshot
    history, so `DELETE /accounts/{id}` 409s).

    A full connection-delete/reconnect UX (letting the user explicitly
    retire a broken connection) is out of scope here — this is the
    minimum fix: never silently duplicate.
    """
    connection = _get_owned_connection_or_404(connection_id, current_user, db)

    existing_by_external_id = {
        account.external_account_id: account
        for account in db.query(Account)
        .filter(
            Account.user_id == current_user.id,
            Account.external_account_id.in_([selection.external_account_id for selection in payload]),
        )
        .all()
    }

    accounts: list[Account] = []
    for selection in payload:
        existing = existing_by_external_id.get(selection.external_account_id)
        if existing is not None:
            existing.connection_id = connection.id
            accounts.append(existing)
        else:
            account = Account(
                user_id=current_user.id,
                connection_id=connection.id,
                name=selection.name,
                institution=selection.institution,
                account_type=selection.account_type,
                external_account_id=selection.external_account_id,
                country=selection.country,
            )
            db.add(account)
            accounts.append(account)
    db.commit()
    for account in accounts:
        db.refresh(account)
    return accounts


@router.get("", response_model=list[ConnectionOut])
def list_connections(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[Connection]:
    return db.query(Connection).filter(Connection.user_id == current_user.id).all()


@router.post("/{connection_id}/sync", response_model=ConnectionSyncOut)
def sync_connection_now(
    connection_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    provider: BankSyncProvider = Depends(get_bank_sync_provider),
    fx_provider: FXRateProvider = Depends(get_fx_provider),
) -> Connection:
    connection = _get_owned_connection_or_404(connection_id, current_user, db)
    sync_connection(db, connection, provider, fx_provider)
    db.refresh(connection)
    return connection
