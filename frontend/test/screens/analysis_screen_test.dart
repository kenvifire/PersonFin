import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:personfin/api/api_client.dart';
import 'package:personfin/api/dashboard_api.dart';
import 'package:personfin/models/allocation_target.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/providers/analysis_provider.dart';
import 'package:personfin/providers/dashboard_provider.dart' show LoadState;
import 'package:personfin/screens/analysis_screen.dart';
import 'package:personfin/widgets/allocation_drift_chart.dart';
import 'package:personfin/widgets/attribution_list.dart';
import 'package:personfin/widgets/period_selector.dart';
import 'package:personfin/widgets/risk_flags.dart';

import '../fakes.dart';

/// [DashboardApiBase] whose `getAttribution` succeeds on its first call
/// (the initial `load()`) and fails on every later call (a `setPeriod()`
/// triggered from the screen) — lets a test simulate a failed period
/// switch on an otherwise already-loaded screen.
class FailOnSecondAttributionDashboardApi implements DashboardApiBase {
  int _attributionCallCount = 0;

  @override
  Future<DashboardData> getDashboard(String currency) async => dashboardFor(currency);

  @override
  Future<GroupedTrend> getTrend(String currency, String groupBy) async => GroupedTrend(series: []);

  @override
  Future<List<AttributionItem>> getAttribution(
      String currency, String groupBy, DateTime startDate, DateTime endDate) async {
    _attributionCallCount++;
    if (_attributionCallCount > 1) {
      throw ApiException(500, 'Could not switch period');
    }
    return [];
  }

  @override
  Future<RiskSummary> getRisk(String currency) async =>
      RiskSummary(byCurrency: {}, largestHolding: null);
}

/// Wraps [AnalysisScreen] in the [AnalysisProvider] it reads, mirroring
/// `insights_screen_test.dart`'s `buildSubject`.
Widget buildSubject(AnalysisProvider provider) {
  return ChangeNotifierProvider<AnalysisProvider>.value(
    value: provider,
    child: const MaterialApp(home: AnalysisScreen()),
  );
}

void main() {
  group('AnalysisScreen', () {
    testWidgets('shows a spinner while state is loading', (tester) async {
      final provider = AnalysisProvider(dashboardApi: FakeDashboardApi(), targetsApi: FakeTargetsApi());

      await tester.pumpWidget(buildSubject(provider));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('shows the error message and a Retry button when state is error, '
        'and tapping Retry calls provider.load() again', (tester) async {
      final dashboardApi = FakeDashboardApi(
        fixedTrendByGroup: {
          'asset_class': GroupedTrend(series: []),
          'none': GroupedTrend(series: []),
        },
        trendError: ApiException(503, 'Analysis temporarily unavailable'),
      );
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));

      expect(find.text('Analysis temporarily unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      // load() calls getTrend twice per attempt (asset_class and none).
      expect(dashboardApi.trendCallCount, 2);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(dashboardApi.trendCallCount, 4);
    });

    testWidgets('renders all three sections once loaded', (tester) async {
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
        fixedAttribution: [
          AttributionItem(key: 'equity', startValue: 1000, endValue: 1500, change: 500),
        ],
        fixedRisk: RiskSummary(
          byCurrency: {'CAD': 1000.0},
          largestHolding:
              LargestHolding(label: 'Big ETF', assetClass: 'equity', value: 800.0, pctOfNetWorth: 80.0),
        ),
      );
      final targetsApi = FakeTargetsApi(
        fixedTargets: [
          AllocationTarget(id: 1, assetClass: 'equity', targetPct: 60.0, isUserSet: true),
        ],
      );
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));

      expect(find.byType(AllocationDriftChart), findsOneWidget);
      expect(find.byType(AttributionList), findsOneWidget);
      expect(find.byType(RiskFlags), findsOneWidget);
      expect(find.byType(PeriodSelector), findsOneWidget);
    });

    testWidgets('tapping a period in PeriodSelector calls provider.setPeriod', (tester) async {
      final dashboardApi = FakeDashboardApi(
        fixedAttribution: [
          AttributionItem(key: 'equity', startValue: 1000, endValue: 1500, change: 500),
        ],
        fixedRisk: RiskSummary(byCurrency: {}, largestHolding: null),
      );
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());
      await provider.load();
      expect(provider.period, AnalysisPeriod.oneMonth);
      final attributionCallsBefore = dashboardApi.attributionCallCount;

      await tester.pumpWidget(buildSubject(provider));

      await tester.tap(find.text('YTD'));
      await tester.pumpAndSettle();

      expect(provider.period, AnalysisPeriod.ytd);
      expect(dashboardApi.attributionCallCount, attributionCallsBefore + 1);
    });

    // Finding 4: a failed setPeriod() previously only set `errorMessage`,
    // which nothing in build() surfaces once the screen is already
    // `loaded` — mirrors DashboardScreen's/InsightsScreen's "failure while
    // otherwise loaded shows a SnackBar" tests.
    testWidgets('a failed setPeriod() while the screen is otherwise loaded shows a SnackBar',
        (tester) async {
      final dashboardApi = FailOnSecondAttributionDashboardApi();
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());
      await provider.load();
      expect(provider.state, LoadState.loaded);

      // Mounted first (listening for the failure to come), then
      // setPeriod() is called — matching how it occurs in the real app.
      await tester.pumpWidget(buildSubject(provider));

      await tester.tap(find.text('YTD'));
      await tester.pumpAndSettle();

      expect(provider.state, LoadState.loaded);
      expect(find.text('Could not switch period'), findsOneWidget);
    });

    // Finding 7: each section needs its own header, or a lone "No
    // concerns"/flag message (or an attribution list with no visible
    // chart yet) reads with zero context about what section it's in.
    testWidgets('each of the three sections has its own header', (tester) async {
      final dashboardApi = FakeDashboardApi(
        fixedAttribution: [
          AttributionItem(key: 'equity', startValue: 1000, endValue: 1500, change: 500),
        ],
        fixedRisk: RiskSummary(byCurrency: {}, largestHolding: null),
      );
      final provider = AnalysisProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));

      expect(find.text('Allocation Drift'), findsOneWidget);
      expect(find.text('Attribution'), findsOneWidget);
      expect(find.text('Risk'), findsOneWidget);
    });
  });
}
