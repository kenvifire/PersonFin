"""Daily bank-sync entrypoint.

Loops over every `Connection` row in the database and calls
`sync_connection()` for each. Run via `python -m app.sync_connections`
inside the backend's Docker container — see `deploy/DEPLOYMENT.md` for
the crontab entry that invokes this daily.

`sync_connection()` itself never raises (both `BankSyncError` and a
corrupt stored credential are caught and recorded on
`connection.last_sync_error` — see `app.services.sync_runner`), but this
script still wraps each call in its own try/except as defense in depth:
if some other, unanticipated bug ever slipped past that, one connection's
failure must still never abort the rest of the run.
"""

import logging

import httpx

from app.db import SessionLocal
from app.models import Connection
from app.services.bank_sync import SimpleFINProvider
from app.services.fx import HttpFXRateProvider
from app.services.sync_runner import sync_connection

logger = logging.getLogger(__name__)


def main() -> None:
    db = SessionLocal()
    client = httpx.Client()
    try:
        provider = SimpleFINProvider(client)
        fx_provider = HttpFXRateProvider(client)

        connections = db.query(Connection).order_by(Connection.id).all()
        for connection in connections:
            # Captured before calling `sync_connection`, not read from
            # `connection` afterwards: if the call below fails via a
            # failed flush/commit, SQLAlchemy expires this instance's
            # attributes as part of marking the transaction for rollback,
            # and reading `connection.id` after that would itself trigger
            # a reload query on the now-rollback-only session, raising
            # `PendingRollbackError` from inside this `except` block.
            connection_id = connection.id
            try:
                sync_connection(db, connection, provider, fx_provider)
            except Exception:
                logger.exception(
                    "Unexpected error syncing connection %s; continuing with the rest of the run",
                    connection_id,
                )
                # An exception that escapes `sync_connection` (it only
                # narrowly catches BankSyncError/InvalidToken around the
                # fetch step and ValidationError/FXRateUnavailable around
                # per-account snapshot creation) may have left the shared
                # Session in SQLAlchemy's "pending rollback" state — e.g.
                # a failed flush/commit. Without rolling back here, every
                # subsequent `sync_connection` call on this same session
                # would immediately raise `PendingRollbackError`, silently
                # failing every connection processed after this one.
                db.rollback()
    finally:
        client.close()
        db.close()


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    main()
