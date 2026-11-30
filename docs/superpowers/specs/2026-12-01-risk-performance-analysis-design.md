# Risk & Performance Analysis (Phase 2) — Design

## Intent

Phase 2 of PersonFin's push toward a fuller platform (aggregate → analyze
→ carry out plans). Phase 1 (aggregation) shipped. This phase answers two
questions the user actually asked for, in their own words: "how has my
allocation drifted" and "what's driving net worth up or down" — both
answerable from data PersonFin already has (snapshots/holdings), no
transaction ledger required.

A real constraint shaped this scope: PersonFin has no transaction-level
data (deposits, withdrawals, buys, sells) — only periodic snapshots of
total holdings. That rules out true investment-return metrics (money-
weighted return, IRR, benchmark comparison) as a first version — those
need cash-flow data to separate "the market moved" from "you added/
withdrew money," and building that ledger is its own project, not this
one. This phase is scoped to what snapshot data can answer honestly.

## Goals

- **Allocation drift over time**: a chart showing how each asset class's
  share of net worth has moved, against its (current) target — not just
  today's drift, which Insights already shows.
- **Net worth change attribution**: for a selected period, how much each
  asset class / account / currency contributed to the net worth change —
  "equity added +$2,000, bonds -$300" — something no existing screen
  shows (the dashboard shows the *level* over time, not what moved it).
- **Concentration/currency risk flags**: simple, explainable warnings —
  is too much net worth in one holding, or one currency.
- A new "Analysis" screen holding all three, reachable from the same kind
  of nav entry point Connections got in Phase 1.

## Non-goals

- Money-weighted/time-weighted return, IRR, or any "performance" metric
  that requires knowing when money was added or withdrawn. Needs a
  transaction ledger — a real prerequisite project, not in scope here.
- Benchmark comparison (vs. a market index) — needs the same transaction
  data to compute a comparable return, plus a market-data feed. Deferred.
- Volatility/drawdown time-series statistics — would need either a real
  return series (blocked on the same transaction-data gap) or would be
  too noisy computed from sparse, irregular manual-upload snapshots.
- Splitting a value change into "market moved" vs. "currency moved" per
  holding. Floated as a possibility, walked back: holdings have no
  identity across snapshots (each snapshot creates fresh rows), so
  matching "this specific position" between two dates is heuristic, and
  a confidently-wrong split is worse than not having one. Net worth
  change is reported in display-currency terms, same as net worth itself
  already is — it already reflects FX movement, just not broken out.
- Custom date-range picker for the attribution period — fixed presets
  only (see Decided design).

## Anti-goals

- A risk flag or attribution number that's wrong because it silently
  treats a missing/gap snapshot as zero when the account simply hadn't
  reported yet vs. genuinely going to zero — must distinguish "no data
  before this date" from "value really was zero."
- Attribution across a period where an account's `connection_id` changed
  (re-pointed via Phase 1's relink fix) must not double-count or drop
  that account's contribution — it's still one account throughout.

## Constraints

- No new database tables or migrations — every number here is computable
  from existing `Account`/`Snapshot`/`Holding` data.
- Reuse `app/services/dashboard.py`'s existing `_build_grouped_trend_usd`
  helper for both new endpoints rather than re-deriving the same
  carry-forward-per-date logic a second time.
- Follow the existing grouping vocabulary exactly: `none`/`account`/
  `asset_class`/`currency`, matching `/dashboard/trend`'s own `group_by`
  values.
- `flutter analyze`/backend test suite stay green throughout.

## Approaches

Already resolved in conversation: a dedicated new "Analysis" screen
(not bolted onto Dashboard/Insights, not LLM-narration-only) — see the
three approaches laid out and the user's pick in-session.

## Decided design

**1. Allocation drift over time — no new backend endpoint.** The
frontend already fetches `GET /dashboard/trend?group_by=asset_class`
(absolute USD-equivalent value per asset class per date) and
`GET /dashboard/trend?group_by=none` (Total per date) for the existing
dashboard chart, and `GET /targets` for each asset class's current
target percentage. For each date in the asset-class series, allocation
% = that asset class's value at that date ÷ the Total series' value at
the same date (dates align, since both come from the same underlying
snapshot sweep). Render as a line per asset class (reusing
`GroupedTrendChart`'s existing color/legend conventions) with each
asset class's *current* target drawn as a flat reference line — matching
how drift is already framed today (current target, not a historical
one; targets aren't versioned).

**2. Net worth change attribution — one new endpoint.**
`GET /dashboard/attribution?group_by={none|account|asset_class|currency}&start_date=YYYY-MM-DD&end_date=YYYY-MM-DD`
in `app/routers/dashboard.py`, backed by a new
`build_attribution(db, user_id, display_currency, group_by, start_date,
end_date, fx_provider)` in `app/services/dashboard.py`. Implementation:
call the existing `_build_grouped_trend_usd(accounts, group_by)`, take
the breakdown dict from the last entry with `taken_at <= start_date`
(or `{}` if none exists — nothing had reported yet, distinct from "was
zero") and the last entry with `taken_at <= end_date`, then for the
union of both breakdowns' keys compute `change = end.get(key, 0) -
start.get(key, 0)`, converting to `display_currency` the same way
`build_dashboard` does. Response: a list of `{key, start_value,
end_value, change}`, sorted by `change` descending (biggest positive
contributor first). Frontend: a bar/waterfall-style list on the new
screen, with a period selector — fixed presets **1M, 3M, YTD, All**
(computing `start_date` from `today`/`Jan 1`/the account's earliest
snapshot respectively), matching the existing projection screen's
horizon-switcher pattern for UI consistency.

**3. Concentration/currency risk flags — one new endpoint.**
`GET /dashboard/risk` returns, in `display_currency`:
`by_currency: dict[str, float]` (each currency's current total, computed
the same way `build_dashboard`'s `by_asset_class`/`by_country` already
are — one more breakdown of each account's *latest* snapshot, not a
new concept) and `largest_holding: {label, asset_class, value,
pct_of_net_worth}` (the single biggest holding across every account's
latest snapshot, as a fraction of net worth). The frontend applies
simple, stated thresholds to decide what's flagged — **a single holding
over 20% of net worth**, **a single currency over 70% of net worth** —
and renders only the flags that actually trip, with the real numbers
next to each. These thresholds are my call, easy to tune later; they're
not stored or configurable in this version.

## What's left to the builder

- Exact Analysis screen layout and where its nav entry point lives
  (bottom nav vs. an icon, matching whichever reads cleaner next to
  Connections' existing entry point).
- Exact color/legend treatment for the allocation-drift-over-time chart
  (reuse `GroupedTrendChart`'s conventions, adapt as needed for a
  percentage y-axis plus flat target lines, which that widget doesn't
  currently draw).
- Exact wording/iconography for risk flags.
- Whether `GET /dashboard/attribution`'s "no prior data" case (empty
  start breakdown) should render as "N/A" or "+$X (new this period)"
  in the UI — a presentation choice, not a data question.
