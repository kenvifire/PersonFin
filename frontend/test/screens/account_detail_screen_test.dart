import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:personfin/api/accounts_api.dart';
import 'package:personfin/api/api_client.dart';
import 'package:personfin/models/account.dart';
import 'package:personfin/models/snapshot.dart';
import 'package:personfin/providers/account_detail_provider.dart';
import 'package:personfin/providers/analysis_provider.dart';
import 'package:personfin/providers/dashboard_provider.dart';
import 'package:personfin/screens/account_detail_screen.dart';

import '../fakes.dart';
import '../providers/account_detail_provider_test.dart' show FakeAccountsApi;

AccountSummaryLite _account({int id = 5, int? connectionId}) => AccountSummaryLite(
      id: id,
      name: 'Brokerage',
      institution: 'Big Bank',
      accountType: 'brokerage',
      connectionId: connectionId,
    );

SnapshotOut _snapshot({DateTime? takenAt, List<HoldingOut>? holdings}) => SnapshotOut(
      id: 1,
      takenAt: takenAt ?? DateTime(2026, 11, 8),
      createdAt: DateTime(2026, 11, 8, 12),
      holdings: holdings ??
          [
            HoldingOut(
              id: 1,
              label: 'VFV',
              assetClass: 'equity',
              quantity: 10,
              value: 1000.0,
              currency: 'CAD',
              country: 'CA',
              valueUsd: 720.0,
              fxRateToUsd: 0.72,
            ),
          ],
    );

/// [dashboardProvider]/[analysisProvider] default to a fresh one each,
/// backed by [FakeDashboardApi]/[FakeTargetsApi] — `AccountDetailScreen`
/// reads both `DashboardProvider` and `AnalysisProvider` (Fix 2: reloading
/// them after a successful "Confirm no change") from the same widget tree,
/// so every test needs both available even when neither is the thing
/// under test.
({
  Widget widget,
  GoRouter router,
  DashboardProvider dashboardProvider,
  AnalysisProvider analysisProvider
}) buildSubject(
  AccountDetailProvider provider, {
  DashboardProvider? dashboardProvider,
  AnalysisProvider? analysisProvider,
}) {
  final resolvedDashboardProvider = dashboardProvider ??
      DashboardProvider(dashboardApi: FakeDashboardApi(), targetsApi: FakeTargetsApi());
  final resolvedAnalysisProvider = analysisProvider ??
      AnalysisProvider(dashboardApi: FakeDashboardApi(), targetsApi: FakeTargetsApi());
  final router = GoRouter(
    initialLocation: '/dashboard',
    routes: [
      GoRoute(path: '/dashboard', builder: (c, s) => const Scaffold(body: Text('Dashboard Screen'))),
      GoRoute(
        path: '/accounts/5',
        builder: (c, s) => MultiProvider(
          providers: [
            ChangeNotifierProvider<AccountDetailProvider>.value(value: provider),
            ChangeNotifierProvider<DashboardProvider>.value(value: resolvedDashboardProvider),
            ChangeNotifierProvider<AnalysisProvider>.value(value: resolvedAnalysisProvider),
          ],
          child: const AccountDetailScreen(),
        ),
      ),
    ],
  );
  return (
    widget: MaterialApp.router(routerConfig: router),
    router: router,
    dashboardProvider: resolvedDashboardProvider,
    analysisProvider: resolvedAnalysisProvider,
  );
}

String currentLocation(GoRouter router) =>
    router.routerDelegate.currentConfiguration.uri.toString();

/// `AccountsApiBase` whose every call hangs forever (never completes), used
/// only to pin the provider in `loading` so the spinner view can be
/// asserted without racing a real async resolution.
class _HangingAccountsApi implements AccountsApiBase {
  @override
  Future<List<AccountSummaryLite>> listAccounts() => Completer<List<AccountSummaryLite>>().future;

  @override
  Future<AccountSummaryLite> getAccount(int id) => Completer<AccountSummaryLite>().future;

  @override
  Future<void> updateAccount({
    required int id,
    String? name,
    String? institution,
    String? accountType,
  }) =>
      Completer<void>().future;

  @override
  Future<void> deleteAccount(int id) => Completer<void>().future;

  @override
  Future<List<SnapshotOut>> listSnapshots(int accountId) => Completer<List<SnapshotOut>>().future;

  @override
  Future<SnapshotOut> confirmCurrent(int id) => Completer<SnapshotOut>().future;
}

void main() {
  group('AccountDetailScreen', () {
    testWidgets('shows a spinner while loading', (tester) async {
      final provider = AccountDetailProvider(accountsApi: _HangingAccountsApi());
      // Never completes, so the screen stays in `loading`.
      // ignore: discarded_futures
      provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('shows the error message and a Retry button on load failure', (tester) async {
      final api = FakeAccountsApi(getAccountError: ApiException(404, 'Account not found'));
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      expect(find.text('Account not found'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('shows institution/type, current holdings from the latest snapshot, and history',
        (tester) async {
      final older = _snapshot(
        takenAt: DateTime(2026, 10, 1),
        holdings: [
          HoldingOut(
            id: 2,
            label: 'OLD',
            assetClass: 'equity',
            quantity: 5,
            value: 500.0,
            currency: 'USD',
            country: 'US',
            valueUsd: 500.0,
            fxRateToUsd: 1.0,
          ),
        ],
      );
      final latest = _snapshot(takenAt: DateTime(2026, 11, 8));
      final api = FakeAccountsApi(getAccountResult: _account(), listSnapshotsResult: [latest, older]);
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      expect(find.text('Big Bank · brokerage'), findsOneWidget);
      expect(find.text('VFV'), findsOneWidget);
      // Quantity shows alongside asset class/country, not just the value.
      expect(find.text('equity · CA · 10 units'), findsOneWidget);
      expect(find.text('CAD1,000'), findsOneWidget);
      // The older snapshot's holding is inside a collapsed ExpansionTile.
      expect(find.text('OLD'), findsNothing);
      expect(find.textContaining('Nov 8, 2026'), findsOneWidget);
      expect(find.text('Oct 1, 2026'), findsOneWidget);

      await tester.tap(find.text('Oct 1, 2026'));
      await tester.pumpAndSettle();
      expect(find.text('OLD'), findsOneWidget);
    });

    testWidgets('shows a message when there are no snapshots yet', (tester) async {
      final api = FakeAccountsApi(getAccountResult: _account(), listSnapshotsResult: []);
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      expect(find.textContaining('No snapshots yet'), findsOneWidget);
    });

    testWidgets('editing and saving calls rename with the new values', (tester) async {
      final api = FakeAccountsApi(getAccountResult: _account(), listSnapshotsResult: []);
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Brokerage'), 'New Name');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pumpAndSettle();

      expect(api.capturedUpdate!.name, 'New Name');
      expect(find.text('New Name'), findsWidgets); // AppBar title updated
    });

    testWidgets('Save is disabled while any field is blank', (tester) async {
      final api = FakeAccountsApi(getAccountResult: _account(), listSnapshotsResult: []);
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Brokerage'), '');
      await tester.pumpAndSettle();

      final saveButton = tester.widget<TextButton>(find.widgetWithText(TextButton, 'Save'));
      expect(saveButton.onPressed, isNull);
    });

    testWidgets('confirming delete removes the account and navigates back', (tester) async {
      final api = FakeAccountsApi(getAccountResult: _account(), listSnapshotsResult: []);
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(api.capturedDeleteId, 5);
      expect(provider.deleted, isTrue);
    });

    testWidgets('a 409 on delete shows the message and keeps the screen open', (tester) async {
      final api = FakeAccountsApi(
        getAccountResult: _account(),
        listSnapshotsResult: [_snapshot()],
        deleteAccountError: ApiException(409, 'Account has snapshot history and cannot be deleted'),
      );
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(provider.deleted, isFalse);
      expect(find.widgetWithText(SnackBar, "This account has snapshot history and can't be deleted."),
          findsOneWidget);
      expect(find.byType(AccountDetailScreen), findsOneWidget);
    });

    testWidgets('cancelling the delete dialog does nothing', (tester) async {
      final api = FakeAccountsApi(getAccountResult: _account(), listSnapshotsResult: []);
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(api.capturedDeleteId, isNull);
      expect(provider.deleted, isFalse);
    });

    testWidgets('a manual account shows a Confirm no change button; a synced account does not',
        (tester) async {
      final manualApi = FakeAccountsApi(
        getAccountResult: _account(connectionId: null),
        listSnapshotsResult: [_snapshot()],
      );
      final manualProvider = AccountDetailProvider(accountsApi: manualApi);
      await manualProvider.load(5);
      final manualSubject = buildSubject(manualProvider);
      await tester.pumpWidget(manualSubject.widget);
      manualSubject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      expect(find.text('Confirm no change'), findsOneWidget);

      final syncedApi = FakeAccountsApi(
        getAccountResult: _account(connectionId: 1),
        listSnapshotsResult: [_snapshot()],
      );
      final syncedProvider = AccountDetailProvider(accountsApi: syncedApi);
      await syncedProvider.load(5);
      final syncedSubject = buildSubject(syncedProvider);
      await tester.pumpWidget(syncedSubject.widget);
      syncedSubject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      expect(find.text('Confirm no change'), findsNothing);
    });

    // Review Focus (Fix 5): the button must not be offered when it can't
    // possibly succeed — no snapshot at all, or the latest snapshot is
    // already dated today (confirming again today is a dead end the
    // backend would reject with 409; see
    // `test_confirm_current_rejects_an_account_already_confirmed_today`).
    testWidgets(
        'Confirm no change is hidden when the latest snapshot is already dated today, and shown '
        "when it's from before today",
        (tester) async {
      final todayApi = FakeAccountsApi(
        getAccountResult: _account(connectionId: null),
        listSnapshotsResult: [_snapshot(takenAt: DateTime.now())],
      );
      final todayProvider = AccountDetailProvider(accountsApi: todayApi);
      await todayProvider.load(5);
      final todaySubject = buildSubject(todayProvider);
      await tester.pumpWidget(todaySubject.widget);
      todaySubject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      expect(find.text('Confirm no change'), findsNothing);

      final yesterdayApi = FakeAccountsApi(
        getAccountResult: _account(connectionId: null),
        listSnapshotsResult: [_snapshot(takenAt: DateTime.now().subtract(const Duration(days: 1)))],
      );
      final yesterdayProvider = AccountDetailProvider(accountsApi: yesterdayApi);
      await yesterdayProvider.load(5);
      final yesterdaySubject = buildSubject(yesterdayProvider);
      await tester.pumpWidget(yesterdaySubject.widget);
      yesterdaySubject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      expect(find.text('Confirm no change'), findsOneWidget);
    });

    testWidgets('tapping Confirm no change calls the API and reloads', (tester) async {
      final api = FakeAccountsApi(
        getAccountResult: _account(connectionId: null),
        listSnapshotsResult: [_snapshot(takenAt: DateTime(2026, 11, 8))],
      );
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      // Simulate the backend state once confirmCurrent has succeeded, so
      // the reload the tap triggers picks up the new snapshot.
      final newSnapshot = _snapshot(takenAt: DateTime(2026, 11, 29));
      api.listSnapshotsResult = [newSnapshot, _snapshot(takenAt: DateTime(2026, 11, 8))];

      await tester.tap(find.text('Confirm no change'));
      await tester.pumpAndSettle();

      expect(api.capturedConfirmCurrentId, 5);
      // The newly-confirmed snapshot (dated today) is now shown as the
      // current holdings' "As of" date — proof the screen actually
      // reloaded rather than just calling the API.
      expect(find.textContaining('Nov 29, 2026'), findsOneWidget);
    });

    // Review Focus (Fix 2): a successful "Confirm no change" creates a new
    // snapshot, which changes the account's (and the dashboard's) net
    // worth/staleness — but nothing reloaded `DashboardProvider` to
    // reflect it until some unrelated navigation happened to trigger a
    // reload. Proven here via `FakeDashboardApi.callCount`.
    testWidgets('a successful Confirm no change reloads the dashboard', (tester) async {
      final api = FakeAccountsApi(
        getAccountResult: _account(connectionId: null),
        listSnapshotsResult: [_snapshot(takenAt: DateTime(2026, 11, 8))],
      );
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);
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

      final subject = buildSubject(provider,
          dashboardProvider: dashboardProvider, analysisProvider: analysisProvider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Confirm no change'));
      await tester.pumpAndSettle();

      expect(api.capturedConfirmCurrentId, 5);
      expect(dashboardApi.callCount, 2);
      // Finding 1: AnalysisProvider must reload too.
      expect(analysisDashboardApi.trendCallCount, greaterThan(analysisTrendCallsBefore));
    });

    testWidgets('a 409 confirming no change does not reload the dashboard', (tester) async {
      final api = FakeAccountsApi(
        getAccountResult: _account(connectionId: null),
        listSnapshotsResult: [_snapshot()],
        confirmCurrentError: ApiException(409, 'Account is synced and cannot be confirmed manually'),
      );
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);
      final dashboardApi = FakeDashboardApi();
      final dashboardProvider =
          DashboardProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());
      await dashboardProvider.load();
      expect(dashboardApi.callCount, 1);

      final subject = buildSubject(provider, dashboardProvider: dashboardProvider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Confirm no change'));
      await tester.pumpAndSettle();

      expect(dashboardApi.callCount, 1);
    });

    testWidgets('a 409 confirming no change shows the message and keeps the screen open', (tester) async {
      final api = FakeAccountsApi(
        getAccountResult: _account(connectionId: null),
        listSnapshotsResult: [_snapshot()],
        confirmCurrentError: ApiException(409, 'Account is synced and cannot be confirmed manually'),
      );
      final provider = AccountDetailProvider(accountsApi: api);
      await provider.load(5);

      final subject = buildSubject(provider);
      await tester.pumpWidget(subject.widget);
      subject.router.push('/accounts/5');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Confirm no change'));
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(SnackBar, 'Account is synced and cannot be confirmed manually'),
        findsOneWidget,
      );
      expect(find.byType(AccountDetailScreen), findsOneWidget);
    });
  });
}
