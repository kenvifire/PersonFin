import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/dashboard_api.dart';
import '../api/targets_api.dart';
import '../models/dashboard.dart';
import '../models/drift_flag.dart';

enum LoadState { loading, loaded, error }

/// Loads the dashboard summary and drift flags together, in the currently
/// selected display currency, and exposes them to the dashboard screen.
class DashboardProvider extends ChangeNotifier {
  final DashboardApiBase _dashboardApi;
  final TargetsApiBase _targetsApi;

  DashboardProvider({
    required DashboardApiBase dashboardApi,
    required TargetsApiBase targetsApi,
  })  : _dashboardApi = dashboardApi,
        _targetsApi = targetsApi;

  LoadState state = LoadState.loading;
  DashboardData? data;
  List<DriftFlag> drift = [];
  String? errorMessage;
  String currency = 'CAD';

  /// Current grouping for [groupedTrend] (e.g. `'none'`, `'asset_class'`,
  /// `'account'`).
  String groupBy = 'none';

  /// The trend series grouped by [groupBy], as last fetched by [load] or
  /// [setGroupBy]. `null` until the first successful fetch.
  GroupedTrend? groupedTrend;

  /// True while a grouped-trend fetch (triggered by [load] or [setGroupBy])
  /// is in flight.
  bool trendLoading = false;

  /// Account ids to restrict the trend chart to when [groupBy] is
  /// `'account'`. Toggled via [toggleAccountFilter]; starts empty.
  Set<int> selectedAccountIds = {};

  /// Bumped by [reset]; an in-flight [load] that started under an older
  /// generation drops its result instead of writing it, so a response that
  /// belongs to a signed-out session can never land after the reset (or
  /// leak into the next user's session).
  int _generation = 0;

  /// Bumped by every [_loadTrend] call (so by [load]/[setGroupBy]/
  /// [setCurrency], which all route through it); a `getTrend` response
  /// belonging to an older trend-generation is dropped instead of
  /// written, so switching [groupBy] (or [currency]) before an earlier
  /// trend fetch resolves can never let that stale result overwrite the
  /// newer one — mirrors `ProjectionProvider._generation`'s role, scoped
  /// specifically to trend fetches rather than widening [_generation]
  /// itself (which also guards [load]/[refreshDrift]).
  int _trendGeneration = 0;

  /// Fetches the dashboard and drift data concurrently for [currency]. On
  /// success, updates [data]/[drift] and sets [state] to
  /// [LoadState.loaded]. If either request throws an [ApiException], sets
  /// [errorMessage] to its message and [state] to [LoadState.error].
  /// Either way, listeners are notified once at the end.
  Future<void> load() async {
    final generation = _generation;
    try {
      final results = await Future.wait([
        _dashboardApi.getDashboard(currency),
        _targetsApi.getDrift(currency),
      ]);
      if (generation != _generation) return;
      data = results[0] as DashboardData;
      drift = results[1] as List<DriftFlag>;
      errorMessage = null;
      state = LoadState.loaded;
    } on ApiException catch (e) {
      if (generation != _generation) return;
      errorMessage = e.message;
      state = LoadState.error;
    }
    await _loadTrend();
    notifyListeners();
  }

  /// Returns to the initial, empty `loading` state — called when the
  /// session ends, so neither a stale error nor the previous user's data
  /// survives into the next sign-in. [currency] is a device-local display
  /// preference, not user data, so it's kept.
  void reset() {
    _generation++;
    // Also invalidates any trend fetch still in flight, for the same
    // reason `_generation` invalidates `load()`/`refreshDrift()` — a
    // response belonging to a signed-out session must never land after
    // the reset.
    _trendGeneration++;
    state = LoadState.loading;
    data = null;
    drift = [];
    errorMessage = null;
    groupBy = 'none';
    groupedTrend = null;
    trendLoading = false;
    selectedAccountIds = {};
    notifyListeners();
  }

  /// Re-fetches only the drift flags (e.g. after an allocation target was
  /// edited elsewhere), leaving [data]/[state] alone. Does nothing unless
  /// the dashboard is already loaded; a failure keeps the previous flags,
  /// since a background refresh shouldn't replace a loaded dashboard with
  /// an error screen.
  Future<void> refreshDrift() async {
    if (state != LoadState.loaded) return;
    final generation = _generation;
    try {
      final refreshed = await _targetsApi.getDrift(currency);
      if (generation != _generation) return;
      drift = refreshed;
      notifyListeners();
    } on ApiException {
      // Keep the previous flags; see doc comment.
    }
  }

  /// Switches the display currency and reloads data for it.
  Future<void> setCurrency(String newCurrency) async {
    currency = newCurrency;
    await load();
  }

  /// Switches the trend grouping and re-fetches [groupedTrend] for it.
  Future<void> setGroupBy(String newGroupBy) async {
    groupBy = newGroupBy;
    await _loadTrend();
  }

  /// Adds [accountId] to [selectedAccountIds] if absent, removes it
  /// otherwise. Only meaningful when [groupBy] is `'account'`.
  void toggleAccountFilter(int accountId) {
    if (selectedAccountIds.contains(accountId)) {
      selectedAccountIds.remove(accountId);
    } else {
      selectedAccountIds.add(accountId);
    }
    notifyListeners();
  }

  /// Fetches [groupedTrend] for the current [currency]/[groupBy]. A failed
  /// fetch doesn't blank an already-loaded dashboard (`state`/`data` are
  /// left alone) — the failure is surfaced via [errorMessage] instead, for
  /// the screen to show as a SnackBar, same as other screens in this app.
  ///
  /// Guarded by [_trendGeneration] rather than the shared [_generation]:
  /// two rapid trend fetches (e.g. [setGroupBy] called twice before the
  /// first resolves, or racing a [setCurrency] call) must resolve to
  /// whichever was issued *last*, not whichever happens to land last. Only
  /// the current request's result/error is written; a stale request's
  /// result/error is silently discarded.
  Future<void> _loadTrend() async {
    final requestId = ++_trendGeneration;
    trendLoading = true;
    notifyListeners();
    try {
      final trend = await _dashboardApi.getTrend(currency, groupBy);
      if (requestId != _trendGeneration) return;
      groupedTrend = trend;
    } on ApiException catch (e) {
      if (requestId != _trendGeneration) return;
      errorMessage = e.message;
    } finally {
      if (requestId == _trendGeneration) trendLoading = false;
    }
    notifyListeners();
  }

  /// Marks a failed trend fetch's [errorMessage] as shown, without
  /// notifying — called by the screen right after it surfaces the
  /// message, so the same failure isn't shown again on a later rebuild
  /// while a *repeat* failure (even with an identical message) still is.
  /// Mirrors `InsightsProvider.clearErrorMessage`.
  void clearErrorMessage() {
    errorMessage = null;
  }
}
