import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/insights_api.dart';
import '../models/projection.dart';

enum ProjectionState { loading, loaded, error }

/// Drives a single `/insights/project` screen visit: fetches a projection
/// for a fixed [assetClass]/[suggestion]/[currency] over a selectable
/// [horizonYears], exposing a loading/loaded/error state machine.
///
/// Scoped to one screen visit, like `UploadFlowProvider` — there's no
/// `reset()`, since Task 11 creates a fresh instance every time
/// `/insights/project` is pushed.
class ProjectionProvider extends ChangeNotifier {
  final InsightsApiBase _insightsApi;
  final String assetClass;
  final String suggestion;
  final String currency;

  ProjectionProvider({
    required InsightsApiBase insightsApi,
    required this.assetClass,
    required this.suggestion,
    required this.currency,
  }) : _insightsApi = insightsApi;

  ProjectionState state = ProjectionState.loading;
  ProjectionResult? data;
  String? errorMessage;
  int horizonYears = 5;

  /// Bumped by every [load]/[setHorizon] call; a response belonging to an
  /// older generation is dropped instead of written, so switching
  /// [horizonYears] before an earlier fetch resolves can never let that
  /// stale result overwrite the newer one.
  int _generation = 0;

  /// Fetches the projection for the current [horizonYears]. Sets [state]
  /// to [ProjectionState.loading] immediately, then to
  /// [ProjectionState.loaded] with [data] set on success, or to
  /// [ProjectionState.error] with [errorMessage] set if the request throws
  /// an [ApiException].
  Future<void> load() async {
    final generation = ++_generation;
    state = ProjectionState.loading;
    notifyListeners();
    try {
      final result = await _insightsApi.project(
        assetClass: assetClass,
        suggestion: suggestion,
        horizonYears: horizonYears,
        currency: currency,
      );
      if (generation != _generation) return;
      data = result;
      errorMessage = null;
      state = ProjectionState.loaded;
    } on ApiException catch (e) {
      if (generation != _generation) return;
      errorMessage = e.message;
      state = ProjectionState.error;
    }
    notifyListeners();
  }

  /// Switches [horizonYears] to [newHorizonYears] and re-fetches the
  /// projection for it.
  Future<void> setHorizon(int newHorizonYears) async {
    horizonYears = newHorizonYears;
    await load();
  }
}
