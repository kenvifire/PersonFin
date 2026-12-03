import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/dashboard_api.dart';
import '../api/targets_api.dart';
import '../models/allocation_target.dart';
import '../models/dashboard.dart';
import 'dashboard_provider.dart' show LoadState;

/// Preset lookback windows for the attribution section, selected via
/// [AnalysisProvider.setPeriod].
enum AnalysisPeriod { oneMonth, threeMonths, ytd, all }

/// One asset class's allocation-drift history: its actual percentage of
/// net worth over time ([points]) alongside its flat [targetPct] line, for
/// `AllocationDriftChart` to render together.
class AllocationSeries {
  final String assetClass;
  final double targetPct;
  final List<({DateTime date, double pct})> points;

  AllocationSeries({
    required this.assetClass,
    required this.targetPct,
    required this.points,
  });
}

/// Loads the three sections of the Analysis screen — allocation-drift
/// history, net-worth-change attribution, and concentration/currency risk
/// — in the currently selected display currency.
class AnalysisProvider extends ChangeNotifier {
  final DashboardApiBase _dashboardApi;
  final TargetsApiBase _targetsApi;

  AnalysisProvider({
    required DashboardApiBase dashboardApi,
    required TargetsApiBase targetsApi,
  })  : _dashboardApi = dashboardApi,
        _targetsApi = targetsApi;

  LoadState state = LoadState.loading;
  List<AllocationSeries> allocationHistory = [];
  List<AttributionItem> attributionItems = [];
  RiskSummary? risk;
  AnalysisPeriod period = AnalysisPeriod.oneMonth;
  String? errorMessage;

  /// Display currency. An independent field, not synced with
  /// `DashboardProvider.currency` — same convention `InsightsProvider.currency`
  /// already follows; no cross-provider currency sync exists anywhere in
  /// this codebase.
  String currency = 'CAD';

  /// Bumped by [reset]; see `DashboardProvider._generation`.
  int _generation = 0;

  /// Bumped by every [setPeriod] call, and also by [load] (and by
  /// [reset]); an attribution response belonging to an older
  /// period-generation is dropped instead of written. This guards two
  /// distinct races the same way: switching [period] again before an
  /// earlier [setPeriod] fetch resolves can never let that stale result
  /// overwrite the newer one (mirrors `DashboardProvider._trendGeneration`'s
  /// role, scoped specifically to [setPeriod] fetches rather than widening
  /// [_generation] itself); and — now that [load] can be triggered while
  /// the screen already shows loaded content (e.g. after a mutation
  /// elsewhere in the app reloads this provider), an in-flight [setPeriod]
  /// fetch issued *before* that [load] call must not be allowed to
  /// overwrite what [load] writes when it lands after. [load] bumping
  /// this counter makes any such in-flight [setPeriod] request stale the
  /// moment [load] starts, without [setPeriod] needing its own guard
  /// against [load] (it already only compares against the latest value of
  /// this same counter).
  int _periodGeneration = 0;

  /// The earliest `takenAt` across the `'none'`-grouped ("Total") trend
  /// series, as last computed by [load] — used by [_startDateFor] as the
  /// "All" preset's start date (the design spec's "the account's earliest
  /// snapshot"). `null` until the first successful [load], or if that
  /// trend genuinely has no data yet.
  DateTime? _earliestSnapshotDate;

  /// Fetches the asset-class/total trend (for [allocationHistory]) and the
  /// user's allocation targets first, then — once the trend data is in
  /// hand, so [_earliestSnapshotDate] (and therefore the "All" period's
  /// start date, if that's the currently selected [period]) reflects this
  /// load rather than a stale or absent prior value — the attribution
  /// breakdown for the current [period] and the risk summary, all for
  /// [currency]. On success, updates
  /// [allocationHistory]/[attributionItems]/[risk] and sets [state] to
  /// [LoadState.loaded]. If any request throws an [ApiException], sets
  /// [errorMessage] to its message and [state] to [LoadState.error].
  /// Either way, listeners are notified once at the end.
  Future<void> load() async {
    final generation = _generation;
    // Invalidates any setPeriod() fetch still in flight — see
    // _periodGeneration's doc comment.
    _periodGeneration++;
    try {
      final trendResults = await Future.wait([
        _dashboardApi.getTrend(currency, 'asset_class'),
        _dashboardApi.getTrend(currency, 'none'),
        _targetsApi.listTargets(),
      ]);
      if (generation != _generation) return;
      final assetClassTrend = trendResults[0] as GroupedTrend;
      final totalTrend = trendResults[1] as GroupedTrend;
      final targets = trendResults[2] as List<AllocationTarget>;
      _earliestSnapshotDate = _earliestDateIn(totalTrend);

      final attributionAndRisk = await Future.wait([
        _dashboardApi.getAttribution(currency, 'asset_class', _startDateFor(period), DateTime.now()),
        _dashboardApi.getRisk(currency),
      ]);
      if (generation != _generation) return;
      allocationHistory = _buildAllocationHistory(assetClassTrend, totalTrend, targets);
      attributionItems = attributionAndRisk[0] as List<AttributionItem>;
      risk = attributionAndRisk[1] as RiskSummary;
      errorMessage = null;
      state = LoadState.loaded;
    } on ApiException catch (e) {
      if (generation != _generation) return;
      errorMessage = e.message;
      state = LoadState.error;
    }
    notifyListeners();
  }

  /// Switches [period] and re-fetches only [attributionItems] for it,
  /// leaving [allocationHistory]/[risk]/[state] alone — mirrors
  /// `DashboardProvider.refreshDrift()`'s lighter-weight patch pattern
  /// rather than a full [load].
  ///
  /// Guarded by [_periodGeneration] rather than the shared [_generation]:
  /// two rapid period switches (e.g. the period selector tapped twice
  /// before the first fetch resolves) must resolve to whichever was
  /// issued *last*, not whichever happens to land last — mirrors
  /// `DashboardProvider._loadTrend()`'s identical reasoning for
  /// `_trendGeneration`. Only the current request's result/error is
  /// written; a stale request's result/error is silently discarded.
  ///
  /// On failure, [period] is deliberately *not* reverted to its previous
  /// value, and [attributionItems] is deliberately *not* cleared — only
  /// [errorMessage] is set, for the screen to show as a SnackBar (see
  /// `AnalysisScreen`). This mirrors `DashboardProvider._loadTrend()`,
  /// which likewise leaves `groupBy` at the newly selected value and
  /// `groupedTrend` at its last-successful contents on a failed fetch,
  /// rather than reverting the tab selection or blanking an
  /// already-loaded screen.
  Future<void> setPeriod(AnalysisPeriod newPeriod) async {
    period = newPeriod;
    final requestId = ++_periodGeneration;
    try {
      final items =
          await _dashboardApi.getAttribution(currency, 'asset_class', _startDateFor(period), DateTime.now());
      if (requestId != _periodGeneration) return;
      attributionItems = items;
      errorMessage = null;
    } on ApiException catch (e) {
      if (requestId != _periodGeneration) return;
      errorMessage = e.message;
    }
    notifyListeners();
  }

  /// Returns to the initial, empty `loading` state — called when the
  /// session ends, so neither a stale error nor the previous user's data
  /// survives into the next sign-in (see `DashboardProvider.reset`).
  /// [currency] is a device-local display preference, not user data, so
  /// it's kept.
  void reset() {
    _generation++;
    // Also invalidates any setPeriod fetch still in flight, for the same
    // reason `_generation` invalidates `load()` — a response belonging to
    // a signed-out session must never land after the reset.
    _periodGeneration++;
    state = LoadState.loading;
    allocationHistory = [];
    attributionItems = [];
    risk = null;
    period = AnalysisPeriod.oneMonth;
    errorMessage = null;
    _earliestSnapshotDate = null;
    notifyListeners();
  }

  /// Marks a failed fetch's [errorMessage] as shown, without notifying —
  /// mirrors `DashboardProvider.clearErrorMessage`.
  void clearErrorMessage() {
    errorMessage = null;
  }

  DateTime _startDateFor(AnalysisPeriod p) {
    switch (p) {
      case AnalysisPeriod.oneMonth:
        return DateTime.now().subtract(const Duration(days: 30));
      case AnalysisPeriod.threeMonths:
        return DateTime.now().subtract(const Duration(days: 90));
      case AnalysisPeriod.ytd:
        return DateTime(DateTime.now().year, 1, 1);
      case AnalysisPeriod.all:
        // The design spec's "the account's earliest snapshot" — falling
        // back to a sentinel predating any real data only when there's
        // genuinely no trend data yet (the backend's own "no prior data"
        // handling makes that fallback safe).
        return _earliestSnapshotDate ?? DateTime(2000, 1, 1);
    }
  }

  /// The earliest `takenAt` across every series/point in [trend], or
  /// `null` if [trend] has no points at all.
  DateTime? _earliestDateIn(GroupedTrend trend) {
    DateTime? earliest;
    for (final series in trend.series) {
      for (final point in series.points) {
        if (earliest == null || point.takenAt.isBefore(earliest)) {
          earliest = point.takenAt;
        }
      }
    }
    return earliest;
  }

  /// Builds one [AllocationSeries] per allocation target in [targets] —
  /// not only for asset classes that happen to appear in
  /// [assetClassTrend] — so a class with a target but zero holdings ever
  /// still gets a (flat, zero) line, the same way Insights' own drift
  /// widget shows a 100%-under-allocated class with no holdings.
  ///
  /// Each series' points cover every date present in [totalTrend] (the
  /// `'none'`-grouped "Total" series) rather than only the dates where
  /// that asset class itself has an entry: a missing value for a date is
  /// treated as 0.0 once at least one account has reported *something* as
  /// of that date (i.e. [totalTrend] has a non-zero total for it), so a
  /// class that's sold off entirely drops to 0% in the chart instead of
  /// its line simply stopping. A date whose total is missing or 0 is
  /// skipped rather than producing a divide-by-zero or orphaned point.
  List<AllocationSeries> _buildAllocationHistory(
    GroupedTrend assetClassTrend,
    GroupedTrend totalTrend,
    List<AllocationTarget> targets,
  ) {
    final totalByDate = <DateTime, double>{};
    for (final series in totalTrend.series) {
      for (final point in series.points) {
        totalByDate[point.takenAt] = point.value;
      }
    }
    final sortedDates = totalByDate.keys.toList()..sort();

    final valuesByAssetClassAndDate = <String, Map<DateTime, double>>{};
    for (final series in assetClassTrend.series) {
      valuesByAssetClassAndDate[series.key] = {
        for (final point in series.points) point.takenAt: point.value,
      };
    }

    return targets.map((target) {
      final byDate = valuesByAssetClassAndDate[target.assetClass] ?? const {};
      final points = <({DateTime date, double pct})>[];
      for (final date in sortedDates) {
        final total = totalByDate[date];
        if (total == null || total == 0) continue;
        final value = byDate[date] ?? 0.0;
        points.add((date: date, pct: value / total * 100));
      }
      return AllocationSeries(
        assetClass: target.assetClass,
        targetPct: target.targetPct,
        points: points,
      );
    }).toList();
  }
}
