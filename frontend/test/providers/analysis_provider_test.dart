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
  });
}
