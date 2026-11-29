"""Shared bank-sync execution: pulls balances from a `BankSyncProvider`
and writes them as snapshots.

`sync_connection()` is the one function both the daily sync script
(Task 5) and the manual `POST /connections/{id}/sync` endpoint call.
It never raises — a provider failure (`BankSyncError`) or a single
account's bad data (an unsupported currency, a stale FX rate) is
recorded on `connection.last_sync_error` instead, so one broken
connection or one bad account never aborts the rest of a sync run.

Snapshots are built via `services.snapshots.create_snapshot` — the same
function manual statement uploads call — rather than constructing
`Snapshot`/`Holding` rows by hand, so a synced snapshot and a
manually-uploaded one go through identical `value_usd`/`fx_rate_to_usd`
locking logic.
"""

from datetime import date, datetime, timezone

from cryptography.fernet import InvalidToken
from pydantic import ValidationError
from sqlalchemy.orm import Session

from app.crypto import decrypt_token
from app.models import Connection, Snapshot
from app.schemas.snapshot import HoldingIn, SnapshotIn
from app.services.bank_sync import BankSyncError, BankSyncProvider
from app.services.fx import FXRateProvider, FXRateUnavailable
from app.services.snapshots import create_snapshot


def sync_connection(
    db: Session,
    connection: Connection,
    provider: BankSyncProvider,
    fx_provider: FXRateProvider,
) -> None:
    try:
        credential = decrypt_token(connection.access_token_encrypted)
        balances = provider.fetch_balances(credential)
    except (BankSyncError, InvalidToken) as exc:
        # `InvalidToken` (raised by `Fernet.decrypt` for any corrupt,
        # tampered, or otherwise undecryptable ciphertext — see
        # `cryptography.fernet`) must be caught right alongside
        # `BankSyncError`: a broken stored credential is just as much a
        # per-connection failure as a rejected one, and must never let
        # one bad connection abort the rest of a sync run.
        message = str(exc) or "stored access credential could not be decrypted"
        connection.last_sync_error = message
        db.commit()
        return

    today = date.today()
    accounts_by_external_id = {
        account.external_account_id: account
        for account in connection.accounts
        if account.external_account_id
    }

    errors: list[str] = []
    for balance in balances:
        account = accounts_by_external_id.get(balance.external_account_id)
        if account is None:
            # A balance the provider discovered but the user never linked
            # to an Account — not an error, just nothing to sync.
            continue

        already_synced_today = (
            db.query(Snapshot.id)
            .filter(Snapshot.account_id == account.id, Snapshot.taken_at == today)
            .first()
            is not None
        )
        if already_synced_today:
            continue

        try:
            snapshot_in = SnapshotIn(
                taken_at=today,
                holdings=[
                    HoldingIn(
                        label=account.name,
                        asset_class="cash",
                        quantity=None,
                        value=balance.balance,
                        currency=balance.currency,
                        country=account.country or "Unknown",
                    )
                ],
            )
            create_snapshot(db, account, snapshot_in, fx_provider)
        except (ValidationError, FXRateUnavailable) as exc:
            errors.append(f"{account.name}: {exc}")

    # `last_synced_at` is a naive `DateTime` column (like every other
    # timestamp column in this codebase), so store a naive UTC value
    # rather than the deprecated `datetime.utcnow()`.
    connection.last_synced_at = datetime.now(timezone.utc).replace(tzinfo=None)
    connection.last_sync_error = "; ".join(errors) if errors else None
    db.commit()
