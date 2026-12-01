import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:personfin/api/api_client.dart';
import 'package:personfin/models/connection.dart';
import 'package:personfin/providers/analysis_provider.dart';
import 'package:personfin/providers/connections_provider.dart';
import 'package:personfin/providers/dashboard_provider.dart';
import 'package:personfin/screens/connections_screen.dart';

import '../fakes.dart';

/// [dashboardProvider]/[analysisProvider] default to a fresh one each,
/// backed by [FakeDashboardApi]/[FakeTargetsApi] — `ConnectionsScreen`
/// reads both `DashboardProvider` and `AnalysisProvider` (Fix 2: reloading
/// them after a successful sync/link) from the same widget tree, so every
/// test needs both available even when neither is the thing under test.
Widget buildSubject(
  ConnectionsProvider provider, {
  DashboardProvider? dashboardProvider,
  AnalysisProvider? analysisProvider,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ConnectionsProvider>.value(value: provider),
      ChangeNotifierProvider<DashboardProvider>.value(
        value: dashboardProvider ??
            DashboardProvider(dashboardApi: FakeDashboardApi(), targetsApi: FakeTargetsApi()),
      ),
      ChangeNotifierProvider<AnalysisProvider>.value(
        value: analysisProvider ??
            AnalysisProvider(dashboardApi: FakeDashboardApi(), targetsApi: FakeTargetsApi()),
      ),
    ],
    child: const MaterialApp(home: ConnectionsScreen()),
  );
}

void main() {
  group('ConnectionsScreen', () {
    testWidgets('shows each connection with its staleness/error', (tester) async {
      final api = FakeConnectionsApi(fixedConnections: [
        Connection(
          id: 1,
          provider: 'simplefin',
          createdAt: DateTime(2026, 10, 1),
          lastSyncedAt: DateTime(2026, 11, 1),
          lastSyncError: null,
        ),
        Connection(
          id: 2,
          provider: 'simplefin',
          createdAt: DateTime(2026, 10, 15),
          lastSyncedAt: null,
          lastSyncError: 'Invalid token',
        ),
      ]);
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      expect(find.textContaining('2026-11-01'), findsOneWidget);
      expect(find.textContaining('Invalid token'), findsOneWidget);
      expect(find.text('Sync now'), findsNWidgets(2));
    });

    testWidgets('shows a spinner while connections are loading', (tester) async {
      final provider = ConnectionsProvider(connectionsApi: FakeConnectionsApi());

      await tester.pumpWidget(buildSubject(provider));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    // Review Focus (Fix 9): `_onProviderChanged` must only clear
    // `errorMessage` for a background-fetch-style notification (state
    // already `loaded`), not for a failed `load()` itself (state
    // `error`) — otherwise the full-screen error view falls back to the
    // generic "Something went wrong" instead of the real message.
    // Exercised here via Retry, which calls `load()` again while the
    // screen's listener is live (the very first `load()` finishes before
    // the listener is attached in `initState`, so it alone wouldn't catch
    // a missing guard).
    testWidgets('a failed load (even on retry) shows the real error, not "Something went wrong"',
        (tester) async {
      final api = FakeConnectionsApi(listError: ApiException(503, 'Connections unavailable'));
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      expect(find.text('Connections unavailable'), findsOneWidget);
      expect(find.text('Something went wrong'), findsNothing);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Connections unavailable'), findsOneWidget);
      expect(find.text('Something went wrong'), findsNothing);
    });

    testWidgets('shows an empty state and Connect a bank button when there are no connections',
        (tester) async {
      final provider = ConnectionsProvider(connectionsApi: FakeConnectionsApi(fixedConnections: []));
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      expect(find.textContaining('No bank connections'), findsOneWidget);
      expect(find.text('Connect a bank'), findsOneWidget);
    });

    testWidgets(
        'tapping Connect a bank, entering a setup token, and confirming creates the linked '
        'accounts', (tester) async {
      final api = FakeConnectionsApi(
        fixedConnections: [],
        fixedCreateResult: (
          connectionId: 7,
          accounts: [
            DiscoveredAccount(externalAccountId: 'ext-1', name: 'Checking', currency: 'CAD', balance: 1234.56),
          ],
        ),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();
      final analysisDashboardApi = FakeDashboardApi();
      final analysisProvider =
          AnalysisProvider(dashboardApi: analysisDashboardApi, targetsApi: FakeTargetsApi());
      await analysisProvider.load();
      final analysisTrendCallsBefore = analysisDashboardApi.trendCallCount;

      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(buildSubject(provider, analysisProvider: analysisProvider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connect a bank'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Setup token'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Setup token'), 'setup-token-abc');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(api.lastSetupToken, 'setup-token-abc');
      expect(find.textContaining('Checking'), findsWidgets);

      await tester.enterText(find.widgetWithText(TextField, 'Institution'), 'Big Bank');
      await tester.enterText(find.widgetWithText(TextField, 'Country'), 'CA');
      await tester.enterText(find.widgetWithText(TextField, 'Account type'), 'checking');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(api.lastLinkConnectionId, 7);
      expect(api.lastSelections, hasLength(1));
      expect(api.lastSelections!.first.externalAccountId, 'ext-1');
      expect(api.lastSelections!.first.institution, 'Big Bank');
      expect(api.lastSelections!.first.country, 'CA');
      expect(api.lastSelections!.first.accountType, 'checking');
      // Back on the (now reloaded) connections list.
      expect(provider.connectState, ConnectFlowState.idle);
      expect(find.text('Connect a bank'), findsOneWidget);
      // Finding 1: AnalysisProvider must reload too.
      expect(analysisDashboardApi.trendCallCount, greaterThan(analysisTrendCallsBefore));
    });

    // Review Focus (Fix 4): SimpleFIN reports liability balances (credit
    // cards, lines of credit) as negative, which the backend doesn't
    // support linking yet. The discovered-accounts form must warn about
    // this and disable selecting it, rather than letting the user pick
    // it and hit a confusing failure on Confirm.
    testWidgets('a discovered account with a negative balance is shown disabled with a warning',
        (tester) async {
      final api = FakeConnectionsApi(
        fixedConnections: [],
        fixedCreateResult: (
          connectionId: 7,
          accounts: [
            DiscoveredAccount(externalAccountId: 'ext-1', name: 'Checking', currency: 'CAD', balance: 1234.56),
            DiscoveredAccount(externalAccountId: 'ext-2', name: 'Visa Card', currency: 'CAD', balance: -500.0),
          ],
        ),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();

      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connect a bank'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Setup token'), 'setup-token-abc');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Not supported yet'), findsOneWidget);
      final checkbox = tester.widget<CheckboxListTile>(
        find.ancestor(of: find.textContaining('Visa Card'), matching: find.byType(CheckboxListTile)),
      );
      expect(checkbox.value, isFalse);
      expect(checkbox.onChanged, isNull);

      // Only the supported (positive-balance) account is pre-selected and
      // editable.
      expect(find.widgetWithText(TextField, 'Account name'), findsOneWidget);
    });

    testWidgets('tapping Cancel during the setup-token step returns to the connections list',
        (tester) async {
      final provider =
          ConnectionsProvider(connectionsApi: FakeConnectionsApi(fixedConnections: []));
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connect a bank'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Setup token'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Setup token'), findsNothing);
      expect(find.text('Connect a bank'), findsOneWidget);
    });

    testWidgets('a failed setup token shows the error with a way back', (tester) async {
      final api = FakeConnectionsApi(
        fixedConnections: [],
        createError: ApiException(422, 'Invalid setup token'),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connect a bank'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Setup token'), 'bad-token');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Invalid setup token'), findsOneWidget);

      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Setup token'), findsOneWidget);
    });

    testWidgets('tapping sync now calls syncNow and shows the updated status', (tester) async {
      final api = FakeConnectionsApi(
        fixedConnections: [
          Connection(
            id: 1,
            provider: 'simplefin',
            createdAt: DateTime(2026, 10, 1),
            lastSyncedAt: null,
            lastSyncError: 'Invalid token',
          ),
        ],
        fixedSyncResult:
            ConnectionSyncResult(lastSyncedAt: DateTime(2026, 11, 29), lastSyncError: null),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();
      expect(find.textContaining('Invalid token'), findsOneWidget);

      await tester.tap(find.text('Sync now'));
      await tester.pumpAndSettle();

      expect(api.lastSyncedConnectionId, 1);
      expect(find.textContaining('Invalid token'), findsNothing);
      expect(find.textContaining('2026-11-29'), findsOneWidget);
    });

    // Review Focus (Fix 2): neither `syncNow` nor `confirmLink` reloaded
    // `DashboardProvider` on success, so the dashboard's net worth never
    // reflected a sync's or a link's new data until some unrelated
    // navigation happened to trigger a reload. Proven here for `syncNow`
    // (and its negative: a failed sync run must NOT reload, since nothing
    // new was created for the dashboard to show).
    testWidgets('a successful sync now reloads the dashboard', (tester) async {
      final api = FakeConnectionsApi(
        fixedConnections: [
          Connection(
            id: 1,
            provider: 'simplefin',
            createdAt: DateTime(2026, 10, 1),
            lastSyncedAt: null,
            lastSyncError: null,
          ),
        ],
        fixedSyncResult:
            ConnectionSyncResult(lastSyncedAt: DateTime(2026, 11, 29), lastSyncError: null),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();
      final dashboardApi = FakeDashboardApi();
      final dashboardProvider =
          DashboardProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());
      await dashboardProvider.load();
      expect(dashboardApi.callCount, 1);
      final analysisDashboardApi = FakeDashboardApi();
      final analysisProvider =
          AnalysisProvider(dashboardApi: analysisDashboardApi, targetsApi: FakeTargetsApi());
      await analysisProvider.load();
      final analysisTrendCallsBefore = analysisDashboardApi.trendCallCount;

      await tester.pumpWidget(buildSubject(provider,
          dashboardProvider: dashboardProvider, analysisProvider: analysisProvider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sync now'));
      await tester.pumpAndSettle();

      expect(dashboardApi.callCount, 2);
      // Finding 1: AnalysisProvider must reload too.
      expect(analysisDashboardApi.trendCallCount, greaterThan(analysisTrendCallsBefore));
    });

    testWidgets('a failed sync run (last_sync_error set) does not reload the dashboard',
        (tester) async {
      final api = FakeConnectionsApi(
        fixedConnections: [
          Connection(
            id: 1,
            provider: 'simplefin',
            createdAt: DateTime(2026, 10, 1),
            lastSyncedAt: null,
            lastSyncError: null,
          ),
        ],
        fixedSyncResult: ConnectionSyncResult(lastSyncedAt: null, lastSyncError: 'Provider down'),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();
      final dashboardApi = FakeDashboardApi();
      final dashboardProvider =
          DashboardProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());
      await dashboardProvider.load();
      expect(dashboardApi.callCount, 1);

      await tester.pumpWidget(buildSubject(provider, dashboardProvider: dashboardProvider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sync now'));
      await tester.pumpAndSettle();

      expect(dashboardApi.callCount, 1);
    });
  });
}
