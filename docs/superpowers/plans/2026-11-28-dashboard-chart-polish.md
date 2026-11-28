# Dashboard Chart Polish Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a gradient fill, a tap-to-reveal tooltip, tab-tracking stat tiles, and a toggleable legend to the dashboard's grouped trend chart.

**Architecture:** Extend the existing `GroupedTrendChart` widget in place using `fl_chart`'s own `BarAreaData` (gradient fill) and `LineTouchData`/`LineTouchTooltipData` (tooltip) APIs, convert it to a `StatefulWidget` to hold local legend-toggle state, and add one new small widget (`GroupSummaryTiles`) that `dashboard_screen.dart` renders conditionally next to the chart. No backend changes; all data comes from the `TrendSeries` list the screen already fetches.

**Tech Stack:** Flutter, `fl_chart` 1.3.1 (per `frontend/pubspec.lock`), `intl` (already a dependency, used for currency formatting).

**Spec:** `docs/superpowers/specs/2026-11-28-dashboard-chart-polish-design.md`

## Global Constraints

- `fl_chart` only — no new packages.
- No backend changes; every value renders from `TrendSeries`/`TrendSeriesPoint` data the screen already fetches via `GET /dashboard/trend`.
- All new colors come from `theme.dart`'s existing constants (`kColorAccent`, `kColorPositive`, `kColorWarning`, `kColorBond`, `kColorSurface`, `kColorBorder`, `kColorTextSecondary`) — no new hardcoded colors.
- `flutter analyze` must stay clean and all existing frontend tests must keep passing throughout.
- Money values format via `NumberFormat.currency(name: currency, decimalDigits: 0)`, matching the exact pattern already used in `lib/widgets/account_breakdown_list.dart`.

## Review Focus

- A tapped date where not every series has a point (an account two years old next to one two months old) — the tooltip must list only the series actually present there, never crash or show a stale value (Task 2).
- Hiding every series via the legend must leave an empty-but-non-crashing chart, not throw (Task 4).
- Stat tiles must still render for a tab with exactly one series that isn't the Total tab (e.g. someone with a single account, viewing "By Account") — hiding is tied to the tab identity, not to how many series happen to be in it (Task 3).
- Switching group-by tabs must reset any hidden legend keys back to all-visible — a key hidden under "By Asset Class" must not still be hidden after switching to "By Account" and back, even though both tabs could coincidentally share a key spelling (Task 4/5).
- Gradient fill must never appear on a multi-series tab, even though single- and multi-series charts share the same widget and build method (Task 1).

---

### Task 1: Gradient fill under the Total-tab line

**Files:**
- Modify: `frontend/lib/widgets/grouped_trend_chart.dart`
- Test: `frontend/test/widgets/grouped_trend_chart_test.dart`

**Interfaces:**
- Consumes: nothing new — `GroupedTrendChart(series: ...)` as it exists today.
- Produces: no change to the public constructor. Later tasks modify the same `build()` method.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('a single series gets a gradient fill below its line', (tester) async {
  final series = [
    TrendSeries(key: 'Total', points: [
      TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0),
      TrendSeriesPoint(takenAt: DateTime(2026, 2, 1), value: 120.0),
    ]),
  ];
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupedTrendChart(series: series))));

  final chart = tester.widget<LineChart>(find.byType(LineChart));
  expect(chart.data.lineBarsData.single.belowBarData.show, isTrue);
  expect(chart.data.lineBarsData.single.belowBarData.gradient, isNotNull);
});

testWidgets('multi-series charts have no gradient fill on any line', (tester) async {
  final series = [
    TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0)]),
    TrendSeries(key: 'cash', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 50.0)]),
  ];
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupedTrendChart(series: series))));

  final chart = tester.widget<LineChart>(find.byType(LineChart));
  for (final bar in chart.data.lineBarsData) {
    expect(bar.belowBarData.show, isFalse);
  }
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/widgets/grouped_trend_chart_test.dart`
Expected: FAIL — `belowBarData.show` is `false` for the single-series case (no gradient wired up yet).

- [ ] **Step 3: Implement the gradient in `grouped_trend_chart.dart`**

In the `for (final s in series)` loop that builds `lineBarsData`, when `series.length == 1`, set `belowBarData: BarAreaData(show: true, gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0)]))` (`color` is the same `colorForKey(s.key, allKeys)` value already used for the line). Leave `belowBarData` at its default (unset) when `series.length != 1`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/widgets/grouped_trend_chart_test.dart`
Expected: PASS

- [ ] **Step 5: Run `flutter analyze` and confirm it's clean**

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/widgets/grouped_trend_chart.dart frontend/test/widgets/grouped_trend_chart_test.dart
git commit -m "feat: add gradient fill under the Total-tab trend line"
```

---

### Task 2: Tap-to-reveal tooltip

**Files:**
- Modify: `frontend/lib/widgets/grouped_trend_chart.dart`
- Modify: `frontend/lib/screens/dashboard_screen.dart:188`
- Test: `frontend/test/widgets/grouped_trend_chart_test.dart`

**Interfaces:**
- Consumes: `NumberFormat` from `package:intl/intl.dart` (already a project dependency — see `account_breakdown_list.dart`'s import).
- Produces: `GroupedTrendChart` gains a new **required** constructor parameter `required String currency` (e.g. `'CAD'`), used only for tooltip formatting. `dashboard_screen.dart:188` must be updated to pass it.

- [ ] **Step 1: Write the failing tests**

```dart
import 'package:intl/intl.dart';
// ...

testWidgets('tapping the chart shows a tooltip with the date and each series value',
    (tester) async {
  final series = [
    TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0)]),
    TrendSeries(key: 'cash', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 50.0)]),
  ];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: GroupedTrendChart(series: series, currency: 'CAD')),
  ));

  final chart = tester.widget<LineChart>(find.byType(LineChart));
  final tooltipData = chart.data.lineTouchData.touchTooltipData;
  final touchedSpots = [
    LineBarSpot(chart.data.lineBarsData[0], 0, chart.data.lineBarsData[0].spots.single),
    LineBarSpot(chart.data.lineBarsData[1], 1, chart.data.lineBarsData[1].spots.single),
  ];
  final items = tooltipData.getTooltipItems(touchedSpots);

  final allText = items.map((i) => i?.text ?? '').join('\n');
  expect(allText, contains(DateFormat.yMMMd().format(DateTime(2026, 1, 1))));
  expect(allText, contains('equity'));
  expect(allText, contains(NumberFormat.currency(name: 'CAD', decimalDigits: 0).format(100.0)));
  expect(allText, contains('cash'));
  expect(allText, contains(NumberFormat.currency(name: 'CAD', decimalDigits: 0).format(50.0)));
  expect(allText, contains('Total:'));
  expect(allText, contains(NumberFormat.currency(name: 'CAD', decimalDigits: 0).format(150.0)));
});

testWidgets('a single visible series has no Total row in the tooltip', (tester) async {
  // Deliberately NOT keyed 'Total' — that would make the real per-series
  // row ("equity: ...") collide textually with the assertion below for
  // the wrong reason. 'equity' keeps the assertion meaningful.
  final series = [
    TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0)]),
  ];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: GroupedTrendChart(series: series, currency: 'CAD')),
  ));

  final chart = tester.widget<LineChart>(find.byType(LineChart));
  final items = chart.data.lineTouchData.touchTooltipData.getTooltipItems([
    LineBarSpot(chart.data.lineBarsData[0], 0, chart.data.lineBarsData[0].spots.single),
  ]);

  expect(items.map((i) => i?.text ?? '').join('\n'), isNot(contains('Total:')));
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/widgets/grouped_trend_chart_test.dart`
Expected: FAIL — `currency` isn't a recognized named parameter yet.

- [ ] **Step 3: Implement the tooltip in `grouped_trend_chart.dart`**

Add `required this.currency` to the constructor and a `final String currency` field. Keep a local `moneyFormat = NumberFormat.currency(name: currency, decimalDigits: 0)` in `build()`.

Set `lineTouchData` on `LineChartData` to:

```dart
LineTouchData(
  touchTooltipData: LineTouchTooltipData(
    getTooltipColor: (_) => kColorChipBackground,
    getTooltipItems: (touchedSpots) {
      final date = sortedDates[touchedSpots.first.x.round()];
      final total = touchedSpots.fold<double>(0, (sum, spot) => sum + spot.y);
      return [
        for (var i = 0; i < touchedSpots.length; i++)
          LineTooltipItem(
            [
              if (i == 0) DateFormat.yMMMd().format(date),
              '${series[touchedSpots[i].barIndex].key}: ${moneyFormat.format(touchedSpots[i].y)}',
              if (i == touchedSpots.length - 1 && touchedSpots.length > 1)
                'Total: ${moneyFormat.format(total)}',
            ].join('\n'),
            const TextStyle(color: kColorTextPrimary, fontSize: 12),
          ),
      ];
    },
  ),
)
```

`LineTouchData`'s own default `getTouchedSpotIndicator` already draws a thicker line and larger dot on each touched point — leave it at its default rather than overriding it; it already satisfies the design doc's "vertical touch-indicator line."

`series[touchedSpots[i].barIndex].key` looks up the key directly against the full `series` list passed to the widget — this is correct for this task since nothing filters `lineBarsData` yet; Task 4 introduces a `visibleSeries` list and must change this lookup to index into that list instead (see Task 4's own Interfaces note).

- [ ] **Step 4: Update the call site**

In `frontend/lib/screens/dashboard_screen.dart:188`, change
`GroupedTrendChart(series: _visibleSeries(provider, data))` to
`GroupedTrendChart(series: _visibleSeries(provider, data), currency: data.currency)`.

- [ ] **Step 5: Run tests to verify they pass**

Run: `flutter test test/widgets/grouped_trend_chart_test.dart test/screens/dashboard_screen_test.dart`
Expected: PASS

- [ ] **Step 6: Run `flutter analyze` and confirm it's clean**

- [ ] **Step 7: Commit**

```bash
git add frontend/lib/widgets/grouped_trend_chart.dart frontend/lib/screens/dashboard_screen.dart frontend/test/widgets/grouped_trend_chart_test.dart
git commit -m "feat: add tap tooltip (date, per-series value, total) to the trend chart"
```

---

### Task 3: Stat tiles tracking the active group-by tab

**Files:**
- Create: `frontend/lib/widgets/group_summary_tiles.dart`
- Modify: `frontend/lib/screens/dashboard_screen.dart:188`
- Test: `frontend/test/widgets/group_summary_tiles_test.dart`

**Interfaces:**
- Consumes: `TrendSeries`/`TrendSeriesPoint` (`lib/models/dashboard.dart`), `colorForKey` (`lib/widgets/grouped_trend_chart.dart`).
- Produces: `GroupSummaryTiles({required List<TrendSeries> series, required String currency})`, a `StatelessWidget`. `dashboard_screen.dart` renders it conditionally (not on the Total tab).

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('renders one tile per series, sorted by value descending', (tester) async {
  final series = [
    TrendSeries(key: 'bond', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 50.0)]),
    TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 200.0)]),
  ];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: GroupSummaryTiles(series: series, currency: 'CAD')),
  ));

  expect(find.text('equity'), findsOneWidget);
  expect(find.text('bond'), findsOneWidget);
  expect(find.text(NumberFormat.currency(name: 'CAD', decimalDigits: 0).format(200.0)), findsOneWidget);

  // equity (200) must come before bond (50) in the render order.
  final equityPos = tester.getTopLeft(find.text('equity'));
  final bondPos = tester.getTopLeft(find.text('bond'));
  expect(equityPos.dy <= bondPos.dy && equityPos.dx <= bondPos.dx, isTrue);
});

testWidgets('a single series still renders one tile (not a Total-tab concept)', (tester) async {
  final series = [
    TrendSeries(key: 'Futu HK', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 300.0)]),
  ];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: GroupSummaryTiles(series: series, currency: 'CAD')),
  ));

  expect(find.text('Futu HK'), findsOneWidget);
});

testWidgets('an empty series list renders nothing', (tester) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: GroupSummaryTiles(series: const [], currency: 'CAD')),
  ));

  expect(find.byType(GroupSummaryTiles), findsOneWidget);
  expect(tester.widget<GroupSummaryTiles>(find.byType(GroupSummaryTiles)).series, isEmpty);
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/widgets/group_summary_tiles_test.dart`
Expected: FAIL — `group_summary_tiles.dart` doesn't exist yet.

- [ ] **Step 3: Implement `GroupSummaryTiles` in `frontend/lib/widgets/group_summary_tiles.dart`**

A `StatelessWidget` taking `required List<TrendSeries> series` and `required String currency`. In `build()`: skip any series whose `points` list is empty (defensive — the backend does not currently emit these); sort the remainder descending by `.points.last.value`; render a `Wrap(spacing: 8, runSpacing: 8, children: [...])` of small `Container`s (background `kColorSurface`, border `kColorBorder`, radius 10), each showing a `colorForKey(s.key, allKeys)` dot, the key (`Text`, `kColorTextSecondary`), and `NumberFormat.currency(name: currency, decimalDigits: 0).format(s.points.last.value)` (`Text`, bold). `allKeys` is `[for (final s in series) s.key]`, matching the pattern in `grouped_trend_chart.dart`. Return `const SizedBox.shrink()` only when, after the empty-points filter, nothing remains to render — an empty `series` list still renders as a `GroupSummaryTiles` widget in the tree (per the last test above), it just draws nothing visible.

- [ ] **Step 4: Wire it into `dashboard_screen.dart`**

In `_buildLoaded`, directly after line 188's `GroupedTrendChart(...)`, add:

```dart
if (provider.groupBy != 'none') ...[
  const SizedBox(height: 12),
  GroupSummaryTiles(series: _visibleSeries(provider, data), currency: data.currency),
],
```

(placed before the existing `if (provider.groupBy == 'account') ...` block for the account filter chips).

- [ ] **Step 5: Run tests to verify they pass**

Run: `flutter test test/widgets/group_summary_tiles_test.dart test/screens/dashboard_screen_test.dart`
Expected: PASS

- [ ] **Step 6: Run `flutter analyze` and confirm it's clean**

- [ ] **Step 7: Commit**

```bash
git add frontend/lib/widgets/group_summary_tiles.dart frontend/lib/screens/dashboard_screen.dart frontend/test/widgets/group_summary_tiles_test.dart
git commit -m "feat: add stat tiles tracking the active dashboard group-by tab"
```

---

### Task 4: Toggleable legend

**Files:**
- Modify: `frontend/lib/widgets/grouped_trend_chart.dart`
- Modify: `frontend/lib/screens/dashboard_screen.dart:188`
- Test: `frontend/test/widgets/grouped_trend_chart_test.dart`

**Interfaces:**
- Consumes: Task 2's `lineTouchData`/tooltip code and Task 1's gradient-fill code — both must now read from a `visibleSeries` list instead of the full `series` list (see Step 3).
- Produces: no new constructor parameters. `GroupedTrendChart` becomes a `StatefulWidget`. `dashboard_screen.dart`'s chart instantiation gains `key: ValueKey(provider.groupBy)`.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('tapping a legend entry hides that series from the chart but keeps it in the legend, dimmed',
    (tester) async {
  final series = [
    TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0)]),
    TrendSeries(key: 'cash', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 50.0)]),
  ];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: GroupedTrendChart(series: series, currency: 'CAD')),
  ));

  await tester.tap(find.text('equity'));
  await tester.pump();

  final chart = tester.widget<LineChart>(find.byType(LineChart));
  expect(chart.data.lineBarsData, hasLength(1));
  expect(find.text('equity'), findsOneWidget); // still in the legend
  expect(find.text('cash'), findsOneWidget);
});

testWidgets('hiding every series leaves an empty, non-crashing chart', (tester) async {
  final series = [
    TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0)]),
  ];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: GroupedTrendChart(series: series, currency: 'CAD')),
  ));

  await tester.tap(find.text('equity'));
  await tester.pump();

  expect(tester.takeException(), isNull);
  final chart = tester.widget<LineChart>(find.byType(LineChart));
  expect(chart.data.lineBarsData, isEmpty);
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/widgets/grouped_trend_chart_test.dart`
Expected: FAIL — legend entries aren't tappable yet.

- [ ] **Step 3: Convert `GroupedTrendChart` to a `StatefulWidget`**

Move the existing `build()` body into `_GroupedTrendChartState`, adding `final Set<String> _hiddenKeys = {}`. Compute `final visibleSeries = [for (final s in widget.series) if (!_hiddenKeys.contains(s.key)) s];` once at the top of `build()`, and use `visibleSeries` (not `widget.series`) everywhere `lineBarsData` is built, everywhere the gradient-fill condition checks a count, and in the tooltip's `series[touchedSpots[i].barIndex].key` lookup from Task 2 (change that lookup to `visibleSeries[touchedSpots[i].barIndex].key`). `allKeys` passed to `colorForKey` stays derived from `widget.series` (the full set), not `visibleSeries`, so a key's color never changes when it's hidden and re-shown. In the legend's `Wrap`, wrap each entry in a `GestureDetector` (`onTap: () => setState(() { _hiddenKeys.contains(s.key) ? _hiddenKeys.remove(s.key) : _hiddenKeys.add(s.key); })`) built from `widget.series` (not `visibleSeries`, so hidden entries stay listed) and dim a hidden entry's `Text` with `style: TextStyle(color: kColorTextMuted, decoration: TextDecoration.lineThrough)`.

- [ ] **Step 4: Reset toggle state on tab switch**

In `frontend/lib/screens/dashboard_screen.dart:188`, add `key: ValueKey(provider.groupBy)` to the `GroupedTrendChart(...)` constructor call, so Flutter creates a fresh `_GroupedTrendChartState` (and thus an empty `_hiddenKeys`) whenever `provider.groupBy` changes.

- [ ] **Step 5: Run tests to verify they pass**

Run: `flutter test test/widgets/grouped_trend_chart_test.dart test/screens/dashboard_screen_test.dart`
Expected: PASS

- [ ] **Step 6: Run `flutter analyze` and confirm it's clean**

- [ ] **Step 7: Commit**

```bash
git add frontend/lib/widgets/grouped_trend_chart.dart frontend/lib/screens/dashboard_screen.dart frontend/test/widgets/grouped_trend_chart_test.dart
git commit -m "feat: make the trend chart legend toggle series visibility"
```

---

### Task 5: Cross-cutting dashboard integration tests

**Files:**
- Test: `frontend/test/screens/dashboard_screen_test.dart`

**Interfaces:**
- Consumes: everything from Tasks 1–4. No production code changes in this task.

- [ ] **Step 1: Write the failing tests**

```dart
testWidgets('stat tiles are hidden on the Total tab but shown on By Account', (tester) async {
  // Build a provider/fake with two accounts via FakeDashboardApi (see
  // existing tests in this file for the exact setup pattern) and load it.
  // On the initial (Total) tab: expect find.byType(GroupSummaryTiles) to
  // find a widget whose rendered tile Containers are absent (no tile text
  // for either account name).
  // After tapping the "By Account" segment: expect both account names to
  // appear as tiles.
});

testWidgets('hiding a series in the legend under one tab does not carry over after switching tabs',
    (tester) async {
  // Switch to "By Account", tap the first account's legend entry to hide
  // it, switch to "By Asset Class", then back to "By Account": assert the
  // account's line is visible again (lineBarsData length back to the full
  // account count), proving the ValueKey(provider.groupBy) reset works
  // end-to-end through the real screen, not just the chart widget in
  // isolation.
});
```

Use the existing `buildSubject`/`FakeDashboardApi` helpers already in this file (see the tests above `main()`) for provider setup — a `DashboardData` with 2+ accounts across 2+ asset classes, matching the shape `FakeDashboardApi`'s existing fixtures use elsewhere in this file.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/screens/dashboard_screen_test.dart`
Expected: FAIL if either behavior is wrong; if Tasks 1–4 were implemented correctly these may already pass on first run — if so, skip to Step 4 without writing new production code.

- [ ] **Step 3: Fix anything these tests reveal**

Only touch `grouped_trend_chart.dart`, `group_summary_tiles.dart`, or `dashboard_screen.dart` if a test fails — do not change passing behavior.

- [ ] **Step 4: Run the full frontend test suite**

Run: `flutter test`
Expected: PASS (all tests, not just this file)

- [ ] **Step 5: Run `flutter analyze` and confirm it's clean**

- [ ] **Step 6: Commit**

```bash
git add frontend/test/screens/dashboard_screen_test.dart
git commit -m "test: cover tab-tracking stat tiles and legend-reset-on-tab-switch end to end"
```
