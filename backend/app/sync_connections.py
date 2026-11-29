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
            try:
                sync_connection(db, connection, provider, fx_provider)
            except Exception:
                logger.exception(
                    "Unexpected error syncing connection %s; continuing with the rest of the run",
                    connection.id,
                )
    finally:
        client.close()
        db.close()


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    main()
