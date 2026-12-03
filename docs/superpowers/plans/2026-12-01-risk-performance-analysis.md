# Risk & Performance Analysis Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a new "Analysis" screen showing allocation drift over time, a net-worth change attribution breakdown, and concentration/currency risk flags — all computed from existing snapshot data, no new database tables.

**Architecture:** Two small new backend endpoints (`GET /dashboard/attribution`, `GET /dashboard/risk`) reuse the existing `_build_grouped_trend_usd` helper and `build_dashboard`'s own aggregation loop rather than introducing new computation patterns. The allocation-drift chart needs no backend change at all — it's pure frontend math over two already-existing endpoints (`/dashboard/trend` and `/targets`). A new `AnalysisProvider` and `AnalysisScreen` (a third bottom-nav tab, alongside Dashboard and Insights) assemble all three sections.

**Tech Stack:** FastAPI, SQLAlchemy (read-only, no migration), Flutter/Provider, `fl_chart` (existing dependency only).

**Spec:** `docs/superpowers/specs/2026-12-01-risk-performance-analysis-design.md`

## Global Constraints

- No new database tables or migrations — every number is computed from existing `Account`/`Snapshot`/`Holding` data.
- Both new endpoints reuse `_build_grouped_trend_usd` (attribution) or `build_dashboard`'s own per-account latest-snapshot loop (risk) rather than re-deriving the same aggregation logic a second time.
- Grouping vocabulary matches `/dashboard/trend`'s existing `group_by` values exactly: `none`/`account`/`asset_class`/`currency`.
- Risk thresholds: a single holding over **20%** of net worth, a single currency over **70%** of net worth — these are frontend display thresholds, not stored or configurable.
- `flutter analyze`/backend test suite stay green throughout.
- Analysis gets its own bottom-nav tab (third, alongside Dashboard/Insights) in `HomeShell`, nested in the existing `ShellRoute` — not a top-level icon-triggered route like Connections, since it's a primary recurring-use screen, not a setup screen.

## Review Focus

- An account with no snapshot yet as of the attribution period's start date must contribute `start_value: 0` (not an error, not silently dropped) and the frontend must label that key as new-this-period rather than implying it dropped from somewhere (Tasks 1, 6).
- An asset class/account/currency present in an earlier snapshot but absent from every later one (a user's latest upload simply doesn't have it anymore) must show `end_value: 0` and a negative `change`, not be silently omitted from the attribution list (Task 1).
- A user with net worth of exactly 0 (no holdings anywhere) must not crash `GET /dashboard/risk` with a division error — `largest_holding` must be `null`, not a 500 (Task 2).
- `group_by=none` on the attribution endpoint must return exactly one item keyed `"Total"`, matching the existing convention `_snapshot_breakdown_usd` already uses for that grouping (Task 1).
- An account whose `connection_id` changed between the period's start and end (re-pointed via Phase 1's relink fix, not a new `Account` row) must still have both its snapshots counted as one account's contribution, never double-counted or dropped — attribution groups by the account/holding fields already on `Snapshot`/`Holding`, never by `connection_id` (Task 1).

---

### Task 1: Backend — attribution endpoint

**Files:**
- Modify: `backend/app/schemas/dashboard.py`
- Modify: `backend/app/services/dashboard.py`
- Modify: `backend/app/routers/dashboard.py`
- Test: `backend/tests/test_dashboard.py`

**Interfaces:**
- Consumes: `_build_grouped_trend_usd` (existing, in the same file), `Account`/`Snapshot` models.
- Produces: `AttributionItem(BaseModel)` (`key: str`, `start_value: float`, `end_value: float`, `change: float`), `AttributionOut(BaseModel)` (`items: list[AttributionItem]`), `build_attribution(db: Session, user_id: int, display_currency: str, group_by: str, start_date: date, end_date: date, fx_provider: FXRateProvider) -> AttributionOut`, route `GET /dashboard/attribution`.

- [ ] **Step 1: Write the failing tests**

```python
def test_attribution_diffs_two_dates_by_group(db_session, fx_provider):
    # Account A: asset_class "equity", value_usd 1000 on 2026-01-01,
    # value_usd 1500 on 2026-02-01 (same account, two snapshots).
    # Account B: asset_class "bond", value_usd 500 on 2026-01-15 only
    # (no snapshot before 2026-02-01's start boundary — contributes 0 at start).
    result = build_attribution(
        db_session, user.id, "USD", "asset_class",
        date(2026, 1, 1), date(2026, 2, 1), fx_provider,
    )
    items = {item.key: item for item in result.items}
    assert items["equity"].start_value == 1000
    assert items["equity"].end_value == 1500
    assert items["equity"].change == 500
    assert items["bond"].start_value == 0
    assert items["bond"].end_value == 500
    assert items["bond"].change == 500

def test_attribution_shows_negative_change_for_a_key_that_disappears(db_session, fx_provider):
    # Account A has an asset_class "crypto" holding on 2026-01-01 only;
    # its 2026-02-01 snapshot has no crypto holding at all.
    result = build_attribution(
        db_session, user.id, "USD", "asset_class",
        date(2026, 1, 1), date(2026, 2, 1), fx_provider,
    )
    crypto = next(i for i in result.items if i.key == "crypto")
    assert crypto.start_value == 1000
    assert crypto.end_value == 0
    assert crypto.change == -1000

def test_attribution_group_by_none_returns_one_total_item(db_session, fx_provider):
    result = build_attribution(
        db_session, user.id, "USD", "none",
        date(2026, 1, 1), date(2026, 2, 1), fx_provider,
    )
    assert [item.key for item in result.items] == ["Total"]

def test_attribution_start_date_before_any_data_treats_start_as_empty(db_session, fx_provider):
    # Only one snapshot exists, dated 2026-02-01.
    result = build_attribution(
        db_session, user.id, "USD", "asset_class",
        date(2000, 1, 1), date(2026, 2, 1), fx_provider,
    )
    # Every key's start_value is 0 — nothing existed before the first snapshot.
    assert all(item.start_value == 0 for item in result.items)

def test_attribution_is_unaffected_by_a_relink_between_the_two_dates(db_session, fx_provider):
    # Account A: a "equity" snapshot on 2026-01-01 with connection_id=None,
    # then re-pointed to a Connection (same Account row, connection_id set)
    # before its 2026-02-01 snapshot is recorded. Attribution groups by
    # asset_class/holding fields only, never by connection_id.
    result = build_attribution(
        db_session, user.id, "USD", "asset_class",
        date(2026, 1, 1), date(2026, 2, 1), fx_provider,
    )
    equity = next(i for i in result.items if i.key == "equity")
    assert equity.start_value == 1000
    assert equity.end_value == 1500
    assert equity.change == 500
```

Add a router-level test in the same style as the existing `/dashboard/trend` tests: `GET /dashboard/attribution` with `start_date > end_date` returns 422; an unsupported `group_by` or `currency` returns 422 (same validation `/dashboard/trend` already has).

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd backend && .venv/bin/pytest tests/test_dashboard.py -v -k attribution`
Expected: FAIL — `build_attribution` doesn't exist yet.

- [ ] **Step 3: Add the schemas to `backend/app/schemas/dashboard.py`**

```python
class AttributionItem(BaseModel):
    key: str
    start_value: float
    end_value: float
    change: float

class AttributionOut(BaseModel):
    items: list[AttributionItem]
```

- [ ] **Step 4: Implement `build_attribution` in `backend/app/services/dashboard.py`**

```python
def build_attribution(
    db: Session,
    user_id: int,
    display_currency: str,
    group_by: str,
    start_date: Date,
    end_date: Date,
    fx_provider: FXRateProvider,
) -> AttributionOut:
    accounts = (
        db.query(Account)
        .options(joinedload(Account.snapshots).joinedload(Snapshot.holdings))
        .filter(Account.user_id == user_id)
        .all()
    )
    usd_to_display = fx.convert(1.0, USD, display_currency, fx_provider)

    def breakdown_as_of(trend, as_of: Date) -> dict[str, float]:
        latest = {}
        for taken_at, groups in trend:
            if taken_at <= as_of:
                latest = groups
        return latest

    trend = _build_grouped_trend_usd(accounts, group_by)
    start_breakdown = breakdown_as_of(trend, start_date)
    end_breakdown = breakdown_as_of(trend, end_date)

    keys = set(start_breakdown) | set(end_breakdown)
    items = [
        AttributionItem(
            key=key,
            start_value=start_breakdown.get(key, 0.0) * usd_to_display,
            end_value=end_breakdown.get(key, 0.0) * usd_to_display,
            change=(end_breakdown.get(key, 0.0) - start_breakdown.get(key, 0.0)) * usd_to_display,
        )
        for key in keys
    ]
    items.sort(key=lambda item: item.change, reverse=True)
    return AttributionOut(items=items)
```

This is a complete reference implementation — the exact aggregation shape is pinned by `_build_grouped_trend_usd`'s existing contract (a sorted list of `(date, {key: usd_value})` tuples), so there is no algorithmic choice left open.

- [ ] **Step 5: Add the route to `backend/app/routers/dashboard.py`**

```python
@router.get("/attribution", response_model=AttributionOut)
def get_dashboard_attribution(
    currency: str = Query(...),
    group_by: str = Query(...),
    start_date: Date = Query(...),
    end_date: Date = Query(...),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    fx_provider: fx.FXRateProvider = Depends(fx.get_fx_provider),
) -> AttributionOut:
```

Validate `currency`/`group_by` exactly like `get_dashboard_trend` already does; additionally return 422 (detail: `"start_date must be on or before end_date"`) when `start_date > end_date`.

- [ ] **Step 6: Run tests to verify they pass**

Run: `cd backend && .venv/bin/pytest tests/test_dashboard.py -v -k attribution`
Expected: PASS

- [ ] **Step 7: Run the full backend test suite**

Run: `cd backend && .venv/bin/python -m pytest -q`
Expected: all passing

- [ ] **Step 8: Commit**

```bash
git add backend/app/schemas/dashboard.py backend/app/services/dashboard.py backend/app/routers/dashboard.py backend/tests/test_dashboard.py
git commit -m "feat: add net-worth change attribution endpoint"
```

---

### Task 2: Backend — risk endpoint

**Files:**
- Modify: `backend/app/schemas/dashboard.py`
- Modify: `backend/app/services/dashboard.py`
- Modify: `backend/app/routers/dashboard.py`
- Test: `backend/tests/test_dashboard.py`

**Interfaces:**
- Consumes: `_latest_snapshot`, `_snapshot_total_usd` (existing, same file).
- Produces: `LargestHolding(BaseModel)` (`label: str`, `asset_class: str`, `value: float`, `pct_of_net_worth: float`), `RiskOut(BaseModel)` (`by_currency: dict[str, float]`, `largest_holding: LargestHolding | None`), `build_risk(db: Session, user_id: int, display_currency: str, fx_provider: FXRateProvider) -> RiskOut`, route `GET /dashboard/risk`.

- [ ] **Step 1: Write the failing tests**

```python
def test_risk_reports_by_currency_and_largest_holding(db_session, fx_provider):
    # Account A latest snapshot: a CAD 2000 "equity" holding (label "Big ETF")
    # and a USD 500 "cash" holding. Net worth = 2000 + 500 (both already
    # USD-equivalent via value_usd in the fixture).
    result = build_risk(db_session, user.id, "USD", fx_provider)
    assert result.by_currency == {"CAD": 2000.0, "USD": 500.0}
    assert result.largest_holding.label == "Big ETF"
    assert result.largest_holding.asset_class == "equity"
    assert result.largest_holding.pct_of_net_worth == pytest.approx(80.0)

def test_risk_with_zero_net_worth_has_no_largest_holding(db_session, fx_provider):
    # User has accounts but every account has either no snapshot or a
    # snapshot with no holdings.
    result = build_risk(db_session, user.id, "USD", fx_provider)
    assert result.by_currency == {}
    assert result.largest_holding is None
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd backend && .venv/bin/pytest tests/test_dashboard.py -v -k risk`
Expected: FAIL — `build_risk` doesn't exist yet.

- [ ] **Step 3: Add the schemas to `backend/app/schemas/dashboard.py`**

```python
class LargestHolding(BaseModel):
    label: str
    asset_class: str
    value: float
    pct_of_net_worth: float

class RiskOut(BaseModel):
    by_currency: dict[str, float]
    largest_holding: LargestHolding | None
```

- [ ] **Step 4: Implement `build_risk` in `backend/app/services/dashboard.py`**

```python
def build_risk(
    db: Session,
    user_id: int,
    display_currency: str,
    fx_provider: FXRateProvider,
) -> RiskOut:
    accounts = (
        db.query(Account)
        .options(joinedload(Account.snapshots).joinedload(Snapshot.holdings))
        .filter(Account.user_id == user_id)
        .all()
    )
    usd_to_display = fx.convert(1.0, USD, display_currency, fx_provider)

    net_worth_usd = 0.0
    by_currency_usd: dict[str, float] = defaultdict(float)
    largest: tuple[str, str, float] | None = None  # (label, asset_class, value_usd)

    for account in accounts:
        latest = _latest_snapshot(account)
        if latest is None:
            continue
        net_worth_usd += _snapshot_total_usd(latest)
        for holding in latest.holdings:
            by_currency_usd[holding.currency] += holding.value_usd
            if largest is None or holding.value_usd > largest[2]:
                largest = (holding.label, holding.asset_class, holding.value_usd)

    largest_holding = None
    if largest is not None and net_worth_usd > 0:
        label, asset_class, value_usd = largest
        largest_holding = LargestHolding(
            label=label,
            asset_class=asset_class,
            value=value_usd * usd_to_display,
            pct_of_net_worth=value_usd / net_worth_usd * 100,
        )

    return RiskOut(
        by_currency={c: v * usd_to_display for c, v in by_currency_usd.items()},
        largest_holding=largest_holding,
    )
```

- [ ] **Step 5: Add the route to `backend/app/routers/dashboard.py`**

```python
@router.get("/risk", response_model=RiskOut)
def get_dashboard_risk(
    currency: str = Query(...),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    fx_provider: fx.FXRateProvider = Depends(fx.get_fx_provider),
) -> RiskOut:
```

Validate `currency` exactly like `get_dashboard` already does.

- [ ] **Step 6: Run tests to verify they pass**

Run: `cd backend && .venv/bin/pytest tests/test_dashboard.py -v -k risk`
Expected: PASS

- [ ] **Step 7: Run the full backend test suite**

Run: `cd backend && .venv/bin/python -m pytest -q`
Expected: all passing

- [ ] **Step 8: Commit**

```bash
git add backend/app/schemas/dashboard.py backend/app/services/dashboard.py backend/app/routers/dashboard.py backend/tests/test_dashboard.py
git commit -m "feat: add concentration/currency risk endpoint"
```

---

### Task 3: Frontend — attribution/risk models and API client

**Files:**
- Modify: `frontend/lib/models/dashboard.dart`
- Modify: `frontend/lib/api/dashboard_api.dart`
- Test: `frontend/test/api/dashboard_api_test.dart`

**Interfaces:**
- Consumes: `ApiClient` (existing).
- Produces: `AttributionItem` (`key`, `startValue`, `endValue`, `change`), `LargestHolding` (`label`, `assetClass`, `value`, `pctOfNetWorth`), `RiskSummary` (`byCurrency: Map<String, double>`, `largestHolding: LargestHolding?`). `DashboardApiBase` gains `Future<List<AttributionItem>> getAttribution(String currency, String groupBy, DateTime startDate, DateTime endDate)` and `Future<RiskSummary> getRisk(String currency)`.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('getAttribution sends the date range as YYYY-MM-DD and parses items', (tester) async {
  // Mirror the existing getTrend test's mocked-response pattern.
  // Assert the request query params: currency, group_by, start_date
  // ("2026-01-01"), end_date ("2026-02-01"). Assert the parsed
  // AttributionItem list matches a fixed JSON response.
});

test('getRisk parses by_currency and a nullable largest_holding', () async {
  // One response with largest_holding present, one with it null —
  // assert RiskSummary.largestHolding is null in the second case.
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd frontend && flutter test test/api/dashboard_api_test.dart`
Expected: FAIL — the new methods don't exist yet.

- [ ] **Step 3: Implement the models and API methods**

Add `AttributionItem`/`LargestHolding`/`RiskSummary` to `frontend/lib/models/dashboard.dart`, mirroring the existing `fromJson` factory style (`snake_case` JSON keys → `camelCase` Dart fields). Implement `getAttribution`/`getRisk` in `DashboardApi`, formatting each `DateTime` as `date.toIso8601String().split('T').first` for the `start_date`/`end_date` query parameters.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd frontend && flutter test test/api/dashboard_api_test.dart`
Expected: PASS

- [ ] **Step 5: Run `flutter analyze`**

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/models/dashboard.dart frontend/lib/api/dashboard_api.dart frontend/test/api/dashboard_api_test.dart
git commit -m "feat: add attribution/risk models and DashboardApi methods"
```

---

### Task 4: Frontend — AnalysisProvider

**Files:**
- Create: `frontend/lib/providers/analysis_provider.dart`
- Test: `frontend/test/providers/analysis_provider_test.dart`

**Interfaces:**
- Consumes: `DashboardApiBase.getTrend`/`getAttribution`/`getRisk` (Task 3), `TargetsApiBase.listTargets` (existing).
- Produces: `AnalysisPeriod` enum (`oneMonth`, `threeMonths`, `ytd`, `all`). `AllocationSeries` (`assetClass: String`, `targetPct: double`, `points: List<({DateTime date, double pct})>`). `AnalysisProvider extends ChangeNotifier`, constructed as `AnalysisProvider({required DashboardApiBase dashboardApi, required TargetsApiBase targetsApi})` — mirroring `DashboardProvider`'s and `InsightsProvider`'s exact constructor shape, each storing its args in a private `_dashboardApi`/`_targetsApi` field — with `LoadState state`, `List<AllocationSeries> allocationHistory`, `List<AttributionItem> attributionItems`, `RiskSummary? risk`, `AnalysisPeriod period`, `String? errorMessage`, `String currency = 'CAD'` (an independent field, not synced from `DashboardProvider` — same convention `InsightsProvider.currency` already follows, no cross-provider currency sync exists anywhere in this codebase today), `Future<void> load()`, `Future<void> setPeriod(AnalysisPeriod period)` (re-fetches only the attribution data for the new period, following `DashboardProvider.refreshDrift()`'s lighter-weight patch pattern rather than a full reload), `void reset()`.

- [ ] **Step 1: Write the failing tests**

```dart
test('load() computes allocation percentages from the trend and target data', () async {
  // Fake API: getTrend('CAD', 'asset_class') returns one series ("equity",
  // [(2026-01-01, 100)]); getTrend('CAD', 'none') returns [(2026-01-01, 200)];
  // listTargets() returns [AllocationTarget(assetClass: 'equity', targetPct: 60, ...)].
  // After load(), allocationHistory has one AllocationSeries with
  // assetClass 'equity', targetPct 60, and one point at 2026-01-01 with
  // pct == 50.0 (100/200 * 100).
});

test('load() fetches attribution for the default period (1 month) and risk', () async {
  // Assert the fake API's getAttribution was called with a start_date
  // approximately 30 days before today and end_date == today, and that
  // attributionItems/risk are populated from the fake's fixed response.
});

test('setPeriod(ytd) re-fetches attribution with a January 1st start date, not a full reload', () async {
  // Assert getTrend/listTargets/getRisk are NOT called again, only
  // getAttribution, with start_date == January 1st of the current year.
});

test('a load() response landing after reset() does not overwrite the reset state', () async {
  // Same generation-guard pattern already used by every other provider
  // in this codebase (DashboardProvider, ConnectionsProvider) — gate a
  // fake API call, call reset() before it resolves, then let it resolve,
  // and assert the provider's data is still empty/reset.
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd frontend && flutter test test/providers/analysis_provider_test.dart`
Expected: FAIL — `AnalysisProvider` doesn't exist yet.

- [ ] **Step 3: Implement `AnalysisProvider`**

Follow `DashboardProvider`'s exact `LoadState`/`_generation` staleness-guard conventions (see `frontend/lib/providers/dashboard_provider.dart`) for both `load()` and `setPeriod()`. Compute each `AllocationSeries`' points by matching dates between the `asset_class`-grouped trend series and the `none`-grouped ("Total") trend series — for each point in an asset-class series, find the Total series' point at the same `takenAt` and divide. Period-to-`start_date` mapping: `oneMonth` → `DateTime.now().subtract(const Duration(days: 30))`; `threeMonths` → 90 days; `ytd` → `DateTime(DateTime.now().year, 1, 1)`; `all` → `DateTime(2000, 1, 1)` (a sentinel predating any real data — the backend's own "no prior data" handling, already tested in Task 1, makes this safe). `end_date` is always `DateTime.now()` for every preset.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd frontend && flutter test test/providers/analysis_provider_test.dart`
Expected: PASS

- [ ] **Step 5: Run `flutter analyze`**

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/providers/analysis_provider.dart frontend/test/providers/analysis_provider_test.dart
git commit -m "feat: add AnalysisProvider with allocation history and period-scoped attribution"
```

---

### Task 5: Frontend — allocation drift chart widget

**Files:**
- Create: `frontend/lib/widgets/allocation_drift_chart.dart`
- Test: `frontend/test/widgets/allocation_drift_chart_test.dart`

**Interfaces:**
- Consumes: `AllocationSeries` (Task 4), `colorForKey` (existing, `frontend/lib/widgets/grouped_trend_chart.dart`).
- Produces: `AllocationDriftChart({required List<AllocationSeries> series})`, a `StatelessWidget`.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('renders one line per asset class plus a flat target line at its targetPct', (tester) async {
  final series = [
    AllocationSeries(assetClass: 'equity', targetPct: 60, points: [
      (date: DateTime(2026, 1, 1), pct: 50.0),
      (date: DateTime(2026, 2, 1), pct: 55.0),
    ]),
  ];
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: AllocationDriftChart(series: series))));

  final chart = tester.widget<LineChart>(find.byType(LineChart));
  // Two bars for one series: the actual line and its flat target line.
  expect(chart.data.lineBarsData, hasLength(2));
  expect(find.text('equity'), findsOneWidget);
});

testWidgets('an empty series list renders without a LineChart', (tester) async {
  await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AllocationDriftChart(series: []))));
  expect(find.byType(LineChart), findsNothing);
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd frontend && flutter test test/widgets/allocation_drift_chart_test.dart`
Expected: FAIL — the widget doesn't exist yet.

- [ ] **Step 3: Implement `AllocationDriftChart`**

Let `allAssetClasses = series.map((s) => s.assetClass).toList()` once, from the widget's `series` parameter. Then for each entry `s` in `series`: one `LineChartBarData` built from `s.points` (same date-to-x-index alignment convention `GroupedTrendChart` already uses — one shared, sorted set of dates across all entries), colored via `colorForKey(s.assetClass, allAssetClasses)` (the existing `Color colorForKey(String key, List<String> allKeys)` in `grouped_trend_chart.dart`); and one additional flat `LineChartBarData` at `y = series.targetPct` across the same x range, same color, `dashArray: [4, 4]` to visually distinguish it from the actual line. Legend lists each asset class once (not the target lines separately).

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd frontend && flutter test test/widgets/allocation_drift_chart_test.dart`
Expected: PASS

- [ ] **Step 5: Run `flutter analyze`**

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/widgets/allocation_drift_chart.dart frontend/test/widgets/allocation_drift_chart_test.dart
git commit -m "feat: add allocation drift chart widget with target overlay lines"
```

---

### Task 6: Frontend — attribution list and period selector widgets

**Files:**
- Create: `frontend/lib/widgets/attribution_list.dart`
- Create: `frontend/lib/widgets/period_selector.dart`
- Test: `frontend/test/widgets/attribution_list_test.dart`
- Test: `frontend/test/widgets/period_selector_test.dart`

**Interfaces:**
- Consumes: `AttributionItem` (Task 3/4), `AnalysisPeriod` (Task 4).
- Produces: `AttributionList({required List<AttributionItem> items, required String currency})`, `PeriodSelector({required AnalysisPeriod selected, required ValueChanged<AnalysisPeriod> onChanged})`.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('AttributionList shows each item\'s change, formatted, with a "new this period" label when start_value is 0',
    (tester) async {
  final items = [
    AttributionItem(key: 'equity', startValue: 1000, endValue: 1500, change: 500),
    AttributionItem(key: 'crypto', startValue: 0, endValue: 300, change: 300),
  ];
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: AttributionList(items: items, currency: 'CAD'))));

  expect(find.text('equity'), findsOneWidget);
  expect(find.textContaining('new this period'), findsOneWidget); // only for crypto
});

testWidgets('PeriodSelector highlights the selected period and calls onChanged on tap', (tester) async {
  AnalysisPeriod? tapped;
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: PeriodSelector(
    selected: AnalysisPeriod.oneMonth,
    onChanged: (p) => tapped = p,
  ))));

  await tester.tap(find.text('YTD'));
  await tester.pump();
  expect(tapped, AnalysisPeriod.ytd);
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd frontend && flutter test test/widgets/attribution_list_test.dart test/widgets/period_selector_test.dart`
Expected: FAIL — neither widget exists yet.

- [ ] **Step 3: Implement `AttributionList` and `PeriodSelector`**

`AttributionList`: one row per item, showing `key`, the formatted `change` (`NumberFormat.currency(name: currency, decimalDigits: 0)`, matching `account_breakdown_list.dart`'s existing formatting convention), colored positive/negative (reuse `kColorPositive`/`kColorWarning` from `theme.dart`), and the literal text `"new this period"` appended when `item.startValue == 0`. `PeriodSelector`: four `ChoiceChip`s ("1M", "3M", "YTD", "All"), mirroring `projection_screen.dart`'s `_HorizonSelector`'s `ChoiceChip`/`selected`/`onTap` pattern exactly.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd frontend && flutter test test/widgets/attribution_list_test.dart test/widgets/period_selector_test.dart`
Expected: PASS

- [ ] **Step 5: Run `flutter analyze`**

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/widgets/attribution_list.dart frontend/lib/widgets/period_selector.dart frontend/test/widgets/attribution_list_test.dart frontend/test/widgets/period_selector_test.dart
git commit -m "feat: add attribution list and period selector widgets"
```

---

### Task 7: Frontend — risk flags widget

**Files:**
- Create: `frontend/lib/widgets/risk_flags.dart`
- Test: `frontend/test/widgets/risk_flags_test.dart`

**Interfaces:**
- Consumes: `RiskSummary` (Task 3/4).
- Produces: `RiskFlags({required RiskSummary risk, required String currency})`.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('shows a flag when the largest holding exceeds 20% of net worth', (tester) async {
  final risk = RiskSummary(
    byCurrency: {'CAD': 1000},
    largestHolding: LargestHolding(label: 'Big ETF', assetClass: 'equity', value: 250, pctOfNetWorth: 25.0),
  );
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: RiskFlags(risk: risk, currency: 'CAD'))));
  expect(find.textContaining('Big ETF'), findsOneWidget);
});

testWidgets('shows no concentration flag when the largest holding is under 20%', (tester) async {
  final risk = RiskSummary(
    byCurrency: {'CAD': 1000},
    largestHolding: LargestHolding(label: 'Small position', assetClass: 'equity', value: 100, pctOfNetWorth: 10.0),
  );
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: RiskFlags(risk: risk, currency: 'CAD'))));
  expect(find.textContaining('Small position'), findsNothing);
});

testWidgets('shows a flag when one currency exceeds 70% of net worth', (tester) async {
  final risk = RiskSummary(byCurrency: {'CAD': 800, 'USD': 200}, largestHolding: null);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: RiskFlags(risk: risk, currency: 'CAD'))));
  expect(find.textContaining('CAD'), findsOneWidget);
});

testWidgets('shows a quiet "no concerns" state when nothing trips', (tester) async {
  final risk = RiskSummary(byCurrency: {'CAD': 500, 'USD': 500}, largestHolding: null);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: RiskFlags(risk: risk, currency: 'CAD'))));
  expect(find.textContaining('No concerns'), findsOneWidget);
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd frontend && flutter test test/widgets/risk_flags_test.dart`
Expected: FAIL — the widget doesn't exist yet.

- [ ] **Step 3: Implement `RiskFlags`**

Compute `risk.largestHolding != null && risk.largestHolding!.pctOfNetWorth > 20` for the concentration flag, and `risk.byCurrency.values.any/entries where one currency's value / total > 70%` for the currency flag (compute the total as the sum of `byCurrency.values`). Render each tripped flag with the real numbers (e.g. `"Big ETF is 25% of your net worth"`, `"CAD is 80% of your net worth"`); render a single `"No concerns"` message when neither trips.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd frontend && flutter test test/widgets/risk_flags_test.dart`
Expected: PASS

- [ ] **Step 5: Run `flutter analyze`**

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/widgets/risk_flags.dart frontend/test/widgets/risk_flags_test.dart
git commit -m "feat: add risk flags widget"
```

---

### Task 8: Frontend — Analysis screen, nav tab, and provider wiring

**Files:**
- Create: `frontend/lib/screens/analysis_screen.dart`
- Modify: `frontend/lib/screens/home_shell.dart`
- Modify: `frontend/lib/router.dart`
- Modify: `frontend/lib/main.dart`
- Test: `frontend/test/screens/analysis_screen_test.dart`
- Test: `frontend/test/screens/home_shell_test.dart` (if one exists — otherwise add the new tab's assertions to whichever existing test covers `HomeShell`'s navigation)

**Interfaces:**
- Consumes: `AnalysisProvider` (Task 4), `AllocationDriftChart` (Task 5), `AttributionList`/`PeriodSelector` (Task 6), `RiskFlags` (Task 7).

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('AnalysisScreen renders all three sections once loaded', (tester) async {
  // Pump with a fake AnalysisProvider already loaded; assert
  // find.byType(AllocationDriftChart), find.byType(AttributionList),
  // find.byType(RiskFlags), and find.byType(PeriodSelector) each find
  // exactly one widget.
});

testWidgets('tapping a period in PeriodSelector calls provider.setPeriod', (tester) async {
  // Pump AnalysisScreen with a fake AnalysisProvider (period: oneMonth);
  // tap the "YTD" chip; assert the fake's setPeriod was called once with
  // AnalysisPeriod.ytd.
});

testWidgets('tapping the Analysis tab in HomeShell navigates to /analysis', (tester) async {
  // Pump a HomeShell-wrapped router at /dashboard; tap the "Analysis"
  // BottomNavigationBarItem; assert the router's current location is
  // '/analysis' (mirror whichever existing test already does this for
  // the Dashboard/Insights tabs).
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd frontend && flutter test test/screens/analysis_screen_test.dart`
Expected: FAIL — `AnalysisScreen` doesn't exist yet.

- [ ] **Step 3: Implement `AnalysisScreen`**

A `Scaffold` with an `AppBar` titled "Analysis", body a `ListView` of the three sections in the order: allocation drift chart, period selector + attribution list, risk flags. Loading/error states follow `InsightsScreen`'s existing pattern (a spinner while `LoadState.loading`, a retry button on `LoadState.error`).

- [ ] **Step 4: Add the third tab to `HomeShell`**

Add an `Icons.analytics` (or similar) `BottomNavigationBarItem` labeled "Analysis"; extend the `currentIndex`/`onTap` logic for the new `/analysis` route, following the existing two-tab pattern exactly.

- [ ] **Step 5: Add the route to `router.dart`**

A `GoRoute(path: '/analysis', builder: (c, s) => const AnalysisScreen())` nested inside the existing `ShellRoute`, alongside `/dashboard` and `/insights`.

- [ ] **Step 6: Wire `AnalysisProvider` in `main.dart`**

Construct it once in `_MyAppState` (same place `_connectionsProvider` is constructed) and add `ChangeNotifierProvider<AnalysisProvider>.value(value: _analysisProvider)` to the `MultiProvider` list; call its `reset()` wherever the other session-scoped providers are reset on sign-out.

- [ ] **Step 7: Run all frontend tests to verify they pass**

Run: `cd frontend && flutter test`
Expected: all passing

- [ ] **Step 8: Run `flutter analyze`**

- [ ] **Step 9: Commit**

```bash
git add frontend/lib/screens/analysis_screen.dart frontend/lib/screens/home_shell.dart frontend/lib/router.dart frontend/lib/main.dart frontend/test/screens/analysis_screen_test.dart
git commit -m "feat: add Analysis screen as a third bottom-nav tab"
```
