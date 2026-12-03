import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/models/allocation_target.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/providers/analysis_provider.dart';
import 'package:personfin/providers/dashboard_provider.dart' show LoadState;

import '../fakes.dart';

void main() {
  group('AnalysisProvider', () {
    test('load() computes allocation percentages from the trend and target data', () async {
      final dashboardApi = FakeDashboardApi(
        fixedTrendByGroup: {
          'asset_class': GroupedTrend(series: [
            TrendSeries(key: 'equity', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0),
            ]),
          ]),
          'none': GroupedTrend(series: [
            TrendSeries(key: 'Total', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 200.0),
            ]),
          ]),
        },
        fixedAttribution: [],
        fixedRisk: RiskSummary(byCurrency: {}, largestHolding: null),
      );
      final targetsApi = FakeTargetsApi(
        fixedTargets: [
          AllocationTarget(id: 1, assetClass: 'equity', targetPct: 60.0, isUserSet: true),
        ],
      );
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);

      await provider.load();

      expect(provider.allocationHistory, hasLength(1));
      final series = provider.allocationHistory.single;
      expect(series.assetClass, 'equity');
      expect(series.targetPct, 60.0);
      expect(series.points, hasLength(1));
      expect(series.points.single.date, DateTime(2026, 1, 1));
      expect(series.points.single.pct, 50.0);
    });

    test('load() fetches attribution for the default period (1 month) and risk', () async {
      final fixedItems = [
        AttributionItem(key: 'equity', startValue: 1000, endValue: 1500, change: 500),
      ];
      final fixedRisk = RiskSummary(
        byCurrency: {'CAD': 1000.0},
        largestHolding:
            LargestHolding(label: 'Big ETF', assetClass: 'equity', value: 800.0, pctOfNetWorth: 80.0),
      );
      final dashboardApi = FakeDashboardApi(fixedAttribution: fixedItems, fixedRisk: fixedRisk);
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());

      await provider.load();

      expect(provider.state, LoadState.loaded);
      expect(provider.attributionItems, fixedItems);
      expect(provider.risk, fixedRisk);

      final now = DateTime.now();
      final expectedStart = now.subtract(const Duration(days: 30));
      expect(dashboardApi.lastAttributionStartDate, isNotNull);
      expect(dashboardApi.lastAttributionStartDate!.difference(expectedStart).inSeconds.abs(),
          lessThan(5));
      expect(dashboardApi.lastAttributionEndDate!.difference(now).inSeconds.abs(), lessThan(5));
    });

    test('setPeriod(ytd) re-fetches attribution with a January 1st start date, not a full reload',
        () async {
      final dashboardApi = FakeDashboardApi();
      final targetsApi = FakeTargetsApi();
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();
      final trendCallsBefore = dashboardApi.trendCallCount;
      final riskCallsBefore = dashboardApi.riskCallCount;
      final listTargetsCallsBefore = targetsApi.listTargetsCallCount;
      final attributionCallsBefore = dashboardApi.attributionCallCount;

      await provider.setPeriod(AnalysisPeriod.ytd);

      expect(provider.period, AnalysisPeriod.ytd);
      expect(dashboardApi.trendCallCount, trendCallsBefore);
      expect(dashboardApi.riskCallCount, riskCallsBefore);
      expect(targetsApi.listTargetsCallCount, listTargetsCallsBefore);
      expect(dashboardApi.attributionCallCount, attributionCallsBefore + 1);

      final now = DateTime.now();
      expect(dashboardApi.lastAttributionStartDate, DateTime(now.year, 1, 1));
    });

    // Regression (reviewer finding on commit 0171934): setPeriod() shared
    // the top-level _generation counter, which is only bumped by reset(),
    // so two rapid setPeriod calls had no guard against resolving out of
    // issue order — whichever response happened to *land* last won,
    // regardless of which was issued last. Mirrors
    // DashboardProvider's "two rapid setGroupBy calls" regression test.
    test(
        'two rapid setPeriod calls resolve to the one issued last, even when its '
        "response arrives before the earlier call's", () async {
      final dashboardApi = GatedAttributionDashboardApi();
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());

      final firstCall =
          provider.setPeriod(AnalysisPeriod.ytd); // getAttribution call #1: gated, never resolves here
      await provider.setPeriod(AnalysisPeriod.threeMonths); // getAttribution call #2: resolves immediately

      expect(provider.period, AnalysisPeriod.threeMonths);
      expect(provider.attributionItems.single.key, 'call-2');

      // Now let the stale (ytd) response land, well after the
      // threeMonths response already won.
      dashboardApi.gate.complete();
      await firstCall;

      expect(provider.period, AnalysisPeriod.threeMonths);
      // Without the per-setPeriod generation guard, this would be 'call-1'.
      expect(provider.attributionItems.single.key, 'call-2');
    });

    test('a load() response landing after reset() does not overwrite the reset state', () async {
      final dashboardApi = GatedAnalysisDashboardApi();
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());

      final pending = provider.load();
      provider.reset();
      dashboardApi.gate.complete();
      await pending;

      expect(provider.state, LoadState.loading);
      expect(provider.allocationHistory, isEmpty);
      expect(provider.attributionItems, isEmpty);
      expect(provider.risk, isNull);
    });

    // Regression: load() and setPeriod() each wrote attributionItems with
    // no guard against each other (only setPeriod() vs setPeriod() was
    // guarded, via _periodGeneration). Once load() can be triggered while
    // the screen already shows loaded content (e.g. after a mutation
    // elsewhere in the app), a setPeriod() call still in flight must not
    // be allowed to overwrite whatever a later load() wrote.
    test('a load() call invalidates an in-flight setPeriod() response, so it cannot '
        "overwrite load()'s result when it lands late", () async {
      final dashboardApi = GatedPeriodVsLoadDashboardApi();
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());

      // setPeriod()'s getAttribution call (#1) is gated and won't resolve yet.
      final periodCall = provider.setPeriod(AnalysisPeriod.ytd);

      // load() issues getAttribution call #2, which resolves immediately.
      await provider.load();
      expect(provider.attributionItems.single.key, 'from-load');

      // Now let setPeriod()'s stale response land.
      dashboardApi.gate.complete();
      await periodCall;

      expect(provider.attributionItems.single.key, 'from-load');
    });

    // Regression (plan Task 1 / design spec): the "All" preset used a
    // DateTime(2000, 1, 1) sentinel instead of the account's earliest
    // snapshot date, making every attribution row show change == endValue
    // and get labelled "new this period" even when there's real history.
    test(
        'setPeriod(AnalysisPeriod.all) requests attribution with the earliest real '
        'snapshot date, not the year-2000 sentinel', () async {
      final earliest = DateTime(2024, 3, 15);
      final dashboardApi = FakeDashboardApi(
        fixedTrendByGroup: {
          'none': GroupedTrend(series: [
            TrendSeries(key: 'Total', points: [
              TrendSeriesPoint(takenAt: earliest, value: 100.0),
              TrendSeriesPoint(takenAt: DateTime(2025, 1, 1), value: 150.0),
            ]),
          ]),
        },
        fixedAttribution: [],
        fixedRisk: RiskSummary(byCurrency: {}, largestHolding: null),
      );
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());
      await provider.load();

      await provider.setPeriod(AnalysisPeriod.all);

      expect(provider.period, AnalysisPeriod.all);
      expect(dashboardApi.lastAttributionStartDate, earliest);
    });

    // Regression (Finding 5a): an asset class sold off entirely should
    // drop to 0% in the chart, not simply stop (which previously happened
    // because the trend data has no entry for a date with no holdings).
    test('a class that disappears partway through drops to 0%, not stops', () async {
      final dashboardApi = FakeDashboardApi(
        fixedTrendByGroup: {
          'asset_class': GroupedTrend(series: [
            TrendSeries(key: 'equity', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0),
              // No point on 2026-1-2: equity was sold off entirely.
            ]),
          ]),
          'none': GroupedTrend(series: [
            TrendSeries(key: 'Total', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0),
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 2), value: 100.0),
            ]),
          ]),
        },
        fixedAttribution: [],
        fixedRisk: RiskSummary(byCurrency: {}, largestHolding: null),
      );
      final targetsApi = FakeTargetsApi(fixedTargets: [
        AllocationTarget(id: 1, assetClass: 'equity', targetPct: 60.0, isUserSet: true),
      ]);
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);

      await provider.load();

      final series = provider.allocationHistory.single;
      expect(series.points, hasLength(2));
      expect(series.points[0].pct, 100.0);
      expect(series.points[1].pct, 0.0);
    });

    // Regression (Finding 5b): a class with a target but zero holdings
    // ever (the most interesting case: 100% under-allocated) must still
    // appear, as a flat 0% line, rather than being omitted entirely.
    test('a class with a target but no trend entries at all appears as a flat 0% line',
        () async {
      final dashboardApi = FakeDashboardApi(
        fixedTrendByGroup: {
          'asset_class': GroupedTrend(series: []),
          'none': GroupedTrend(series: [
            TrendSeries(key: 'Total', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0),
            ]),
          ]),
        },
        fixedAttribution: [],
        fixedRisk: RiskSummary(byCurrency: {}, largestHolding: null),
      );
      final targetsApi = FakeTargetsApi(fixedTargets: [
        AllocationTarget(id: 1, assetClass: 'bond', targetPct: 10.0, isUserSet: true),
      ]);
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);

      await provider.load();

      expect(provider.allocationHistory, hasLength(1));
      final series = provider.allocationHistory.single;
      expect(series.assetClass, 'bond');
      expect(series.targetPct, 10.0);
      expect(series.points, hasLength(1));
      expect(series.points.single.pct, 0.0);
    });
  });
}
