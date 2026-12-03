import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:personfin/api/api_client.dart';
import 'package:personfin/api/dashboard_api.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/models/drift_flag.dart';
import 'package:personfin/providers/dashboard_provider.dart';
import 'package:personfin/screens/dashboard_screen.dart';
import 'package:personfin/services/document_picker_service.dart';
import 'package:personfin/services/image_picker_service.dart';
import 'package:personfin/widgets/account_breakdown_list.dart';
import 'package:personfin/widgets/drift_alert_banner.dart';
import 'package:personfin/widgets/group_summary_tiles.dart';
import 'package:personfin/widgets/grouped_trend_chart.dart';
import 'package:personfin/widgets/net_worth_hero.dart';
import 'package:personfin/widgets/trend_sparkline.dart';

import '../fakes.dart';

/// Fake [DashboardApiBase] whose `getTrend` result depends on the
/// requested `groupBy`, looked up from [trendsByGroupBy] — unlike
/// [FakeDashboardApi], which always returns the same fixed trend
/// regardless of `groupBy`. The two tests below switch tabs and need to
/// see a genuinely different, realistic series set per tab (per-account
/// series only under `'account'`, per-asset-class series only under
/// `'asset_class'`), so the real screen's groupBy-driven re-render is
/// actually exercised rather than coincidentally looking the same
/// everywhere.
class _GroupBySensitiveDashboardApi implements DashboardApiBase {
  final DashboardData data;
  final Map<String, GroupedTrend> trendsByGroupBy;

  _GroupBySensitiveDashboardApi({required this.data, required this.trendsByGroupBy});

  @override
  Future<DashboardData> getDashboard(String currency) async => data;

  @override
  Future<GroupedTrend> getTrend(String currency, String groupBy) async =>
      trendsByGroupBy[groupBy] ?? GroupedTrend(series: []);

  @override
  Future<List<AttributionItem>> getAttribution(
          String currency, String groupBy, DateTime startDate, DateTime endDate) =>
      throw UnimplementedError();

  @override
  Future<RiskSummary> getRisk(String currency) => throw UnimplementedError();
}

/// Wraps [DashboardScreen] in the provider it reads and a minimal GoRouter
/// so taps that call `context.go`/`context.push` (the drift banner, the
/// FAB, the import-statement button) resolve against real routes instead
/// of crashing with "no GoRouter found". The `/upload` placeholder renders
/// whatever `extra` was passed, so tests can assert the exact picked
/// file was forwarded.
({Widget widget, GoRouter router}) buildSubject(
  DashboardProvider provider, {
  ImagePickerService? imagePickerService,
  DocumentPickerService? documentPickerService,
}) {
  final router = GoRouter(
    initialLocation: '/dashboard',
    routes: [
      GoRoute(
        path: '/dashboard',
        builder: (c, s) => DashboardScreen(
          imagePickerService: imagePickerService,
          documentPickerService: documentPickerService,
        ),
      ),
      GoRoute(
        path: '/insights',
        builder: (c, s) => const Scaffold(body: Text('Insights Screen')),
      ),
      GoRoute(
        path: '/upload',
        builder: (c, s) {
          final extra = s.extra as ({List<int> bytes, String filename, String mimeType})?;
          return Scaffold(body: Text('Upload Screen: ${extra?.filename}'));
        },
      ),
      GoRoute(
        path: '/accounts/:id',
        builder: (c, s) => Scaffold(body: Text('Account Detail Screen: ${s.pathParameters['id']}')),
      ),
      GoRoute(
        path: '/connections',
        builder: (c, s) => const Scaffold(body: Text('Connections Screen')),
      ),
    ],
  );
  final widget = ChangeNotifierProvider.value(
    value: provider,
    child: MaterialApp.router(routerConfig: router),
  );
  return (widget: widget, router: router);
}

String currentLocation(GoRouter router) =>
    router.routerDelegate.currentConfiguration.uri.toString();

void main() {
  group('DashboardScreen', () {
    testWidgets('shows a spinner while state is loading', (tester) async {
      final provider = DashboardProvider(
        dashboardApi: FakeDashboardApi(),
        targetsApi: FakeTargetsApi(),
      );

      await tester.pumpWidget(buildSubject(provider).widget);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets(
        'shows the error message and a Retry button when state is error, '
        'and tapping Retry calls provider.load() again', (tester) async {
      final dashboardApi = FakeDashboardApi(
        error: ApiException(503, 'Dashboard temporarily unavailable'),
      );
      final targetsApi = FakeTargetsApi();
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider).widget);

      expect(find.text('Dashboard temporarily unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(dashboardApi.callCount, 1);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(dashboardApi.callCount, 2);
    });

    // Review Focus: zero net worth / no holdings yet must render a
    // deliberate empty state, not a zero-filled chart or blank screen.
    testWidgets(
        'shows the empty-state message when loaded with netWorth == 0 and '
        'renders no hero/sparkline/banner', (tester) async {
      final dashboardApi = FakeDashboardApi(
        fixedData: DashboardData(
          netWorth: 0,
          currency: 'CAD',
          byAssetClass: {},
          byCountry: {},
          accounts: [],
          trend: [],
        ),
      );
      final targetsApi = FakeTargetsApi(fixedDrift: []);
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider).widget);

      expect(
        find.text('No accounts yet — add your first screenshot or PDF statement below'),
        findsOneWidget,
      );
      expect(find.byType(NetWorthHero), findsNothing);
      expect(find.byType(TrendSparkline), findsNothing);
      expect(find.byType(DriftAlertBanner), findsNothing);
    });

    testWidgets(
        'shows the formatted net worth, account list with relative staleness, and '
        'no drift banner when drift is empty', (tester) async {
      final checkingAsOf = DateTime(2026, 1, 5);
      final dashboardData = DashboardData(
        netWorth: 1234.56,
        currency: 'CAD',
        byAssetClass: {'Equity': 1000.0, 'Cash': 234.56},
        byCountry: {'Canada': 1234.56},
        accounts: [
          AccountSummary(
            accountId: 1,
            name: 'Checking',
            asOf: checkingAsOf,
            value: 1000.0,
          ),
          AccountSummary(accountId: 2, name: 'Savings', asOf: null, value: 234.56),
        ],
        trend: [
          TrendPoint(takenAt: DateTime(2026, 1, 1), netWorth: 1200.0),
          TrendPoint(takenAt: DateTime(2026, 1, 5), netWorth: 1234.56),
        ],
      );
      final dashboardApi = FakeDashboardApi(fixedData: dashboardData);
      final targetsApi = FakeTargetsApi(fixedDrift: []);
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider).widget);

      final expectedNetWorth = NumberFormat.currency(name: 'CAD').format(1234.56);
      expect(find.text(expectedNetWorth), findsOneWidget);
      expect(find.text('Checking'), findsOneWidget);
      expect(find.text('Savings'), findsOneWidget);
      expect(find.text(relativeStaleness(checkingAsOf, DateTime.now())), findsOneWidget);
      expect(find.text('no data yet'), findsOneWidget);
      expect(find.byType(DriftAlertBanner), findsNothing);
    });

    testWidgets('tapping an account in the breakdown list navigates to its detail screen',
        (tester) async {
      final dashboardData = DashboardData(
        netWorth: 1000.0,
        currency: 'CAD',
        byAssetClass: {},
        byCountry: {},
        accounts: [AccountSummary(accountId: 7, name: 'Checking', asOf: null, value: 1000.0)],
        trend: [],
      );
      final dashboardApi = FakeDashboardApi(fixedData: dashboardData);
      final targetsApi = FakeTargetsApi(fixedDrift: []);
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);

      await tester.tap(find.text('Checking'));
      await tester.pumpAndSettle();

      expect(find.text('Account Detail Screen: 7'), findsOneWidget);
    });

    testWidgets('tapping the Connections app-bar icon navigates to /connections', (tester) async {
      final provider =
          DashboardProvider(dashboardApi: FakeDashboardApi(), targetsApi: FakeTargetsApi());
      await provider.load();

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);

      await tester.tap(find.byTooltip('Connections'));
      await tester.pumpAndSettle();

      // `push()` creates an `ImperativeRouteMatch`, which `currentLocation`
      // (RouteMatchList.uri) deliberately excludes — same reason the
      // account-detail-navigation test above only asserts on the
      // destination's content, not the location string.
      expect(find.text('Connections Screen'), findsOneWidget);
    });

    testWidgets(
        'shows the drift banner when drift is non-empty, and tapping it '
        'navigates toward /insights', (tester) async {
      final dashboardApi = FakeDashboardApi();
      final targetsApi = FakeTargetsApi(
        fixedDrift: [
          DriftFlag(assetClass: 'Equity', targetPct: 60.0, actualPct: 65.0, deltaPct: 5.0),
        ],
      );
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);

      expect(find.byType(DriftAlertBanner), findsOneWidget);
      expect(find.text('Equity is 5% above target'), findsOneWidget);

      await tester.tap(find.byType(DriftAlertBanner));
      await tester.pumpAndSettle();

      expect(currentLocation(subject.router), '/insights');
      expect(find.text('Insights Screen'), findsOneWidget);
    });

    testWidgets('tapping the currency switcher and selecting a new currency calls '
        'provider.setCurrency', (tester) async {
      final dashboardApi = FakeDashboardApi();
      final targetsApi = FakeTargetsApi();
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();
      expect(provider.currency, 'CAD');

      await tester.pumpWidget(buildSubject(provider).widget);

      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('USD').last);
      await tester.pumpAndSettle();

      expect(provider.currency, 'USD');
      expect(dashboardApi.lastRequestedCurrency, 'USD');
      expect(targetsApi.lastRequestedCurrency, 'USD');
    });

    // The picker must run directly from the FAB's onPressed — not from a
    // screen reached via navigation — so the platform's file/camera dialog
    // is invoked within the original tap's user-gesture context. Calling it
    // one hop later (e.g. from the pushed /upload screen's initState, as a
    // previous version of this flow did) means the browser's synthetic
    // `element.click()` for that dialog can be silently ignored (seen in
    // production on iOS Chrome/Safari: no dialog ever opens, and the
    // picker's returned future then never resolves), leaving the app stuck
    // on a spinner forever.
    testWidgets('tapping the camera FAB picks an image and navigates to /upload with it',
        (tester) async {
      final dashboardApi = FakeDashboardApi();
      final targetsApi = FakeTargetsApi();
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();
      final imagePickerService = FakeImagePickerService(
        result: (bytes: [1, 2, 3], filename: 'shot.png', mimeType: 'image/png'),
      );

      final subject = buildSubject(provider, imagePickerService: imagePickerService);
      await tester.pumpWidget(subject.widget);

      await tester.tap(find.byIcon(Icons.camera_alt));
      await tester.pumpAndSettle();

      expect(imagePickerService.callCount, 1);
      // Not currentLocation(subject.router): go_router's currentConfiguration.uri
      // reflects the base route, not a pushed one — the rendered content is the
      // reliable signal that the push (with the picked image) landed.
      expect(find.text('Upload Screen: shot.png'), findsOneWidget);
    });

    testWidgets(
        'tapping the camera FAB when the picker returns null (the user cancelled) stays on '
        '/dashboard', (tester) async {
      final dashboardApi = FakeDashboardApi();
      final targetsApi = FakeTargetsApi();
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();
      final imagePickerService = FakeImagePickerService(result: null);

      final subject = buildSubject(provider, imagePickerService: imagePickerService);
      await tester.pumpWidget(subject.widget);

      await tester.tap(find.byIcon(Icons.camera_alt));
      await tester.pumpAndSettle();

      expect(imagePickerService.callCount, 1);
      expect(currentLocation(subject.router), '/dashboard');
    });

    testWidgets('tapping import-statement picks a PDF and navigates to /upload with it',
        (tester) async {
      final dashboardApi = FakeDashboardApi();
      final targetsApi = FakeTargetsApi();
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();
      final documentPickerService = FakeDocumentPickerService(
        result: (bytes: [1, 2, 3], filename: 'statement.pdf', mimeType: 'application/pdf'),
      );

      final subject = buildSubject(provider, documentPickerService: documentPickerService);
      await tester.pumpWidget(subject.widget);

      await tester.tap(find.byIcon(Icons.upload_file));
      await tester.pumpAndSettle();

      expect(documentPickerService.callCount, 1);
      expect(find.text('Upload Screen: statement.pdf'), findsOneWidget);
    });

    testWidgets(
        'tapping import-statement when the picker returns null (the user cancelled) stays on '
        '/dashboard', (tester) async {
      final dashboardApi = FakeDashboardApi();
      final targetsApi = FakeTargetsApi();
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();
      final documentPickerService = FakeDocumentPickerService(result: null);

      final subject = buildSubject(provider, documentPickerService: documentPickerService);
      await tester.pumpWidget(subject.widget);

      await tester.tap(find.byIcon(Icons.upload_file));
      await tester.pumpAndSettle();

      expect(documentPickerService.callCount, 1);
      expect(currentLocation(subject.router), '/dashboard');
    });

    testWidgets('shows the group-by segmented control and redraws the chart on change',
        (tester) async {
      final dashboardApi = FakeDashboardApi();
      final targetsApi = FakeTargetsApi(fixedDrift: []);
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider).widget);

      expect(find.text('Total'), findsOneWidget);
      expect(find.text('By Account'), findsOneWidget);
      expect(find.text('By Asset Class'), findsOneWidget);
      expect(find.text('By Currency'), findsOneWidget);

      await tester.tap(find.text('By Asset Class'));
      await tester.pumpAndSettle();

      expect(dashboardApi.lastRequestedGroupBy, 'asset_class');
    });

    testWidgets('account filter chips are shown only in By Account mode', (tester) async {
      final dashboardData = DashboardData(
        netWorth: 1000.0, currency: 'CAD', byAssetClass: {}, byCountry: {},
        accounts: [AccountSummary(accountId: 1, name: 'Checking', asOf: null, value: 1000.0)],
        trend: [],
      );
      final dashboardApi = FakeDashboardApi(fixedData: dashboardData);
      final targetsApi = FakeTargetsApi(fixedDrift: []);
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider).widget);
      expect(find.text('All accounts'), findsNothing);

      await tester.tap(find.text('By Account'));
      await tester.pumpAndSettle();

      expect(find.text('All accounts'), findsOneWidget);
      expect(find.text('Checking'), findsWidgets);
    });

    // Review Focus (Finding 1): the account filter chips toggled
    // `selectedAccountIds` but nothing read it — the chart always showed
    // every series regardless of which chips were selected.
    testWidgets(
        'selecting an account chip filters the chart to that account\'s series by name, and '
        'selecting All accounts restores every series', (tester) async {
      final dashboardData = DashboardData(
        netWorth: 1000.0,
        currency: 'CAD',
        byAssetClass: {},
        byCountry: {},
        accounts: [
          AccountSummary(accountId: 1, name: 'Bank', asOf: null, value: 600.0),
          AccountSummary(accountId: 2, name: 'Broker', asOf: null, value: 400.0),
        ],
        trend: [],
      );
      final groupedTrend = GroupedTrend(series: [
        TrendSeries(key: 'Bank', points: [
          TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 600.0),
        ]),
        TrendSeries(key: 'Broker', points: [
          TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 400.0),
        ]),
      ]);
      final dashboardApi = FakeDashboardApi(fixedData: dashboardData, fixedTrend: groupedTrend);
      final targetsApi = FakeTargetsApi(fixedDrift: []);
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();
      await provider.setGroupBy('account');

      await tester.pumpWidget(buildSubject(provider).widget);
      await tester.pumpAndSettle();

      // Before selecting any chip ("All accounts" is selected by
      // default): both series render.
      expect(
        tester.widget<GroupedTrendChart>(find.byType(GroupedTrendChart)).series.map((s) => s.key),
        containsAll(['Bank', 'Broker']),
      );

      // Deselect "All accounts" by selecting "Broker" instead.
      await tester.tap(find.widgetWithText(FilterChip, 'Broker'));
      await tester.pumpAndSettle();

      final filtered =
          tester.widget<GroupedTrendChart>(find.byType(GroupedTrendChart)).series;
      expect(filtered.map((s) => s.key), ['Broker']);

      // Re-selecting "All accounts" clears the filter and restores both.
      await tester.tap(find.widgetWithText(FilterChip, 'All accounts'));
      await tester.pumpAndSettle();

      final restored =
          tester.widget<GroupedTrendChart>(find.byType(GroupedTrendChart)).series;
      expect(restored.map((s) => s.key), containsAll(['Bank', 'Broker']));
      expect(restored, hasLength(2));
    });

    // Review Focus (Finding 2): a trend-fetch failure must be surfaced,
    // not silently swallowed — the dashboard stays loaded (so the rest of
    // the screen keeps working) and the failure shows as a SnackBar.
    testWidgets(
        'a trend-fetch failure while the dashboard is otherwise loaded shows a SnackBar',
        (tester) async {
      final dashboardApi = FakeDashboardApi(
        trendError: ApiException(500, 'Trend temporarily unavailable'),
      );
      final targetsApi = FakeTargetsApi(fixedDrift: []);
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);

      // Mounted first (listening for the failure to come), then load() is
      // called — so the trend failure happens after the screen is already
      // listening, matching how it occurs in the real app.
      await tester.pumpWidget(buildSubject(provider).widget);
      await provider.load();
      await tester.pumpAndSettle();

      expect(provider.state, LoadState.loaded);
      expect(find.text('Trend temporarily unavailable'), findsOneWidget);
    });

    testWidgets('stat tiles are hidden on the Total tab but shown on By Account',
        (tester) async {
      final dashboardData = DashboardData(
        netWorth: 1000.0,
        currency: 'CAD',
        byAssetClass: {'Equity': 400.0, 'Cash': 600.0},
        byCountry: {'Canada': 1000.0},
        accounts: [
          AccountSummary(accountId: 1, name: 'Bank', asOf: null, value: 600.0),
          AccountSummary(accountId: 2, name: 'Broker', asOf: null, value: 400.0),
        ],
        trend: [TrendPoint(takenAt: DateTime(2026, 1, 1), netWorth: 1000.0)],
      );
      final dashboardApi = _GroupBySensitiveDashboardApi(
        data: dashboardData,
        trendsByGroupBy: {
          'none': GroupedTrend(series: [
            TrendSeries(key: 'Total', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 1000.0),
            ]),
          ]),
          'account': GroupedTrend(series: [
            TrendSeries(key: 'Bank', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 600.0),
            ]),
            TrendSeries(key: 'Broker', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 400.0),
            ]),
          ]),
        },
      );
      final targetsApi = FakeTargetsApi(fixedDrift: []);
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider).widget);
      await tester.pumpAndSettle();

      // Total tab: the screen omits GroupSummaryTiles entirely while
      // groupBy == 'none' (one series there would just duplicate the
      // net-worth hero), so it must not be in the tree at all — not just
      // present-but-empty.
      expect(find.byType(GroupSummaryTiles), findsNothing);

      await tester.tap(find.text('By Account'));
      await tester.pumpAndSettle();

      expect(find.byType(GroupSummaryTiles), findsOneWidget);
      // Scoped to GroupSummaryTiles: both account names also appear in the
      // always-visible account breakdown list further down the screen.
      expect(
        find.descendant(of: find.byType(GroupSummaryTiles), matching: find.text('Bank')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(GroupSummaryTiles), matching: find.text('Broker')),
        findsOneWidget,
      );
    });

    // Review Focus (Task 4): nothing previously tested the
    // `key: ValueKey(provider.groupBy)` fix on GroupedTrendChart end to
    // end — only the chart widget in isolation. This drives the real
    // DashboardScreen through two tab switches and checks the rendered
    // LineChart's bar count directly, so it would fail if the key were
    // removed (or keyed on the wrong field): without it, the
    // `_GroupedTrendChartState` (and its `_hiddenKeys`) would survive the
    // trip through "By Asset Class" and back, leaving "Bank" hidden.
    testWidgets(
        'hiding a series in the legend under one tab does not carry over after switching tabs',
        (tester) async {
      final dashboardData = DashboardData(
        netWorth: 1000.0,
        currency: 'CAD',
        byAssetClass: {'Equity': 400.0, 'Cash': 600.0},
        byCountry: {'Canada': 1000.0},
        accounts: [
          AccountSummary(accountId: 1, name: 'Bank', asOf: null, value: 600.0),
          AccountSummary(accountId: 2, name: 'Broker', asOf: null, value: 400.0),
        ],
        trend: [TrendPoint(takenAt: DateTime(2026, 1, 1), netWorth: 1000.0)],
      );
      final dashboardApi = _GroupBySensitiveDashboardApi(
        data: dashboardData,
        trendsByGroupBy: {
          'none': GroupedTrend(series: [
            TrendSeries(key: 'Total', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 1000.0),
            ]),
          ]),
          'account': GroupedTrend(series: [
            TrendSeries(key: 'Bank', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 600.0),
            ]),
            TrendSeries(key: 'Broker', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 400.0),
            ]),
          ]),
          'asset_class': GroupedTrend(series: [
            TrendSeries(key: 'Equity', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 400.0),
            ]),
            TrendSeries(key: 'Cash', points: [
              TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 600.0),
            ]),
          ]),
        },
      );
      final targetsApi = FakeTargetsApi(fixedDrift: []);
      final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider).widget);
      await tester.pumpAndSettle();

      await tester.tap(find.text('By Account'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<LineChart>(find.byType(LineChart)).data.lineBarsData,
        hasLength(2),
      );

      // Hide "Bank" via its legend entry. Scoped to GroupedTrendChart
      // since "Bank" also appears in the stat tiles and the account
      // breakdown list.
      await tester.tap(
        find.descendant(of: find.byType(GroupedTrendChart), matching: find.text('Bank')),
      );
      await tester.pump();

      expect(
        tester.widget<LineChart>(find.byType(LineChart)).data.lineBarsData,
        hasLength(1),
      );

      await tester.tap(find.text('By Asset Class'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('By Account'));
      await tester.pumpAndSettle();

      // Back on "By Account": "Bank" must be visible again — the legend
      // hide from before the detour must not have survived the round
      // trip.
      expect(
        tester.widget<LineChart>(find.byType(LineChart)).data.lineBarsData,
        hasLength(2),
      );
    });
  });
}
