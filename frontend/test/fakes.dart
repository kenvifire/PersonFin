// Shared hand-written fakes for `DashboardApiBase`/`TargetsApiBase`/
// `InsightsApiBase`/`TodosApiBase`/`ConnectionsApiBase`/`GoogleAuthService`/
// `ImagePickerService`/`DocumentPickerService`, used by the provider tests
// and the screen tests across tasks.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:personfin/api/connections_api.dart';
import 'package:personfin/api/dashboard_api.dart';
import 'package:personfin/api/insights_api.dart';
import 'package:personfin/api/targets_api.dart';
import 'package:personfin/api/todos_api.dart';
import 'package:personfin/auth/google_auth_service.dart';
import 'package:personfin/models/allocation_target.dart';
import 'package:personfin/models/connection.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/models/drift_flag.dart';
import 'package:personfin/models/insights.dart';
import 'package:personfin/models/projection.dart';
import 'package:personfin/models/todo.dart';
import 'package:personfin/services/document_picker_service.dart';
import 'package:personfin/services/image_picker_service.dart';

/// Hand-written fake for [ImagePickerService]. Returns [result] (`null`
/// simulates the user cancelling the picker) and counts calls so tests can
/// assert the real upload flow was/wasn't kicked off.
class FakeImagePickerService implements ImagePickerService {
  final ({List<int> bytes, String filename, String mimeType})? result;
  int callCount = 0;

  FakeImagePickerService({this.result});

  @override
  Future<({List<int> bytes, String filename, String mimeType})?> pickImage() async {
    callCount++;
    return result;
  }
}

/// Hand-written fake for [DocumentPickerService]. Same shape as
/// [FakeImagePickerService].
class FakeDocumentPickerService implements DocumentPickerService {
  final ({List<int> bytes, String filename, String mimeType})? result;
  int callCount = 0;

  FakeDocumentPickerService({this.result});

  @override
  Future<({List<int> bytes, String filename, String mimeType})?> pickDocument() async {
    callCount++;
    return result;
  }
}

DashboardData dashboardFor(String currency) => DashboardData(
      netWorth: 1000.0,
      currency: currency,
      byAssetClass: {'Equity': 1000.0},
      byCountry: {'CA': 1000.0},
      accounts: [],
      trend: [],
    );

List<DriftFlag> driftFor(String currency) => [
      DriftFlag(assetClass: 'Equity', targetPct: 60.0, actualPct: 65.0, deltaPct: 5.0),
    ];

List<AttributionItem> attributionFor() => [
      AttributionItem(key: 'equity', startValue: 1000.0, endValue: 1200.0, change: 200.0),
    ];

RiskSummary riskFor() => RiskSummary(
      byCurrency: {'CAD': 1000.0},
      largestHolding:
          LargestHolding(label: 'Big ETF', assetClass: 'Equity', value: 800.0, pctOfNetWorth: 80.0),
    );

class FakeDashboardApi implements DashboardApiBase {
  final DashboardData? fixedData;
  final Object? error;
  final GroupedTrend? fixedTrend;
  final Object? trendError;

  /// Per-`groupBy` trend responses, keyed by the `groupBy` argument. Takes
  /// precedence over [fixedTrend] when the requested `groupBy` has an
  /// entry — lets a test give different series for e.g. `'asset_class'`
  /// and `'none'` in the same fake, which `AnalysisProvider.load()` needs
  /// (it calls `getTrend` with both).
  final Map<String, GroupedTrend>? fixedTrendByGroup;
  final List<AttributionItem>? fixedAttribution;
  final Object? attributionError;
  final RiskSummary? fixedRisk;
  final Object? riskError;
  String? lastRequestedCurrency;
  String? lastRequestedGroupBy;
  String? lastAttributionGroupBy;
  DateTime? lastAttributionStartDate;
  DateTime? lastAttributionEndDate;
  int callCount = 0;
  int trendCallCount = 0;
  int attributionCallCount = 0;
  int riskCallCount = 0;

  FakeDashboardApi({
    this.fixedData,
    this.error,
    this.fixedTrend,
    this.trendError,
    this.fixedTrendByGroup,
    this.fixedAttribution,
    this.attributionError,
    this.fixedRisk,
    this.riskError,
  });

  @override
  Future<DashboardData> getDashboard(String currency) async {
    lastRequestedCurrency = currency;
    callCount++;
    if (error != null) {
      throw error!;
    }
    return fixedData ?? dashboardFor(currency);
  }

  @override
  Future<GroupedTrend> getTrend(String currency, String groupBy) async {
    lastRequestedCurrency = currency;
    lastRequestedGroupBy = groupBy;
    trendCallCount++;
    if (trendError != null) {
      throw trendError!;
    }
    final byGroup = fixedTrendByGroup;
    if (byGroup != null && byGroup.containsKey(groupBy)) {
      return byGroup[groupBy]!;
    }
    return fixedTrend ??
        GroupedTrend(series: [
          TrendSeries(key: 'equity', points: [
            TrendSeriesPoint(takenAt: DateTime(2026, 10, 1), value: 500.0),
          ]),
        ]);
  }

  @override
  Future<List<AttributionItem>> getAttribution(
      String currency, String groupBy, DateTime startDate, DateTime endDate) async {
    lastRequestedCurrency = currency;
    lastAttributionGroupBy = groupBy;
    lastAttributionStartDate = startDate;
    lastAttributionEndDate = endDate;
    attributionCallCount++;
    if (attributionError != null) {
      throw attributionError!;
    }
    return fixedAttribution ?? attributionFor();
  }

  @override
  Future<RiskSummary> getRisk(String currency) async {
    lastRequestedCurrency = currency;
    riskCallCount++;
    if (riskError != null) {
      throw riskError!;
    }
    return fixedRisk ?? riskFor();
  }
}

/// [DashboardApiBase] whose `getRisk` waits on [gate] before returning, so a
/// test can interleave another call (e.g. a reset) while an
/// `AnalysisProvider.load()` is in flight. `getTrend`/`getAttribution`
/// resolve immediately with fixed data so `load()`'s `Future.wait` only
/// blocks on `getRisk` — mirrors `GatedDashboardApi`.
class GatedAnalysisDashboardApi implements DashboardApiBase {
  final gate = Completer<void>();

  @override
  Future<DashboardData> getDashboard(String currency) async => dashboardFor(currency);

  @override
  Future<GroupedTrend> getTrend(String currency, String groupBy) async => GroupedTrend(series: []);

  @override
  Future<List<AttributionItem>> getAttribution(
          String currency, String groupBy, DateTime startDate, DateTime endDate) async =>
      [];

  @override
  Future<RiskSummary> getRisk(String currency) async {
    await gate.future;
    return RiskSummary(byCurrency: {}, largestHolding: null);
  }
}

/// [DashboardApiBase] whose `getAttribution` gates only its *first* call on
/// [gate] before returning; every later call resolves immediately. Lets a
/// test simulate two rapid `AnalysisProvider.setPeriod` calls resolving out
/// of request order — mirrors `GatedTrendDashboardApi`'s "only the first
/// call gates" semantics exactly, for the same reason (see its doc
/// comment). Each response's single item's `key` encodes which call (by
/// issue order, not arrival order) produced it, so a test can tell which
/// call's result ended up written to the provider.
class GatedAttributionDashboardApi implements DashboardApiBase {
  final gate = Completer<void>();
  int _getAttributionCallCount = 0;

  @override
  Future<DashboardData> getDashboard(String currency) async => dashboardFor(currency);

  @override
  Future<GroupedTrend> getTrend(String currency, String groupBy) async => GroupedTrend(series: []);

  @override
  Future<List<AttributionItem>> getAttribution(
      String currency, String groupBy, DateTime startDate, DateTime endDate) async {
    final callNumber = ++_getAttributionCallCount;
    if (callNumber == 1) {
      await gate.future;
    }
    return [AttributionItem(key: 'call-$callNumber', startValue: 0, endValue: 0, change: 0)];
  }

  @override
  Future<RiskSummary> getRisk(String currency) async =>
      RiskSummary(byCurrency: {}, largestHolding: null);
}

/// [DashboardApiBase] whose `getAttribution` gates only its *first* call
/// (simulating a `setPeriod()` fetch) on [gate]; every later call (e.g.
/// `load()`'s own `getAttribution`) resolves immediately with distinct
/// data. Lets a test simulate `load()` starting and finishing while an
/// earlier `setPeriod()` fetch is still in flight, then letting that
/// stale response land late, to confirm it does not overwrite what
/// `load()` wrote.
class GatedPeriodVsLoadDashboardApi implements DashboardApiBase {
  final gate = Completer<void>();
  int _getAttributionCallCount = 0;

  @override
  Future<DashboardData> getDashboard(String currency) async => dashboardFor(currency);

  @override
  Future<GroupedTrend> getTrend(String currency, String groupBy) async => GroupedTrend(series: []);

  @override
  Future<List<AttributionItem>> getAttribution(
      String currency, String groupBy, DateTime startDate, DateTime endDate) async {
    final callNumber = ++_getAttributionCallCount;
    if (callNumber == 1) {
      await gate.future;
      return [AttributionItem(key: 'from-setPeriod', startValue: 0, endValue: 0, change: 0)];
    }
    return [AttributionItem(key: 'from-load', startValue: 0, endValue: 0, change: 0)];
  }

  @override
  Future<RiskSummary> getRisk(String currency) async =>
      RiskSummary(byCurrency: {}, largestHolding: null);
}

List<AllocationTarget> targetsFor() => [
      AllocationTarget(id: 1, assetClass: 'Equity', targetPct: 60.0, isUserSet: true),
      AllocationTarget(id: 2, assetClass: 'Bond', targetPct: 40.0, isUserSet: false),
    ];

class FakeTargetsApi implements TargetsApiBase {
  final List<DriftFlag>? fixedDrift;
  final Object? error;
  final List<AllocationTarget>? fixedTargets;
  final Object? listTargetsError;
  final Object? updateTargetError;
  String? lastRequestedCurrency;
  int callCount = 0;
  int listTargetsCallCount = 0;
  String? lastUpdatedAssetClass;
  double? lastUpdatedTargetPct;

  FakeTargetsApi({
    this.fixedDrift,
    this.error,
    this.fixedTargets,
    this.listTargetsError,
    this.updateTargetError,
  });

  @override
  Future<List<DriftFlag>> getDrift(String currency) async {
    lastRequestedCurrency = currency;
    callCount++;
    if (error != null) {
      throw error!;
    }
    return fixedDrift ?? driftFor(currency);
  }

  @override
  Future<List<AllocationTarget>> listTargets() async {
    listTargetsCallCount++;
    if (listTargetsError != null) {
      throw listTargetsError!;
    }
    return fixedTargets ?? targetsFor();
  }

  @override
  Future<AllocationTarget> updateTarget(String assetClass, double targetPct) async {
    lastUpdatedAssetClass = assetClass;
    lastUpdatedTargetPct = targetPct;
    if (updateTargetError != null) {
      throw updateTargetError!;
    }
    return AllocationTarget(id: 1, assetClass: assetClass, targetPct: targetPct, isUserSet: true);
  }
}

InsightsData insightsFor(String currency) => InsightsData(
      dashboard: dashboardFor(currency),
      drift: driftFor(currency),
      narrative: InsightsNarrative(summary: 'Your allocation looks balanced.', actionItems: []),
      narrativeUnavailable: false,
    );

class FakeInsightsApi implements InsightsApiBase {
  final InsightsData? fixedData;
  final Object? error;
  String? lastRequestedCurrency;
  int callCount = 0;

  FakeInsightsApi({this.fixedData, this.error, this.fixedProjection, this.projectError});

  @override
  Future<InsightsData> getInsights(String currency) async {
    lastRequestedCurrency = currency;
    callCount++;
    if (error != null) {
      throw error!;
    }
    return fixedData ?? insightsFor(currency);
  }

  ProjectionResult? fixedProjection;
  Object? projectError;
  String? lastProjectAssetClass;
  String? lastProjectSuggestion;
  int? lastProjectHorizonYears;
  String? lastProjectCurrency;

  @override
  Future<ProjectionResult> project({
    required String assetClass,
    required String suggestion,
    required int horizonYears,
    required String currency,
  }) async {
    lastProjectAssetClass = assetClass;
    lastProjectSuggestion = suggestion;
    lastProjectHorizonYears = horizonYears;
    lastProjectCurrency = currency;
    if (projectError != null) {
      throw projectError!;
    }
    return fixedProjection ??
        ProjectionResult(
          history: [ProjectionHistoryPoint(takenAt: DateTime(2026, 10, 1), value: 900.0)],
          unchangedPath: [ProjectionPathPoint(year: 0, value: 1000.0)],
          suggestedPath: [ProjectionPathPoint(year: 0, value: 1000.0)],
          reasoning: 'Fixed projection reasoning.',
          assumedReturns: {'Equity': 7.0},
          disclaimer: 'Fixed projection disclaimer.',
        );
  }
}

List<TodoItem> todosFor() => [
      TodoItem(id: 1, description: 'Rebalance equity', done: false, relatedAssetClass: 'Equity'),
    ];

class FakeTodosApi implements TodosApiBase {
  final List<TodoItem>? fixedTodos;
  final Object? listTodosError;
  final TodoItem? createdTodo;
  final Object? createTodoError;
  final TodoItem? updatedTodo;
  final Object? setDoneError;
  final Object? deleteTodoError;
  String? lastCreatedDescription;
  String? lastCreatedRelatedAssetClass;
  int? lastSetDoneId;
  bool? lastSetDoneValue;
  int? lastDeletedId;
  int listTodosCallCount = 0;

  FakeTodosApi({
    this.fixedTodos,
    this.listTodosError,
    this.createdTodo,
    this.createTodoError,
    this.updatedTodo,
    this.setDoneError,
    this.deleteTodoError,
  });

  @override
  Future<List<TodoItem>> listTodos() async {
    listTodosCallCount++;
    if (listTodosError != null) {
      throw listTodosError!;
    }
    return fixedTodos ?? todosFor();
  }

  @override
  Future<TodoItem> createTodo({required String description, String? relatedAssetClass}) async {
    lastCreatedDescription = description;
    lastCreatedRelatedAssetClass = relatedAssetClass;
    if (createTodoError != null) {
      throw createTodoError!;
    }
    return createdTodo ??
        TodoItem(id: 99, description: description, done: false, relatedAssetClass: relatedAssetClass);
  }

  @override
  Future<TodoItem> setDone(int id, bool done) async {
    lastSetDoneId = id;
    lastSetDoneValue = done;
    if (setDoneError != null) {
      throw setDoneError!;
    }
    return updatedTodo ?? TodoItem(id: id, description: 'Todo', done: done, relatedAssetClass: null);
  }

  @override
  Future<void> deleteTodo(int id) async {
    lastDeletedId = id;
    if (deleteTodoError != null) {
      throw deleteTodoError!;
    }
  }
}

/// Fake [GoogleAuthService]: renders a plain "Sign in with Google" button
/// standing in for Google's GIS-rendered one. Tapping it runs [onSignIn]
/// (default: succeed with `'fake-id-token'`) and pushes the outcome onto
/// [idTokens] exactly as the real web flow would — a token on success,
/// `null` on cancel, a stream error if [onSignIn] throws.
class FakeGoogleAuthService implements GoogleAuthService {
  Future<String?> Function()? onSignIn;
  final _controller = StreamController<String?>.broadcast();

  FakeGoogleAuthService({this.onSignIn});

  /// Pushes a sign-in result directly, as if Google's button had completed
  /// a flow on its own.
  void emit(String? idToken) => _controller.add(idToken);

  @override
  Stream<String?> get idTokens => _controller.stream;

  @override
  Widget buildSignInButton() => ElevatedButton(
        onPressed: () async {
          final handler = onSignIn;
          try {
            final token = handler != null ? await handler() : 'fake-id-token';
            _controller.add(token);
          } catch (e, st) {
            _controller.addError(e, st);
          }
        },
        child: const Text('Sign in with Google'),
      );
}

/// [DashboardApiBase] whose `getDashboard` waits on [gate] before
/// returning, so a test can interleave other calls (e.g. a reset) while a
/// load is in flight.
class GatedDashboardApi implements DashboardApiBase {
  final gate = Completer<void>();

  @override
  Future<DashboardData> getDashboard(String currency) async {
    await gate.future;
    return dashboardFor(currency);
  }

  @override
  Future<GroupedTrend> getTrend(String currency, String groupBy) async {
    throw UnimplementedError('GatedDashboardApi.getTrend is not used by these tests');
  }

  @override
  Future<List<AttributionItem>> getAttribution(
          String currency, String groupBy, DateTime startDate, DateTime endDate) =>
      throw UnimplementedError('GatedDashboardApi.getAttribution is not used by these tests');

  @override
  Future<RiskSummary> getRisk(String currency) =>
      throw UnimplementedError('GatedDashboardApi.getRisk is not used by these tests');
}

/// [DashboardApiBase] whose `getTrend` gates only its *first* call on
/// [gate] before returning; every later call resolves immediately. Lets a
/// test simulate two rapid trend fetches (e.g. two `setGroupBy` calls, or a
/// `setGroupBy` racing a `setCurrency`) resolving out of request order —
/// the one issued *last* finishes before the gated first one is released.
/// Mirrors `GatedInsightsApi.project`'s "only the first call gates"
/// semantics exactly, for the same reason (see its doc comment):
/// gating every call would deadlock a test that awaits the second call
/// before completing [gate].
class GatedTrendDashboardApi implements DashboardApiBase {
  final gate = Completer<void>();
  final Object? trendError;
  int _getTrendCallCount = 0;

  GatedTrendDashboardApi({this.trendError});

  @override
  Future<DashboardData> getDashboard(String currency) async => dashboardFor(currency);

  @override
  Future<GroupedTrend> getTrend(String currency, String groupBy) async {
    _getTrendCallCount++;
    if (_getTrendCallCount == 1) {
      await gate.future;
    }
    if (trendError != null) {
      throw trendError!;
    }
    // The series' key encodes groupBy so a test can tell which call's
    // result ended up written to the provider, not just that *a* result
    // was written.
    return GroupedTrend(series: [
      TrendSeries(key: groupBy, points: [
        TrendSeriesPoint(takenAt: DateTime(2026, 10, 1), value: 500.0),
      ]),
    ]);
  }

  @override
  Future<List<AttributionItem>> getAttribution(
          String currency, String groupBy, DateTime startDate, DateTime endDate) =>
      throw UnimplementedError('GatedTrendDashboardApi.getAttribution is not used by these tests');

  @override
  Future<RiskSummary> getRisk(String currency) =>
      throw UnimplementedError('GatedTrendDashboardApi.getRisk is not used by these tests');
}

/// [InsightsApiBase] whose `project` waits on [gate] before returning, so a
/// test can interleave another call (e.g. switching the projection horizon)
/// while a projection fetch is in flight. Only the *first* call gates: it
/// awaits [gate] before returning, so it can be held open indefinitely.
/// Every later call returns immediately, since the race this fake exists
/// to simulate is exactly "a second request is made - and resolves -
/// before the first one does"; if every call gated on the same [gate], a
/// test that awaits that second call before completing [gate] would
/// deadlock.
class GatedInsightsApi implements InsightsApiBase {
  final gate = Completer<void>();
  int _projectCallCount = 0;

  @override
  Future<InsightsData> getInsights(String currency) async => insightsFor(currency);

  @override
  Future<ProjectionResult> project({
    required String assetClass,
    required String suggestion,
    required int horizonYears,
    required String currency,
  }) async {
    _projectCallCount++;
    if (_projectCallCount == 1) {
      await gate.future;
    }
    // reasoning encodes horizonYears so a test can tell which call's
    // result ended up written to the provider, not just that *a* result
    // was written.
    return ProjectionResult(
      history: [],
      unchangedPath: [],
      suggestedPath: [],
      reasoning: 'horizon-$horizonYears',
      assumedReturns: {},
      disclaimer: 'x',
    );
  }
}

List<Connection> connectionsFor() => [
      Connection(
        id: 1,
        provider: 'simplefin',
        createdAt: DateTime(2026, 10, 1),
        lastSyncedAt: DateTime(2026, 11, 1),
        lastSyncError: null,
      ),
    ];

List<DiscoveredAccount> discoveredAccountsFor() => [
      DiscoveredAccount(externalAccountId: 'ext-1', name: 'Checking', currency: 'CAD', balance: 1234.56),
    ];

class FakeConnectionsApi implements ConnectionsApiBase {
  final List<Connection>? fixedConnections;
  final Object? listError;
  final ({int connectionId, List<DiscoveredAccount> accounts})? fixedCreateResult;
  final Object? createError;
  final List<LinkedAccount>? fixedLinkedAccounts;
  final Object? linkError;
  final ConnectionSyncResult? fixedSyncResult;
  final Object? syncError;

  String? lastSetupToken;
  int? lastLinkConnectionId;
  List<LinkAccountSelection>? lastSelections;
  int? lastSyncedConnectionId;
  int listCallCount = 0;

  FakeConnectionsApi({
    this.fixedConnections,
    this.listError,
    this.fixedCreateResult,
    this.createError,
    this.fixedLinkedAccounts,
    this.linkError,
    this.fixedSyncResult,
    this.syncError,
  });

  @override
  Future<({int connectionId, List<DiscoveredAccount> accounts})> createConnection(
      String setupToken) async {
    lastSetupToken = setupToken;
    if (createError != null) {
      throw createError!;
    }
    return fixedCreateResult ?? (connectionId: 1, accounts: discoveredAccountsFor());
  }

  @override
  Future<List<LinkedAccount>> linkAccounts(
      int connectionId, List<LinkAccountSelection> selections) async {
    lastLinkConnectionId = connectionId;
    lastSelections = selections;
    if (linkError != null) {
      throw linkError!;
    }
    return fixedLinkedAccounts ??
        [
          LinkedAccount(
            id: 42,
            name: 'Checking',
            institution: 'Big Bank',
            accountType: 'checking',
            createdAt: DateTime(2026, 11, 1),
            connectionId: connectionId,
            country: 'CA',
          ),
        ];
  }

  @override
  Future<List<Connection>> listConnections() async {
    listCallCount++;
    if (listError != null) {
      throw listError!;
    }
    return fixedConnections ?? connectionsFor();
  }

  @override
  Future<ConnectionSyncResult> syncNow(int connectionId) async {
    lastSyncedConnectionId = connectionId;
    if (syncError != null) {
      throw syncError!;
    }
    return fixedSyncResult ?? ConnectionSyncResult(lastSyncedAt: DateTime(2026, 11, 29), lastSyncError: null);
  }
}

/// [ConnectionsApiBase] whose `listConnections` waits on [gate], whose
/// `syncNow` waits on [syncGate], and whose `createConnection` waits on
/// [createGate], before returning — each independently, so a test can
/// interleave another call (e.g. a reset) while any one of them is in
/// flight without the others racing it. Mirrors `GatedDashboardApi`.
class GatedConnectionsApi implements ConnectionsApiBase {
  final gate = Completer<void>();
  final syncGate = Completer<void>();
  final createGate = Completer<void>();
  final ConnectionSyncResult? fixedSyncResult;
  final ({int connectionId, List<DiscoveredAccount> accounts})? fixedCreateResult;

  GatedConnectionsApi({this.fixedSyncResult, this.fixedCreateResult});

  @override
  Future<({int connectionId, List<DiscoveredAccount> accounts})> createConnection(
      String setupToken) async {
    await createGate.future;
    return fixedCreateResult ?? (connectionId: 1, accounts: discoveredAccountsFor());
  }

  @override
  Future<List<LinkedAccount>> linkAccounts(int connectionId, List<LinkAccountSelection> selections) =>
      throw UnimplementedError('GatedConnectionsApi.linkAccounts is not used by these tests');

  @override
  Future<List<Connection>> listConnections() async {
    await gate.future;
    return connectionsFor();
  }

  @override
  Future<ConnectionSyncResult> syncNow(int connectionId) async {
    await syncGate.future;
    return fixedSyncResult ??
        ConnectionSyncResult(lastSyncedAt: DateTime(2026, 11, 29), lastSyncError: null);
  }
}
