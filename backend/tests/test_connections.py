from datetime import date

from app.main import app
from app.models import Account, Connection
from app.services.bank_sync import ExternalBalance, get_bank_sync_provider
from tests.conftest import FakeBankSyncProvider


def _use_bank_sync_provider(provider) -> None:
    app.dependency_overrides[get_bank_sync_provider] = lambda: provider


def _claim_connection(client, headers, balances=None) -> dict:
    """POSTs /connections with a fake provider that discovers `balances`
    (one fixed "Chequing" balance by default) and returns the parsed
    response body."""
    if balances is None:
        balances = [
            ExternalBalance(
                external_account_id="acc-1",
                name="Chequing",
                currency="CAD",
                balance=500.0,
                balance_date=date.today(),
            )
        ]
    _use_bank_sync_provider(FakeBankSyncProvider(balances=balances))
    response = client.post("/connections", json={"setup_token": "anything"}, headers=headers)
    assert response.status_code == 201
    return response.json()


def test_post_connections_claims_and_lists_discovered_accounts(client, auth_header_for):
    headers = auth_header_for("claim@example.com")

    body = _claim_connection(client, headers)

    assert "connection_id" in body
    assert body["accounts"] == [
        {"external_account_id": "acc-1", "name": "Chequing", "currency": "CAD", "balance": 500.0}
    ]


def test_post_connections_surfaces_claim_failure_as_401(client, auth_header_for):
    """A `BankSyncError` with category="auth" (bad/reused setup token)
    is surfaced as 401, the same status this codebase already uses for
    `InvalidGoogleToken` (see `app/routers/auth.py`)."""
    headers = auth_header_for("claimfail@example.com")
    _use_bank_sync_provider(FakeBankSyncProvider(claim_error="setup token already used"))

    response = client.post("/connections", json={"setup_token": "anything"}, headers=headers)

    assert response.status_code == 401


def test_post_connections_surfaces_fetch_balances_failure_as_503(client, auth_header_for):
    """Any other `BankSyncError` category (e.g. a transport failure while
    fetching balances) is a transient upstream dependency failure, same
    treatment as `FXRateUnavailable` -> 503."""
    headers = auth_header_for("fetchfail@example.com")
    _use_bank_sync_provider(FakeBankSyncProvider(fetch_error="upstream timed out"))

    response = client.post("/connections", json={"setup_token": "anything"}, headers=headers)

    assert response.status_code == 503


def test_post_connections_leaves_no_connection_row_when_fetch_balances_fails(
    client, auth_header_for, db_session
):
    """A successful `claim()` followed by a failing `fetch_balances()` must
    not leave a dangling `Connection` row behind — nothing is persisted
    until discovery actually succeeds."""
    headers = auth_header_for("fetchfailcleanup@example.com")
    _use_bank_sync_provider(FakeBankSyncProvider(fetch_error="upstream timed out"))

    response = client.post("/connections", json={"setup_token": "anything"}, headers=headers)

    assert response.status_code == 503
    assert db_session.query(Connection).count() == 0


def test_link_accounts_creates_account_rows_with_connection_fields(client, auth_header_for, db_session):
    headers = auth_header_for("link@example.com")
    claimed = _claim_connection(client, headers)
    connection_id = claimed["connection_id"]

    response = client.post(
        f"/connections/{connection_id}/link-accounts",
        json=[
            {
                "external_account_id": "acc-1",
                "name": "Chequing",
                "institution": "Big Bank",
                "account_type": "cash",
                "country": "CA",
            }
        ],
        headers=headers,
    )

    assert response.status_code == 200
    body = response.json()
    assert len(body) == 1
    assert body[0]["name"] == "Chequing"
    assert body[0]["institution"] == "Big Bank"
    assert body[0]["account_type"] == "cash"
    assert "id" in body[0]

    account = db_session.query(Account).filter(Account.id == body[0]["id"]).one()
    assert account.connection_id == connection_id
    assert account.external_account_id == "acc-1"
    assert account.country == "CA"


def test_link_accounts_404s_for_connection_not_owned_by_user(client, auth_header_for):
    headers_a = auth_header_for("owner@example.com")
    headers_b = auth_header_for("intruder@example.com")
    claimed = _claim_connection(client, headers_a)

    response = client.post(
        f"/connections/{claimed['connection_id']}/link-accounts",
        json=[
            {
                "external_account_id": "acc-1",
                "name": "Chequing",
                "institution": "Big Bank",
                "account_type": "cash",
                "country": "CA",
            }
        ],
        headers=headers_b,
    )

    assert response.status_code == 404


def test_get_connections_lists_staleness_fields(client, auth_header_for):
    headers = auth_header_for("list@example.com")
    claimed = _claim_connection(client, headers)

    response = client.get("/connections", headers=headers)

    assert response.status_code == 200
    body = response.json()
    assert len(body) == 1
    [conn] = body
    assert conn["id"] == claimed["connection_id"]
    assert conn["provider"] == "simplefin"
    assert conn["last_synced_at"] is None
    assert conn["last_sync_error"] is None
    assert "created_at" in conn


def test_get_connections_scoped_to_user(client, auth_header_for):
    headers_a = auth_header_for("conna@example.com")
    headers_b = auth_header_for("connb@example.com")
    _claim_connection(client, headers_a)

    assert len(client.get("/connections", headers=headers_a).json()) == 1
    assert client.get("/connections", headers=headers_b).json() == []


def test_post_sync_returns_200_with_populated_sync_fields(client, auth_header_for):
    headers = auth_header_for("sync@example.com")
    claimed = _claim_connection(client, headers)
    connection_id = claimed["connection_id"]
    client.post(
        f"/connections/{connection_id}/link-accounts",
        json=[
            {
                "external_account_id": "acc-1",
                "name": "Chequing",
                "institution": "Big Bank",
                "account_type": "cash",
                "country": "CA",
            }
        ],
        headers=headers,
    )

    response = client.post(f"/connections/{connection_id}/sync", headers=headers)

    assert response.status_code == 200
    body = response.json()
    assert body["last_synced_at"] is not None
    assert body["last_sync_error"] is None


def test_post_sync_404s_for_connection_not_owned_by_user(client, auth_header_for):
    headers_owner = auth_header_for("syncowner@example.com")
    headers_intruder = auth_header_for("syncintruder@example.com")
    claimed = _claim_connection(client, headers_owner)

    response = client.post(f"/connections/{claimed['connection_id']}/sync", headers=headers_intruder)

    assert response.status_code == 404
