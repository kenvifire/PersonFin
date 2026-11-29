from datetime import date

from app.crypto import encrypt_token
from app.models import Account, Connection, Holding, Snapshot, User
from app.services.bank_sync import ExternalBalance
from tests.conftest import FakeBankSyncProvider, FakeFXRateProvider


def _make_user(db_session, email="sync@example.com") -> User:
    user = User(google_sub=f"sub-{email}", email=email)
    db_session.add(user)
    db_session.commit()
    db_session.refresh(user)
    return user


def _make_connection(db_session, user: User) -> Connection:
    connection = Connection(
        user_id=user.id,
        provider="simplefin",
        access_token_encrypted=encrypt_token("https://u:p@example.com/simplefin"),
    )
    db_session.add(connection)
    db_session.commit()
    db_session.refresh(connection)
    return connection


def _make_account(db_session, user: User, connection: Connection, external_account_id="acc-1", country="Canada", name="Chequing") -> Account:
    account = Account(
        user_id=user.id,
        connection_id=connection.id,
        name=name,
        institution="Big Bank",
        account_type="cash",
        external_account_id=external_account_id,
        country=country,
    )
    db_session.add(account)
    db_session.commit()
    db_session.refresh(account)
    return account


def test_sync_connection_creates_a_snapshot_and_holding_per_linked_account(db_session):
    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = _make_connection(db_session, user)
    account = _make_account(db_session, user, connection, external_account_id="acc-1", country="Canada")

    provider = FakeBankSyncProvider(
        balances=[
            ExternalBalance(
                external_account_id="acc-1",
                name="Chequing",
                currency="CAD",
                balance=500.0,
                balance_date=date.today(),
            )
        ]
    )
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)

    db_session.refresh(connection)
    db_session.refresh(account)

    snapshots = db_session.query(Snapshot).filter(Snapshot.account_id == account.id).all()
    assert len(snapshots) == 1
    [snapshot] = snapshots
    assert snapshot.taken_at == date.today()

    holdings = db_session.query(Holding).filter(Holding.snapshot_id == snapshot.id).all()
    assert len(holdings) == 1
    [holding] = holdings
    assert holding.asset_class == "cash"
    assert holding.quantity is None
    assert holding.value == 500.0
    assert holding.currency == "CAD"
    assert holding.country == "Canada"

    assert connection.last_synced_at is not None
    assert connection.last_sync_error is None


def test_sync_connection_skips_an_already_synced_day(db_session):
    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = _make_connection(db_session, user)
    account = _make_account(db_session, user, connection)

    provider = FakeBankSyncProvider(
        balances=[
            ExternalBalance(
                external_account_id="acc-1",
                name="Chequing",
                currency="CAD",
                balance=500.0,
                balance_date=date.today(),
            )
        ]
    )
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)
    sync_connection(db_session, connection, provider, fx_provider)

    snapshots = db_session.query(Snapshot).filter(Snapshot.account_id == account.id).all()
    assert len(snapshots) == 1


def test_sync_connection_records_the_error_and_does_not_raise_on_bank_sync_failure(db_session):
    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = _make_connection(db_session, user)
    _make_account(db_session, user, connection)

    provider = FakeBankSyncProvider(fetch_error="token revoked")
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)

    db_session.refresh(connection)
    assert connection.last_sync_error is not None
    assert "token revoked" in connection.last_sync_error


def test_sync_connection_ignores_a_balance_with_no_matching_linked_account(db_session):
    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = _make_connection(db_session, user)
    account = _make_account(db_session, user, connection, external_account_id="acc-1")

    provider = FakeBankSyncProvider(
        balances=[
            ExternalBalance(
                external_account_id="acc-unlinked",
                name="Discovered Savings",
                currency="CAD",
                balance=1234.0,
                balance_date=date.today(),
            )
        ]
    )
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)

    db_session.refresh(connection)
    assert db_session.query(Snapshot).filter(Snapshot.account_id == account.id).count() == 0
    assert connection.last_sync_error is None


def test_sync_connection_records_a_per_account_error_for_an_unsupported_currency_and_continues(db_session):
    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = _make_connection(db_session, user)
    bad_account = _make_account(db_session, user, connection, external_account_id="acc-bad", name="Bad Currency Account")
    good_account = _make_account(db_session, user, connection, external_account_id="acc-good", name="Good Currency Account")

    provider = FakeBankSyncProvider(
        balances=[
            ExternalBalance(
                external_account_id="acc-bad",
                name="Bad Currency Account",
                currency="GBP",
                balance=200.0,
                balance_date=date.today(),
            ),
            ExternalBalance(
                external_account_id="acc-good",
                name="Good Currency Account",
                currency="CAD",
                balance=300.0,
                balance_date=date.today(),
            ),
        ]
    )
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)

    db_session.refresh(connection)

    assert db_session.query(Snapshot).filter(Snapshot.account_id == bad_account.id).count() == 0
    good_snapshots = db_session.query(Snapshot).filter(Snapshot.account_id == good_account.id).all()
    assert len(good_snapshots) == 1

    assert connection.last_sync_error is not None
    assert "GBP" in connection.last_sync_error


def test_sync_connection_records_the_error_and_does_not_raise_on_corrupt_stored_credential(db_session):
    """A corrupt/undecryptable `access_token_encrypted` (e.g. tampered
    ciphertext, or ciphertext encrypted under a since-rotated key) must
    be treated exactly like a `BankSyncError` from the provider: recorded
    on `last_sync_error`, never raised. Otherwise one connection with a
    bad stored credential would abort an entire sync run (Task 5's daily
    loop runs over every connection in one process)."""
    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = Connection(
        user_id=user.id,
        provider="simplefin",
        access_token_encrypted="not-a-valid-fernet-token",
    )
    db_session.add(connection)
    db_session.commit()
    db_session.refresh(connection)
    _make_account(db_session, user, connection)

    provider = FakeBankSyncProvider()
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)

    db_session.refresh(connection)
    assert connection.last_sync_error is not None


def test_sync_connection_surfaces_errlist_entries_even_when_balances_parse_fine(db_session):
    """SimpleFIN's `errlist` (e.g. one linked institution needing re-auth)
    is a connection-level problem independent of whether every balance in
    this response happened to parse and sync fine — it must never be
    silently dropped just because `balances` succeeded."""
    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = _make_connection(db_session, user)
    account = _make_account(db_session, user, connection, external_account_id="acc-1")

    provider = FakeBankSyncProvider(
        balances=[
            ExternalBalance(
                external_account_id="acc-1",
                name="Chequing",
                currency="CAD",
                balance=500.0,
                balance_date=date.today(),
            )
        ],
        errlist_errors=["bad-creds: Re-authentication required for Example Bank"],
    )
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)

    db_session.refresh(connection)
    # The balance that *did* parse fine still synced.
    assert db_session.query(Snapshot).filter(Snapshot.account_id == account.id).count() == 1
    assert connection.last_sync_error is not None
    assert "Re-authentication required for Example Bank" in connection.last_sync_error


def test_sync_connection_treats_a_stale_balance_as_an_error_and_skips_the_snapshot(db_session):
    """A balance dated more than a couple of days ago must not be written
    into a snapshot dated *today* — that would silently mask a connected
    account having actually gone stale (e.g. a provider-side refresh
    quietly failing) behind what looks like a fresh, current value."""
    from datetime import timedelta

    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = _make_connection(db_session, user)
    account = _make_account(db_session, user, connection, external_account_id="acc-1")

    stale_date = date.today() - timedelta(days=5)
    provider = FakeBankSyncProvider(
        balances=[
            ExternalBalance(
                external_account_id="acc-1",
                name="Chequing",
                currency="CAD",
                balance=500.0,
                balance_date=stale_date,
            )
        ]
    )
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)

    db_session.refresh(connection)
    assert db_session.query(Snapshot).filter(Snapshot.account_id == account.id).count() == 0
    assert connection.last_sync_error is not None
    assert "5 days old" in connection.last_sync_error


def test_sync_connection_allows_a_balance_dated_within_the_staleness_window(db_session):
    """A balance from a couple of days ago (not stale yet) must still
    sync normally — the staleness guard shouldn't be so aggressive it
    rejects completely ordinary provider-refresh lag."""
    from datetime import timedelta

    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = _make_connection(db_session, user)
    account = _make_account(db_session, user, connection, external_account_id="acc-1")

    provider = FakeBankSyncProvider(
        balances=[
            ExternalBalance(
                external_account_id="acc-1",
                name="Chequing",
                currency="CAD",
                balance=500.0,
                balance_date=date.today() - timedelta(days=2),
            )
        ]
    )
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)

    db_session.refresh(connection)
    assert db_session.query(Snapshot).filter(Snapshot.account_id == account.id).count() == 1
    assert connection.last_sync_error is None


def test_sync_connection_records_a_readable_message_for_a_negative_balance_and_continues(db_session):
    """SimpleFIN reports liability balances (credit cards, lines of
    credit) as negative, which `HoldingIn.value`'s `ge=0` constraint
    rejects. The resulting `last_sync_error` must be a short, specific,
    human-readable message — never the raw multi-line pydantic
    `ValidationError` dump — and the failure must stay isolated to that
    one account: another account on the same connection still syncs."""
    from app.services.sync_runner import sync_connection

    user = _make_user(db_session)
    connection = _make_connection(db_session, user)
    liability_account = _make_account(
        db_session, user, connection, external_account_id="acc-cc", name="Visa Card"
    )
    good_account = _make_account(
        db_session, user, connection, external_account_id="acc-good", name="Chequing"
    )

    provider = FakeBankSyncProvider(
        balances=[
            ExternalBalance(
                external_account_id="acc-cc",
                name="Visa Card",
                currency="CAD",
                balance=-543.21,
                balance_date=date.today(),
            ),
            ExternalBalance(
                external_account_id="acc-good",
                name="Chequing",
                currency="CAD",
                balance=1000.0,
                balance_date=date.today(),
            ),
        ]
    )
    fx_provider = FakeFXRateProvider()

    sync_connection(db_session, connection, provider, fx_provider)

    db_session.refresh(connection)
    assert db_session.query(Snapshot).filter(Snapshot.account_id == liability_account.id).count() == 0
    assert db_session.query(Snapshot).filter(Snapshot.account_id == good_account.id).count() == 1

    assert connection.last_sync_error is not None
    assert connection.last_sync_error == (
        "Visa Card: balance is negative (liability accounts aren't supported yet)"
    )
    # Never the raw pydantic dump.
    assert "validation error" not in connection.last_sync_error.lower()
    assert "ge=0" not in connection.last_sync_error
