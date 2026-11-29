# Account Aggregation (Phase 1) — Design

## Intent

PersonFin currently has one way to get data in: screenshot or PDF statement
upload, extracted by an LLM vision pipeline. That's manual and only as
fresh as the last upload. This is Phase 1 of a three-phase push toward a
fuller personal-finance platform (aggregate → analyze risk/performance →
carry out plans); this phase is aggregation only.

The real accounts in play span institutions with very different
sync-provider support: Canadian banks/brokers (TD, RBC, Tangerine,
Wealthsimple), a Singapore bank (DBS), and a Futu-family brokerage (Futu
HK, moomoo Canada/SG — same underlying platform). No single provider
covers all of these, and some may never be syncable at all. The design
has to treat "this account can't be synced" as a normal, permanent state
for many accounts, not an edge case.

## Goals

- A per-account choice of how it's kept current: synced automatically via
  a connected provider, or manual (today's screenshot/PDF flow, unchanged).
- One real provider wired up end-to-end — SimpleFIN, covering the
  Canadian bank side (RBC, Tangerine, Wealthsimple confirmed supported by
  third-party reports; TD unconfirmed) — proving the architecture with
  real data, not a mock.
- Daily automatic sync per connected account, plus a manual "sync now"
  button for the impatient.
- Accounts with no provider coverage (DBS, Futu HK, moomoo, and anything
  SimpleFIN doesn't reach) stay exactly as they work today: manual
  upload, no second-class treatment in the UI.
- One uniform staleness indicator across every account, manual or synced
  — "N days since last update," not just the current absolute date. For
  a stale manual account, two explicit ways to refresh it: confirm
  nothing has changed (no new upload needed), or go through the existing
  upload flow because something actually did change.

## Non-goals (this phase)

- Itemized holdings from synced accounts. SimpleFIN's base protocol only
  guarantees a cash balance; holdings (shares, cost basis) are an
  optional extension many institutions don't implement, and brokerage
  accounts aren't always exposed at all. Rather than build around an
  unverified capability, synced accounts get **balance-only** snapshots
  in this phase — the same shape the account would have if someone
  manually typed in just a total. If a given institution happens to also
  return real holdings, that's unused upside, not something the design
  depends on.
- DBS (Finverse), Futu/moomoo (Futu's own OpenAPI) — real, named options
  for later phases, not this one.
- Multi-user support, transaction-level ingestion (needed later for
  accurate performance analysis, out of scope for aggregation itself).

## Anti-goals

- A connected account silently going stale with no visible indicator
  (e.g. a provider token expiring) — the user must be able to tell a
  synced account hasn't actually synced recently.
- Treating "no provider covers this account" as a failure state in the
  UI. It's the expected, permanent condition for most of this user's
  actual accounts, not a problem to work around.
- Storing a bank-linking access token in plaintext. It's a live
  credential with read access to someone's real bank account — cost of
  getting this wrong is a real compromise, not an inconvenience.

## Constraints

- No new in-process scheduler dependency. The project's own established
  pattern for "something runs daily" is a VPS crontab entry invoking a
  script (`deploy/backup-postgres.sh`), not an in-process library —
  follow that, not APScheduler or similar.
- Follow the existing service pattern exactly (seen in
  `services/insights.py`, `services/projections.py`): one exception type
  per service, a `Protocol` interface, a real implementation, a FastAPI
  dependency wiring it up.
- The SimpleFIN access token must be encrypted at rest in the database
  (new `cryptography` dependency, Fernet, a new `ENCRYPTION_KEY`
  setting) — it's a new class of secret (per-connection, dynamic),
  unlike the static app-level secrets already in `.env`.
- `flutter analyze`/backend test suite stay green throughout; this phase
  adds a migration (new tables/columns), so an Alembic migration is part
  of the work, not optional.

## Approaches

Already resolved in conversation: build the generic mixed-sync
architecture first (a per-account "how is this kept current" concept, a
provider-agnostic connection model), and prove it with exactly one real
provider rather than wiring up all three identified providers (SimpleFIN,
Finverse, Futu OpenAPI) at once. SimpleFIN is that first provider — it's
the cheapest, simplest (read-only, user links accounts through SimpleFIN's
own hosted page, PersonFin never sees raw bank credentials), and covers
the largest share of this user's actual accounts (the Canadian side).

A technical spike to verify SimpleFIN's real holdings support per
institution was offered and declined — see Non-goals above for how that
shaped the balance-only scope decision instead.

## Decided design

**Data model** (new Alembic migration):

- New `connections` table: `id`, `user_id` (FK), `provider` (string,
  e.g. `"simplefin"`), `access_token_encrypted` (text, Fernet-encrypted),
  `created_at`, `last_synced_at` (nullable datetime), `last_sync_error`
  (nullable text — surfaces the anti-goal's "don't silently go stale"
  requirement directly in the UI).
- `accounts` table gains two nullable columns: `connection_id` (FK to
  `connections`, null for manual accounts — unchanged default), and
  `external_account_id` (the provider's own id for that account, used to
  match each day's sync response back to the right PersonFin `Account`).
  `country` (nullable string) — captured once when the user links the
  account (see below), used as every synced snapshot's holding country
  since SimpleFIN doesn't report it per-account.
- No change to `Snapshot`/`Holding` shape — a synced day produces exactly
  one `Snapshot` with exactly one `Holding` (asset_class `"cash"`,
  quantity null, value = the reported balance, currency as reported,
  country from the `Account.country` set at link time), i.e. the same
  shapes a manual single-line upload already produces today.

**Linking flow** (new, additive — doesn't touch the existing
upload/review flow):

1. User starts "Connect a bank," enters their SimpleFIN Bridge setup
   token (obtained from SimpleFIN's own site, outside PersonFin).
2. Backend exchanges it for an access token (SimpleFIN's own protocol
   step), encrypts and stores it as a new `Connection`.
3. Backend calls the provider's account list, frontend shows the
   institution/account names returned; user picks which ones to import
   and, per one picked, confirms a display name and country (the one
   piece of context SimpleFIN doesn't provide).
4. Confirming creates an `Account` row per selection, `connection_id` and
   `external_account_id` set, `country` set from the form.

**Sync job** (new): a standalone script (`python -m app.sync_connections`
or similar — exact entrypoint left to the builder), invoked by a new VPS
crontab line, same pattern as `backup-postgres.sh`. For every
`Connection`: decrypt the token, call the provider, and for each
`external_account_id` that matches a linked `Account`, create today's
`Snapshot`+`Holding` (skip if a snapshot for today already exists, so a
manual "sync now" re-run and the daily cron don't double up). On any
failure per connection, record `last_sync_error` and move on to the next
connection — one broken connection must never block the others.

**Manual "sync now"**: a new authenticated endpoint
(`POST /connections/{id}/sync`) that runs the same per-connection logic
inline and returns success/failure directly, for the dashboard's "sync
now" button.

**Staleness, uniformly:** every account's staleness is "days since its
latest snapshot's `taken_at`" — the same computation for manual and
synced accounts, since both already have a latest `Snapshot`. This
replaces the dashboard's current absolute-date display ("updated Nov 14,
2026") with a relative one ("14 days ago" / "today"); no new backend
field needed, since `AccountSummary.as_of` already carries exactly the
date this is computed from. A synced account naturally stays near-zero
days stale as long as its connection is healthy; a manual account grows
stale until the user acts on it one of two ways:

- **"Confirm no change"** (new, manual accounts only): a new endpoint
  (`POST /accounts/{id}/confirm-current}`, exact path left to the
  builder) that creates a new `Snapshot` dated today, copying every
  `Holding` from the account's current latest snapshot verbatim —
  including `value_usd`/`fx_rate_to_usd`, which are already "locked at
  creation time" by convention (see `Holding`'s own docstring), so
  copying the old conversion forward is consistent with how every other
  snapshot already behaves, not a new kind of approximation. This is the
  cheap path: "I checked, nothing changed," no upload needed, resets the
  staleness clock to zero.
- **Re-upload** (existing, unchanged): the current screenshot/PDF flow,
  for when something actually did change. Only this path is available
  for a stale *synced* account whose connection has failed — "confirm no
  change" doesn't make sense there, since the whole point of a
  connection is that PersonFin itself should know, not the user.

**Provider abstraction**: a `BankSyncProvider` Protocol (one method,
shape like `fetch_balances(access_token: str) -> list[ExternalBalance]`,
exact signature left to the builder) in a new `services/bank_sync.py`,
mirroring `services/insights.py`'s shape — one exception type
(`BankSyncFailed`, with a `category` field per the existing convention)
covering every failure mode (expired token, network failure, provider
outage), a real `SimpleFINProvider` implementation, and a
`get_bank_sync_provider()` FastAPI dependency. There's no "unconfigured"
fallback variant this time (unlike the OpenAI-backed generators) — a
connection either exists with a real token or doesn't; there's no global
"is this feature configured" toggle to fall back from.

**Frontend**: a new "Connections" section (exact screen/placement left to
the builder) listing connections with their `last_synced_at`/
`last_sync_error`, a "Connect a bank" entry flow (steps 1–3 above), and
a "sync now" affordance per connection. Existing manual-upload accounts
are entirely unaffected — no visual distinction needed on the dashboard
itself between a synced and manual account beyond what the Connections
section already shows.

## What's left to the builder

- Exact SimpleFIN API client shape (the setup-token exchange, the
  `GET /accounts` call, response parsing) — read SimpleFIN's own protocol
  docs (simplefin.org/protocol.html) directly rather than relying on this
  doc's secondhand research.
- Exact sync-script entrypoint and crontab line wording (follow
  `backup-postgres.sh`'s own conventions in `deploy/`).
- Exact Connections screen layout and the "connect a bank" form's fields/
  validation.
- Whether `ENCRYPTION_KEY` rotation is needed now or deferred (lean
  deferred — single-key encryption is enough for a first version; note it
  as a known limitation rather than building key rotation nobody asked
  for).
