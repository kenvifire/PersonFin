# Account Aggregation (Phase 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add per-account bank sync (manual vs. connected), one real provider (SimpleFIN) wired up end-to-end for daily balance-only sync, and a uniform staleness/confirm-no-change flow across every account.

**Architecture:** A new `Connection` model (one per linked SimpleFIN credential) and two new nullable columns on `Account` (`connection_id`, `external_account_id`, plus `country`). A `bank_sync` service follows the project's existing exception+Protocol+implementation+dependency shape exactly (`services/insights.py`/`services/projections.py`). A single `sync_connection()` function does the actual work of pulling balances and writing snapshots; both the daily cron script and the manual "sync now" endpoint call it, so there's one sync code path, not two. Manual accounts are entirely unaffected except for a new, optional "confirm no change" action and a frontend-only change from an absolute to a relative staleness display.

**Tech Stack:** FastAPI, SQLAlchemy, Alembic, `httpx` (already a dependency), `cryptography` (new, for Fernet encryption of stored access credentials), Flutter/Provider (existing frontend stack).

**Spec:** `docs/superpowers/specs/2026-11-29-account-aggregation-design.md`

## Global Constraints

- No new in-process scheduler — the daily sync runs via a standalone script invoked from a VPS crontab entry, matching `deploy/backup-postgres.sh`'s own pattern exactly.
- Every service's exception type carries a `category: str` field (default `"unknown"`), exactly like `InsightGenerationFailed`/`ProjectionFailed` in `backend/app/services/insights.py`/`projections.py`.
- The SimpleFIN access URL (a full URL with embedded HTTP Basic Auth credentials) is encrypted at rest via Fernet before being stored in the `connections` table — never stored or logged in plaintext.
- Synced accounts get **balance-only** snapshots (one `Snapshot` with exactly one `Holding` per sync day) — SimpleFIN's protocol has no holdings/shares/cost-basis data at all (confirmed directly against `simplefin.org/protocol.html`, v2.0.0-draft), so this isn't a hedge, it's the only data available.
- `flutter analyze`/backend test suite stay green throughout.

## Review Focus

- A connection whose access credential has been revoked (SimpleFIN returns HTTP 403 from `/accounts`) must record a visible error and must **not** crash the sync run for every other connection — a reasonable person expects one broken bank link to never silently stop their other accounts from updating (Tasks 4–5).
- Running the daily sync script twice in the same day (or a manual "sync now" right after the cron already ran) must not create two snapshots for the same account on the same date (Tasks 4–5).
- "Confirm no change" on an account with zero existing snapshots (nothing to copy) must fail clearly, not silently create an empty/garbage snapshot (Task 6).
- "Confirm no change" must be rejected (409) for a synced account — it only makes sense for manual ones, per the design's anti-goal that a connection's own staleness is a sync failure to surface, not something a user manually papers over (Task 6).
- The SimpleFIN setup-token claim can itself fail (SimpleFIN's spec: a 403 here can mean the token was already used, or worse, that it's been compromised) — this must surface a clear error during the "connect a bank" flow, not a generic 500 (Task 3).
- SimpleFIN can report a balance in any currency string; `HoldingIn`'s validator only accepts `SUPPORTED_CURRENCIES` (+ `"CRYPTO"`). One linked account reporting an unsupported currency must record a per-account error and still let every other account on the same connection sync normally (Task 4).

---

### Task 1: Data model — `Connection`, `Account` additions, encryption helper

**Files:**
- Create: `backend/app/models/connection.py`
- Modify: `backend/app/models/account.py`
- Modify: `backend/app/models/__init__.py`
- Create: `backend/app/crypto.py`
- Modify: `backend/app/config.py`
- Modify: `backend/requirements.txt`
- Modify: `backend/tests/conftest.py`
- Modify: `.env.example`
- Create: `backend/alembic/versions/0004_connections.py`
- Test: `backend/tests/test_crypto.py`

**Interfaces:**
- Produces: `Connection` model (`id`, `user_id`, `provider: str`, `access_token_encrypted: str`, `created_at`, `last_synced_at: datetime | None`, `last_sync_error: str | None`, `accounts: list[Account]` relationship). `Account` gains `connection_id: int | None`, `external_account_id: str | None`, `country: str | None`, and a `connection: Connection | None` relationship. `app.crypto.encrypt_token(plaintext: str) -> str` / `app.crypto.decrypt_token(ciphertext: str) -> str`. `Settings.encryption_key: str` (required).

- [ ] **Step 1: Add `cryptography` to `backend/requirements.txt`**

Check the latest stable version (`pip index versions cryptography` or PyPI) and pin it exactly, matching every other entry in this file (e.g. `cryptography==44.0.0` — use whatever the actual current stable release is).

- [ ] **Step 2: Write the failing test for the encryption helper**

```python
# backend/tests/test_crypto.py
from app.crypto import encrypt_token, decrypt_token

def test_round_trips_a_token():
    ciphertext = encrypt_token("https://user:pass@bridge.simplefin.org/simplefin")
    assert ciphertext != "https://user:pass@bridge.simplefin.org/simplefin"
    assert decrypt_token(ciphertext) == "https://user:pass@bridge.simplefin.org/simplefin"
```

- [ ] **Step 3: Add `ENCRYPTION_KEY` to `backend/tests/conftest.py`'s test-environment defaults**

Add this import and line to the top of `conftest.py`, alongside the existing `os.environ.setdefault` calls (same place as `JWT_SECRET` etc.) — do this now, before running the test below, since `app.config.Settings` will require this env var to exist the moment any test imports anything from `app.*`:

```python
from cryptography.fernet import Fernet
os.environ.setdefault("ENCRYPTION_KEY", Fernet.generate_key().decode())
```

Place the `from cryptography.fernet import Fernet` import with the other early imports at the top of the file, before the `os.environ.setdefault` calls that use it.

- [ ] **Step 4: Run test to verify it fails**

Run: `cd backend && .venv/bin/pytest tests/test_crypto.py -v`
Expected: FAIL — `app.crypto` doesn't exist yet (not a missing-`ENCRYPTION_KEY` error, since Step 3 already set it).

- [ ] **Step 5: Add `encryption_key: str` to `Settings` in `backend/app/config.py`**

Add it alongside the other required secrets (`jwt_secret`, etc.) — no default, required like the rest.

- [ ] **Step 6: Implement `backend/app/crypto.py`**

```python
from cryptography.fernet import Fernet
from app.config import get_settings

def encrypt_token(plaintext: str) -> str:
    return Fernet(get_settings().encryption_key.encode()).encrypt(plaintext.encode()).decode()

def decrypt_token(ciphertext: str) -> str:
    return Fernet(get_settings().encryption_key.encode()).decrypt(ciphertext.encode()).decode()
```

(`get_settings()` is `@lru_cache`d already — no need to cache the `Fernet` instance separately.)

- [ ] **Step 7: Run test to verify it passes**

Run: `cd backend && .venv/bin/pytest tests/test_crypto.py -v`
Expected: PASS

- [ ] **Step 8: Create `backend/app/models/connection.py`**

```python
class Connection(Base):
    __tablename__ = "connections"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    provider: Mapped[str] = mapped_column(String, nullable=False)
    access_token_encrypted: Mapped[str] = mapped_column(String, nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now(), nullable=False)
    last_synced_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    last_sync_error: Mapped[str | None] = mapped_column(String, nullable=True)

    accounts: Mapped[list["Account"]] = relationship(back_populates="connection")
```

Follow `app/models/account.py`'s existing import/docstring style exactly.

- [ ] **Step 9: Modify `backend/app/models/account.py`**

Add `connection_id: Mapped[int | None] = mapped_column(ForeignKey("connections.id", ondelete="SET NULL"), nullable=True)`, `external_account_id: Mapped[str | None] = mapped_column(String, nullable=True)`, `country: Mapped[str | None] = mapped_column(String, nullable=True)`, and `connection: Mapped["Connection | None"] = relationship(back_populates="accounts")` to the `Account` class. Add `Connection` to the `TYPE_CHECKING` import block the same way `Snapshot` already is.

- [ ] **Step 10: Register `Connection` in `backend/app/models/__init__.py`**

Add the import and the `__all__` entry, alphabetically, matching the existing style.

- [ ] **Step 11: Create the Alembic migration**

Run `cd backend && .venv/bin/alembic revision -m "add connections table"` from `backend/`, then fill in `upgrade()`/`downgrade()` to: create the `connections` table (columns as in Step 8) and add the three nullable columns + FK to `accounts` (as in Step 9). Name the generated file `0004_connections.py` if the auto-generated filename differs (rename it to keep the project's `000N_description.py` convention).

- [ ] **Step 12: Run the full backend test suite**

Run: `cd backend && .venv/bin/python -m pytest -q`
Expected: all passing (this task adds no new behavior tests beyond `test_crypto.py`, but must not break anything existing).

- [ ] **Step 13: Add `ENCRYPTION_KEY` to `.env.example`**

Add it to the "Backend" section, with a comment explaining it's a Fernet key (generate with `python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"`) used to encrypt stored bank-connection credentials.

- [ ] **Step 14: Commit**

```bash
git add backend/requirements.txt backend/app/crypto.py backend/app/config.py backend/app/models/connection.py backend/app/models/account.py backend/app/models/__init__.py backend/alembic/versions/0004_connections.py backend/tests/conftest.py backend/tests/test_crypto.py .env.example
git commit -m "feat: add Connection model, Account sync columns, and token encryption"
```

---

### Task 2: `bank_sync` service — SimpleFIN provider

**Files:**
- Create: `backend/app/services/bank_sync.py`
- Test: `backend/tests/test_bank_sync.py`

**Interfaces:**
- Consumes: nothing from earlier tasks (standalone service module).
- Produces: `BankSyncError(Exception)` with `__init__(self, message: str = "", category: str = "unknown")` (same shape as `InsightGenerationFailed`). `ExternalBalance` (a small dataclass: `external_account_id: str`, `name: str`, `currency: str`, `balance: float`, `balance_date: date`). `BankSyncProvider(Protocol)` with two methods: `claim(self, setup_token: str) -> str` and `fetch_balances(self, credential: str) -> list[ExternalBalance]`. `SimpleFINProvider` implementing both, taking an `httpx.Client` in its constructor like `HttpFXRateProvider`/`OpenAIVisionExtractor` do. `get_bank_sync_provider()` — a FastAPI dependency (generator, `httpx.Client` opened and closed in `finally`, same shape as `get_fx_provider()`) yielding `SimpleFINProvider`.

- [ ] **Step 1: Write the failing tests**

```python
import base64
import httpx
import pytest
from app.services.bank_sync import BankSyncError, ExternalBalance, SimpleFINProvider

def _client_with(handler):
    return httpx.Client(transport=httpx.MockTransport(handler))

def test_claim_decodes_setup_token_and_posts_to_it():
    posted_urls = []
    def handler(request):
        posted_urls.append(str(request.url))
        return httpx.Response(200, text="https://user:pass@bridge.simplefin.org/simplefin")

    setup_token = base64.b64encode(b"https://bridge.simplefin.org/simplefin/claim/demo").decode()
    provider = SimpleFINProvider(_client_with(handler))

    access_url = provider.claim(setup_token)

    assert access_url == "https://user:pass@bridge.simplefin.org/simplefin"
    assert posted_urls == ["https://bridge.simplefin.org/simplefin/claim/demo"]

def test_claim_raises_on_403():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(403)))
    setup_token = base64.b64encode(b"https://bridge.simplefin.org/simplefin/claim/demo").decode()

    with pytest.raises(BankSyncError) as exc_info:
        provider.claim(setup_token)
    assert exc_info.value.category == "auth"

def test_fetch_balances_parses_accounts():
    def handler(request):
        assert request.url.params["balances-only"] == "1"
        return httpx.Response(200, json={
            "accounts": [
                {"id": "acc-1", "name": "Chequing", "currency": "CAD", "balance": "1234.56", "balance-date": 1700000000},
            ],
            "errlist": [],
        })

    provider = SimpleFINProvider(_client_with(handler))
    balances = provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")

    assert balances == [
        ExternalBalance(external_account_id="acc-1", name="Chequing", currency="CAD", balance=1234.56, balance_date=date.fromtimestamp(1700000000)),
    ]

def test_fetch_balances_raises_auth_error_on_403():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(403)))

    with pytest.raises(BankSyncError) as exc_info:
        provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")
    assert exc_info.value.category == "auth"

def test_fetch_balances_raises_payment_required_on_402():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(402)))

    with pytest.raises(BankSyncError) as exc_info:
        provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")
    assert exc_info.value.category == "payment_required"

def test_fetch_balances_raises_transport_on_network_error():
    def handler(request):
        raise httpx.ConnectError("boom", request=request)
    provider = SimpleFINProvider(_client_with(handler))

    with pytest.raises(BankSyncError) as exc_info:
        provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")
    assert exc_info.value.category == "transport"
```

(Add the `date`/`datetime` imports the test file needs.)

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd backend && .venv/bin/pytest tests/test_bank_sync.py -v`
Expected: FAIL — `app.services.bank_sync` doesn't exist yet.

- [ ] **Step 3: Implement `backend/app/services/bank_sync.py`**

`claim(setup_token)`: base64-decode `setup_token` (standard base64, `base64.b64decode`), `POST` the decoded URL with no body, return `response.text.strip()` on 200; raise `BankSyncError(category="auth")` on 403 (per SimpleFIN's spec, a 403 here means the token was already used or is compromised), `BankSyncError(category="http_status")` on any other non-200, `BankSyncError(category="transport")` on an `httpx.HTTPError`.

`fetch_balances(credential)`: parse `credential` with `urllib.parse.urlsplit` to pull out `username`/`password`/the base URL without userinfo; `GET` `{base_url}/accounts` with `params={"balances-only": "1", "version": "2"}` and `auth=(username, password)` (pass Basic Auth explicitly via httpx's `auth` parameter — don't rely on embedded URL credentials being auto-parsed). On 403 → `category="auth"`; on 402 → `category="payment_required"`; on any other non-200 → `category="http_status"`; on `httpx.HTTPError` → `category="transport"`; on a response body that doesn't parse as JSON or is missing the `accounts` key → `category="invalid_response"`. For each entry in the response's `accounts` array, build an `ExternalBalance` from `id`→`external_account_id`, `name`, `currency`, `float(balance)`, `date.fromtimestamp(balance-date)` (note the hyphenated JSON key `balance-date` — access it as `account["balance-date"]`, not an attribute).

`get_bank_sync_provider()`: mirror `get_fx_provider()` exactly — open an `httpx.Client()`, yield `SimpleFINProvider(client)`, close the client in `finally`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd backend && .venv/bin/pytest tests/test_bank_sync.py -v`
Expected: PASS

- [ ] **Step 5: Run the full backend test suite**

Run: `cd backend && .venv/bin/python -m pytest -q`
Expected: all passing

- [ ] **Step 6: Commit**

```bash
git add backend/app/services/bank_sync.py backend/tests/test_bank_sync.py
git commit -m "feat: add SimpleFIN bank-sync provider"
```

---

### Task 3: Connections router — link a bank, list connections

**Files:**
- Create: `backend/app/schemas/connection.py`
- Create: `backend/app/routers/connections.py`
- Modify: `backend/app/main.py`
- Modify: `backend/tests/conftest.py`
- Test: `backend/tests/test_connections.py`

**Interfaces:**
- Consumes: `app.crypto.encrypt_token`/`decrypt_token` (Task 1), `app.models.Connection` (Task 1), `app.services.bank_sync.{BankSyncError, BankSyncProvider, ExternalBalance, get_bank_sync_provider}` (Task 2).
- Produces: `POST /connections` (body: `{"setup_token": str}`, response: `{"connection_id": int, "accounts": [{"external_account_id": str, "name": str, "currency": str, "balance": float}]}`). `POST /connections/{id}/link-accounts` (body: a list of `{"external_account_id": str, "name": str, "institution": str, "account_type": str, "country": str}`; creates one `Account` row per entry with `connection_id`/`external_account_id`/`country` set; response: `list[AccountOut]`, reusing the existing schema). `GET /connections` (response: `list[{"id": int, "provider": str, "created_at": datetime, "last_synced_at": datetime | None, "last_sync_error": str | None}]`).

- [ ] **Step 1: Add a `FakeBankSyncProvider` to `backend/tests/conftest.py`**

```python
class FakeBankSyncProvider:
    """A `BankSyncProvider` that returns fixed results or raises
    `BankSyncError`, so tests never hit the real SimpleFIN API."""

    def __init__(self, access_url: str = "https://user:pass@example.com/simplefin",
                 balances: list[ExternalBalance] | None = None,
                 claim_error: str | None = None, fetch_error: str | None = None):
        self.access_url = access_url
        self.balances = balances or []
        self.claim_error = claim_error
        self.fetch_error = fetch_error

    def claim(self, setup_token):
        if self.claim_error:
            raise BankSyncError(self.claim_error, category="auth")
        return self.access_url

    def fetch_balances(self, credential):
        if self.fetch_error:
            raise BankSyncError(self.fetch_error, category="auth")
        return self.balances
```

(Follow `FakeProjectionGenerator`'s exact placement/style.)

- [ ] **Step 2: Write the failing tests**

```python
def test_post_connections_claims_and_lists_discovered_accounts(client_with_overrides):
    # Use a test client fixture overriding get_bank_sync_provider with
    # FakeBankSyncProvider(balances=[ExternalBalance(external_account_id="acc-1", name="Chequing", currency="CAD", balance=500.0, balance_date=date.today())])
    response = client.post("/connections", json={"setup_token": "anything"}, headers=auth_headers)
    assert response.status_code == 201
    body = response.json()
    assert "connection_id" in body
    assert body["accounts"] == [{"external_account_id": "acc-1", "name": "Chequing", "currency": "CAD", "balance": 500.0}]

def test_post_connections_surfaces_claim_failure_as_422_or_502(client_with_overrides_claim_error):
    response = client.post("/connections", json={"setup_token": "anything"}, headers=auth_headers)
    assert response.status_code in (422, 502)  # see Step 3 note on exact status

def test_link_accounts_creates_account_rows_with_connection_fields(...):
    # POST /connections first, then POST /connections/{id}/link-accounts with
    # one selection; assert the created Account has connection_id set,
    # external_account_id == "acc-1", country == the posted value.

def test_get_connections_lists_staleness_fields(...):
    # assert the response includes last_synced_at (null for a brand-new
    # connection) and last_sync_error (null).
```

Write these against the existing test-client/auth fixtures already used elsewhere in this test suite: `tests/test_accounts.py` for the `current_user`/`TestClient` setup pattern, and `tests/test_insights.py` for how a provider dependency is overridden for a test (`app.dependency_overrides[get_bank_sync_provider] = lambda: FakeBankSyncProvider(...)`, restored afterward) — `test_accounts.py` itself has no provider to override, so follow `test_insights.py` specifically for that part.

- [ ] **Step 2b: Run tests to verify they fail**

Run: `cd backend && .venv/bin/pytest tests/test_connections.py -v`
Expected: FAIL — router doesn't exist yet.

- [ ] **Step 3: Implement `backend/app/schemas/connection.py` and `backend/app/routers/connections.py`**

`POST /connections`: call `provider.claim(payload.setup_token)`, encrypt it via `encrypt_token`, create and commit a `Connection(user_id=..., provider="simplefin", access_token_encrypted=...)`, then call `provider.fetch_balances(access_url)` and return the connection id plus the discovered balances (not yet linked to any `Account`). Register a `BankSyncError` exception handler in `app/main.py` (mirroring the existing `fx_rate_unavailable_handler`) mapping `category == "auth"` to 401/422 (pick one, consistent with how `InvalidGoogleToken` maps to 401 elsewhere) and everything else to 503 — exact status codes for each category are your call, but must be consistent and documented in a code comment, since the design doc doesn't pin them.

`POST /connections/{id}/link-accounts`: look up the `Connection` (404 if not the current user's), create one `Account` per selection with `user_id=current_user.id`, `connection_id=connection.id`, `name`/`institution`/`account_type`/`country` from the payload, `external_account_id` from the payload.

`GET /connections`: list the current user's connections.

- [ ] **Step 4: Register the router in `backend/app/main.py`**

`app.include_router(connections.router)`, alongside the existing routers.

- [ ] **Step 5: Run tests to verify they pass**

Run: `cd backend && .venv/bin/pytest tests/test_connections.py -v`
Expected: PASS

- [ ] **Step 6: Run the full backend test suite**

Run: `cd backend && .venv/bin/python -m pytest -q`
Expected: all passing

- [ ] **Step 7: Commit**

```bash
git add backend/app/schemas/connection.py backend/app/routers/connections.py backend/app/main.py backend/tests/conftest.py backend/tests/test_connections.py
git commit -m "feat: add connections router — link a SimpleFIN connection and its accounts"
```

---

### Task 4: Sync execution — shared `sync_connection()` + manual "sync now"

**Files:**
- Create: `backend/app/services/sync_runner.py`
- Modify: `backend/app/routers/connections.py`
- Test: `backend/tests/test_sync_runner.py`

**Interfaces:**
- Consumes: `app.services.bank_sync.{BankSyncProvider, BankSyncError, ExternalBalance}` (Task 2), `app.services.snapshots.create_snapshot` (existing — **reuse this rather than constructing `Snapshot`/`Holding` by hand**: it already locks in `value_usd`/`fx_rate_to_usd` via `fx.convert` exactly the way every manually-uploaded snapshot does, so a synced snapshot and a manual one are built by the same code path), `app.schemas.snapshot.{SnapshotIn, HoldingIn}` (existing), `app.models.{Connection, Account, Snapshot}`.
- Produces: `sync_connection(db: Session, connection: Connection, provider: BankSyncProvider, fx_provider: FXRateProvider) -> None` — the one function both the daily script (Task 5) and `POST /connections/{id}/sync` call. Never raises `BankSyncError` itself — catches it internally and writes `connection.last_sync_error`. Also never lets a single account's `HoldingIn` validation failure (e.g. a currency outside `ALLOWED_HOLDING_CURRENCIES` in `app/schemas/snapshot.py`) abort the rest of the connection's accounts — see the new Review Focus item below.

- [ ] **Step 1: Write the failing tests**

```python
def test_sync_connection_creates_a_snapshot_and_holding_per_linked_account(db_session):
    # Set up: a Connection, an Account with connection_id=connection.id,
    # external_account_id="acc-1", country="Canada". Provider returns one
    # ExternalBalance matching "acc-1". Call sync_connection(...).
    # Assert: one new Snapshot(taken_at=today) exists for the account,
    # with exactly one Holding (asset_class="cash", quantity=None,
    # value==balance, currency==balance.currency, country=="Canada").
    # Assert connection.last_synced_at is set and last_sync_error is None.

def test_sync_connection_skips_an_already_synced_day(db_session):
    # Run sync_connection twice in a row for the same connection/day;
    # assert the account still has exactly one Snapshot dated today
    # (not two).

def test_sync_connection_records_the_error_and_does_not_raise_on_bank_sync_failure(db_session):
    # Provider.fetch_balances raises BankSyncError("token revoked", category="auth").
    # sync_connection(...) must not raise; assert
    # connection.last_sync_error == "token revoked" (or similar) afterward.

def test_sync_connection_ignores_a_balance_with_no_matching_linked_account(db_session):
    # Provider returns a balance for external_account_id "acc-unlinked",
    # which no Account references. Assert no Snapshot/Holding is created
    # and no error is recorded — an unlinked discovered account is not
    # an error.

def test_sync_connection_records_a_per_account_error_for_an_unsupported_currency_and_continues(db_session):
    # Two linked accounts under the same connection. The provider returns
    # a balance in a currency NOT in app.services.fx.SUPPORTED_CURRENCIES
    # (e.g. "GBP") for the first account, and a normal CAD balance for
    # the second. Assert: the second account still gets its Snapshot
    # (one bad currency must not abort the whole connection's sync), and
    # connection.last_sync_error mentions the unsupported currency.
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd backend && .venv/bin/pytest tests/test_sync_runner.py -v`
Expected: FAIL — `app.services.sync_runner` doesn't exist yet.

- [ ] **Step 3: Implement `backend/app/services/sync_runner.py`**

```python
def sync_connection(db, connection, provider, fx_provider):
    try:
        credential = decrypt_token(connection.access_token_encrypted)
        balances = provider.fetch_balances(credential)
    except BankSyncError as exc:
        connection.last_sync_error = str(exc)
        db.commit()
        return

    today = date.today()
    accounts_by_external_id = {
        a.external_account_id: a for a in connection.accounts if a.external_account_id
    }
    errors: list[str] = []
    for balance in balances:
        account = accounts_by_external_id.get(balance.external_account_id)
        if account is None:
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
            snapshot_in = SnapshotIn(taken_at=today, holdings=[
                HoldingIn(
                    label=account.name, asset_class="cash", quantity=None,
                    value=balance.balance, currency=balance.currency,
                    country=account.country or "Unknown",
                )
            ])
            create_snapshot(db, account, snapshot_in, fx_provider)
        except (ValidationError, FXRateUnavailable) as exc:
            errors.append(f"{account.name}: {exc}")

    connection.last_synced_at = datetime.utcnow()
    connection.last_sync_error = "; ".join(errors) if errors else None
    db.commit()
```

`create_snapshot` commits internally per call (see `app/services/snapshots.py`) and raises nothing but what `HoldingIn`'s pydantic validation (`ValidationError`, e.g. an unsupported currency) or `fx.convert` (`FXRateUnavailable`) can raise — both are caught per-account above so one bad account's data never blocks its connection-mates. `SUPPORTED_CURRENCIES` lives in `app/services/fx.py`; `ALLOWED_HOLDING_CURRENCIES` (which also allows `"CRYPTO"`) lives in `app/schemas/snapshot.py` — import whichever this function actually needs to reference, if any (it doesn't need to check currency itself; `HoldingIn`'s own validator already rejects an unsupported one).

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd backend && .venv/bin/pytest tests/test_sync_runner.py -v`
Expected: PASS

- [ ] **Step 5: Add `POST /connections/{id}/sync` to `backend/app/routers/connections.py`**

Look up the connection (404 if not the current user's), call `sync_connection(db, connection, provider, fx_provider)`, return `{"last_synced_at": ..., "last_sync_error": ...}` from the refreshed connection — 200 even if `last_sync_error` is now set (the sync *ran*; whether it succeeded is in the body, not the status code).

- [ ] **Step 6: Run the full backend test suite**

Run: `cd backend && .venv/bin/python -m pytest -q`
Expected: all passing

- [ ] **Step 7: Commit**

```bash
git add backend/app/services/sync_runner.py backend/app/routers/connections.py backend/tests/test_sync_runner.py
git commit -m "feat: add shared sync_connection() and manual sync-now endpoint"
```

---

### Task 5: Daily sync script + crontab documentation

**Files:**
- Create: `backend/app/sync_connections.py`
- Modify: `deploy/DEPLOYMENT.md`
- Test: `backend/tests/test_sync_connections_script.py`

**Interfaces:**
- Consumes: `app.services.sync_runner.sync_connection` (Task 4), `app.services.bank_sync.SimpleFINProvider` (Task 2), `app.services.fx.HttpFXRateProvider` (existing), `app.db.SessionLocal` (existing), `app.models.Connection` (Task 1).

- [ ] **Step 1: Write the failing test**

```python
def test_main_syncs_every_connection_independently(monkeypatch, db_session):
    # Seed two Connections. Monkeypatch sync_connection (imported into
    # app.sync_connections) to record which connections it was called
    # with, raising on the first call. Assert the second connection's
    # call still happened — one failing connection must not abort the run.
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd backend && .venv/bin/pytest tests/test_sync_connections_script.py -v`
Expected: FAIL — script doesn't exist yet.

- [ ] **Step 3: Implement `backend/app/sync_connections.py`**

A `main()` function: open a `SessionLocal()`, an `httpx.Client()` for both the SimpleFIN provider and the FX provider, query all `Connection` rows, call `sync_connection(db, connection, SimpleFINProvider(client), HttpFXRateProvider(client))` for each inside a `try`/`except Exception` that logs and continues (defense in depth — `sync_connection` itself already shouldn't raise, but the script must never let one connection's unexpected bug kill the whole run). Close the session/client in `finally`. Add `if __name__ == "__main__": main()` so it runs via `python -m app.sync_connections`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd backend && .venv/bin/pytest tests/test_sync_connections_script.py -v`
Expected: PASS

- [ ] **Step 5: Document the crontab entry in `deploy/DEPLOYMENT.md`**

Add a new subsection (near the existing backup cron section) showing the crontab line, following `backup-postgres.sh`'s own documented pattern exactly (invoked inside the backend container via `docker compose exec`, e.g. `0 7 * * * cd /opt/personfin && docker compose exec -T backend python -m app.sync_connections >> /var/log/personfin-sync.log 2>&1` — adjust the exact command if the backend container's working directory or entrypoint makes a different invocation more natural; check how an ad-hoc one-off command is already run against this container elsewhere in the docs, if anywhere).

- [ ] **Step 6: Run the full backend test suite**

Run: `cd backend && .venv/bin/python -m pytest -q`
Expected: all passing

- [ ] **Step 7: Commit**

```bash
git add backend/app/sync_connections.py backend/tests/test_sync_connections_script.py deploy/DEPLOYMENT.md
git commit -m "feat: add daily sync_connections script and its crontab documentation"
```

---

### Task 6: "Confirm no change" for stale manual accounts

**Files:**
- Modify: `backend/app/routers/accounts.py`
- Modify: `backend/app/schemas/account.py`
- Test: `backend/tests/test_accounts.py`

**Interfaces:**
- Produces: `POST /accounts/{id}/confirm-current` — 201 with the new `Snapshot`'s date on success, 409 if `account.connection_id is not None` (synced accounts can't be manually confirmed), 409 if the account has no existing snapshot to copy from. `AccountOut` gains `connection_id: int | None` and `country: str | None` (so the frontend can tell a synced account from a manual one without a second request).

- [ ] **Step 1: Write the failing tests**

```python
def test_confirm_current_copies_the_latest_snapshot_forward(...):
    # Account with one Snapshot (not today) containing one Holding.
    # POST /accounts/{id}/confirm-current -> 201.
    # Assert a new Snapshot dated today exists with a Holding matching
    # every field of the original (label, asset_class, quantity, value,
    # currency, country, value_usd, fx_rate_to_usd) except id/snapshot_id.

def test_confirm_current_rejects_a_synced_account(...):
    # Account with connection_id set.
    # POST /accounts/{id}/confirm-current -> 409.

def test_confirm_current_rejects_an_account_with_no_snapshots(...):
    # A freshly created Account, no snapshots at all.
    # POST /accounts/{id}/confirm-current -> 409.

def test_account_out_includes_connection_id_and_country(...):
    # GET /accounts/{id} response includes "connection_id": null and
    # "country": null for a manual account with neither set.
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd backend && .venv/bin/pytest tests/test_accounts.py -v -k confirm_current`
Expected: FAIL — endpoint doesn't exist yet.

- [ ] **Step 3: Add `connection_id`/`country` to `AccountOut` in `backend/app/schemas/account.py`**

- [ ] **Step 4: Implement `POST /accounts/{account_id}/confirm-current` in `backend/app/routers/accounts.py`**

Look up the account via `get_owned_account_or_404`. 409 if `account.connection_id is not None`. Query the latest `Snapshot` by `taken_at` descending; 409 if none exists. Create a new `Snapshot(account_id=account.id, taken_at=date.today())`, copy every `Holding` from the latest snapshot with the same field values (new `snapshot_id`, everything else identical), commit, return 201.

- [ ] **Step 5: Run tests to verify they pass**

Run: `cd backend && .venv/bin/pytest tests/test_accounts.py -v`
Expected: PASS

- [ ] **Step 6: Run the full backend test suite**

Run: `cd backend && .venv/bin/python -m pytest -q`
Expected: all passing

- [ ] **Step 7: Commit**

```bash
git add backend/app/routers/accounts.py backend/app/schemas/account.py backend/tests/test_accounts.py
git commit -m "feat: add confirm-current endpoint for stale manual accounts"
```

---

### Task 7: Frontend — Connection models and API client

**Files:**
- Create: `frontend/lib/models/connection.dart`
- Create: `frontend/lib/api/connections_api.dart`
- Test: `frontend/test/api/connections_api_test.dart`

**Interfaces:**
- Consumes: `ApiClient` (existing, see `lib/api/dashboard_api.dart` for the exact call pattern — base URL, auth header injection, error mapping to `ApiException`).
- Produces: `Connection` (`id`, `provider`, `createdAt`, `lastSyncedAt`, `lastSyncError`), `DiscoveredAccount` (`externalAccountId`, `name`, `currency`, `balance`), `LinkedAccount` (`id`, `name`, `institution`, `accountType`, `createdAt`, `connectionId`, `country` — matches the backend's real `AccountOut`; **not** `dashboard.dart`'s unrelated `AccountSummary`, which has a completely different shape and would both misparse this response and risk an ambiguous-import collision if ever imported alongside it), `ConnectionSyncResult` (`lastSyncedAt`, `lastSyncError` — matches the backend's real `ConnectionSyncOut` response model, not a full `Connection`). `ConnectionsApiBase` abstract class with `Future<({int connectionId, List<DiscoveredAccount> accounts})> createConnection(String setupToken)`, `Future<List<LinkedAccount>> linkAccounts(int connectionId, List<LinkAccountSelection> selections)` (exact `LinkAccountSelection` shape: `externalAccountId`, `name`, `institution`, `accountType`, `country`), `Future<List<Connection>> listConnections()`, `Future<ConnectionSyncResult> syncNow(int connectionId)`. `BackendConnectionsApi implements ConnectionsApiBase` as the real implementation.

> *(Note: this "Produces" line originally named `linkAccounts` as returning `List<AccountSummary>` and `syncNow` as returning `Connection` — a plan bug caught by Task 7's implementer and confirmed during its task review: those types don't match what Tasks 3/4 actually specified the backend returns, and `AccountSummary` collides with an unrelated existing class in `dashboard.dart`. Corrected here to the ratified `LinkedAccount`/`ConnectionSyncResult` types Task 7 actually built.)*

- [ ] **Step 1: Write the failing tests**

Follow the exact pattern in `frontend/test/api/dashboard_api_test.dart` (or the nearest equivalent `*_api_test.dart` file) — construct a `BackendConnectionsApi` with a fake HTTP client/mocked responses, and assert: `createConnection` posts to `/connections` with the setup token and parses the returned `connectionId`/`accounts`; `linkAccounts` posts to `/connections/{id}/link-accounts`; `listConnections` gets `/connections` and parses `lastSyncedAt`/`lastSyncError` as nullable; `syncNow` posts to `/connections/{id}/sync`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd frontend && flutter test test/api/connections_api_test.dart`
Expected: FAIL — files don't exist yet.

- [ ] **Step 3: Implement `frontend/lib/models/connection.dart` and `frontend/lib/api/connections_api.dart`**

Mirror `lib/models/dashboard.dart`'s `fromJson` factory-constructor style and `lib/api/dashboard_api.dart`'s `BackendDashboardApi` structure (base URL + auth header + `ApiException` on non-2xx) exactly.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd frontend && flutter test test/api/connections_api_test.dart`
Expected: PASS

- [ ] **Step 5: Run `flutter analyze`**

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/models/connection.dart frontend/lib/api/connections_api.dart frontend/test/api/connections_api_test.dart
git commit -m "feat: add Connection model and ConnectionsApi client"
```

---

### Task 8: Frontend — Connections screen (connect-a-bank flow)

**Files:**
- Create: `frontend/lib/providers/connections_provider.dart`
- Create: `frontend/lib/screens/connections_screen.dart`
- Modify: `frontend/lib/router.dart`
- Modify: `frontend/lib/screens/dashboard_screen.dart`
- Modify: `frontend/lib/main.dart`
- Modify: `frontend/test/fakes.dart`
- Test: `frontend/test/providers/connections_provider_test.dart`
- Test: `frontend/test/screens/connections_screen_test.dart`

**Interfaces:**
- Consumes: `ConnectionsApiBase` (Task 7).
- Produces: `ConnectionsProvider extends ChangeNotifier` with `load()`, `connections`, a 3-step linking flow's state (`startConnection(setupToken)` → exposes discovered accounts; `confirmLink(selections)` → calls `linkAccounts` then reloads), `syncNow(connectionId)`. `ConnectionsScreen` — a list of connections (provider, `last_synced_at`/`last_sync_error` shown, a "sync now" button per row) plus a "Connect a bank" button opening the setup-token → discovered-accounts → confirm-details flow (exact widget layout left to the builder; a multi-step form or a sequence of dialogs are both reasonable — follow `upload_review_screen.dart`'s general "multi-step confirm before committing" shape if a concrete pattern helps).

- [ ] **Step 1: Add `FakeConnectionsApi`/`GatedConnectionsApi` to `frontend/test/fakes.dart`**

Follow the exact pattern of `FakeDashboardApi`/`GatedDashboardApi` already in this file.

- [ ] **Step 2: Write the failing provider tests**

```dart
test('load() populates connections from the API', () async { ... });
test('startConnection() then confirmLink() calls linkAccounts with the right connectionId', () async { ... });
test('syncNow() reloads the connection with its updated last_synced_at/last_sync_error', () async { ... });
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `cd frontend && flutter test test/providers/connections_provider_test.dart`
Expected: FAIL

- [ ] **Step 4: Implement `ConnectionsProvider`**

- [ ] **Step 5: Run provider tests to verify they pass**

Run: `cd frontend && flutter test test/providers/connections_provider_test.dart`
Expected: PASS

- [ ] **Step 6: Write the failing screen tests**

```dart
testWidgets('shows each connection with its staleness/error', (tester) async { ... });
testWidgets('tapping Connect a bank, entering a setup token, and confirming creates the linked accounts', (tester) async { ... });
testWidgets('tapping sync now calls syncNow and shows the updated status', (tester) async { ... });
```

- [ ] **Step 7: Run screen tests to verify they fail**

Run: `cd frontend && flutter test test/screens/connections_screen_test.dart`
Expected: FAIL — screen doesn't exist yet.

- [ ] **Step 8: Implement `ConnectionsScreen`**

- [ ] **Step 9: Wire up the route in `frontend/lib/router.dart`** (a new top-level `GoRoute` for `/connections`, following the existing `/insights` route's shape) **and add an entry point from `dashboard_screen.dart`** (e.g. a new icon in the `AppBar`'s `actions`, alongside `CurrencySwitcher`/`SignOutButton`).

- [ ] **Step 10: Wire the provider in `frontend/lib/main.dart`** (a new `ChangeNotifierProvider` alongside the existing ones, following the same construction pattern as `DashboardProvider`'s).

- [ ] **Step 11: Run all frontend tests to verify they pass**

Run: `cd frontend && flutter test`
Expected: all passing

- [ ] **Step 12: Run `flutter analyze`**

- [ ] **Step 13: Commit**

```bash
git add frontend/lib/providers/connections_provider.dart frontend/lib/screens/connections_screen.dart frontend/lib/router.dart frontend/lib/screens/dashboard_screen.dart frontend/lib/main.dart frontend/test/fakes.dart frontend/test/providers/connections_provider_test.dart frontend/test/screens/connections_screen_test.dart
git commit -m "feat: add Connections screen and connect-a-bank flow"
```

---

### Task 9: Frontend — relative staleness + "confirm no change"

**Files:**
- Modify: `frontend/lib/models/dashboard.dart`
- Modify: `frontend/lib/widgets/account_breakdown_list.dart`
- Modify: `frontend/lib/api/accounts_api.dart` (or wherever account-level mutations already live — check the existing file for `PATCH`/`DELETE` account calls and add alongside them)
- Modify: `frontend/lib/screens/account_detail_screen.dart`
- Modify: `frontend/test/fakes.dart`
- Test: `frontend/test/widgets/account_breakdown_list_test.dart`
- Test: `frontend/test/screens/account_detail_screen_test.dart`

**Interfaces:**
- Consumes: `AccountOut`'s new `connection_id`/`country` fields (Task 6) — add corresponding fields to the frontend's `AccountSummary`/account-detail model wherever it's parsed from `GET /accounts/{id}` (check whether `AccountSummary` in `lib/models/dashboard.dart` is reused for the detail screen or whether a separate model exists; add `connectionId: int?` there).
- Produces: a `confirmNoChange(int accountId)` method on whichever accounts API class already has `updateAccount`/`deleteAccount`.

- [ ] **Step 1: Write the failing test for relative staleness formatting**

```dart
test('formats "today", "N days ago", and null as expected', () {
  // Whatever helper function/widget text this task introduces —
  // e.g. a `relativeStaleness(DateTime? asOf, DateTime now)` pure
  // function in a new small file, easiest to unit test directly rather
  // than only through the widget tree.
  expect(relativeStaleness(DateTime(2026, 11, 29), DateTime(2026, 11, 29)), 'today');
  expect(relativeStaleness(DateTime(2026, 11, 20), DateTime(2026, 11, 29)), '9 days ago');
  expect(relativeStaleness(null, DateTime(2026, 11, 29)), 'no data yet');
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd frontend && flutter test test/widgets/account_breakdown_list_test.dart`
Expected: FAIL

- [ ] **Step 3: Implement the relative-staleness helper and use it in `account_breakdown_list.dart`**

Replace the existing `'updated ${dateFormat.format(account.asOf!)}'`/`'no data yet'` text with calls to the new helper, so both manual and synced accounts render the same way (no code change needed for synced accounts specifically — they already populate `asOf` the same way manual accounts do, via their own `Snapshot`).

- [ ] **Step 4: Run test to verify it passes**

Run: `cd frontend && flutter test test/widgets/account_breakdown_list_test.dart`
Expected: PASS

- [ ] **Step 5: Write the failing test for the "confirm no change" button**

```dart
testWidgets('a stale manual account shows a Confirm no change button; a synced account does not',
    (tester) async { ... });
testWidgets('tapping Confirm no change calls the API and reloads', (tester) async { ... });
```

- [ ] **Step 6: Run test to verify it fails**

Run: `cd frontend && flutter test test/screens/account_detail_screen_test.dart`
Expected: FAIL

- [ ] **Step 7: Implement the button in `account_detail_screen.dart`**

Show it only when `account.connectionId == null`; on tap, call the new `confirmNoChange(accountId)` API method and refresh the screen's data.

- [ ] **Step 8: Run all frontend tests to verify they pass**

Run: `cd frontend && flutter test`
Expected: all passing

- [ ] **Step 9: Run `flutter analyze`**

- [ ] **Step 10: Commit**

```bash
git add frontend/lib/models/dashboard.dart frontend/lib/widgets/account_breakdown_list.dart frontend/lib/api/accounts_api.dart frontend/lib/screens/account_detail_screen.dart frontend/test/fakes.dart frontend/test/widgets/account_breakdown_list_test.dart frontend/test/screens/account_detail_screen_test.dart
git commit -m "feat: show relative staleness and add confirm-no-change for manual accounts"
```
