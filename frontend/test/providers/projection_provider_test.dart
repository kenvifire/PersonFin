import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/api/api_client.dart';
import 'package:personfin/providers/projection_provider.dart';

import '../fakes.dart';

void main() {
  group('ProjectionProvider', () {
    test('load() fetches with horizonYears=5 by default and sets state to loaded', () async {
      final insightsApi = FakeInsightsApi();
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'Trim crypto.', currency: 'CAD',
      );

      await provider.load();

      expect(provider.state, ProjectionState.loaded);
      expect(provider.horizonYears, 5);
      expect(provider.data, isNotNull);
    });

    test('setHorizon re-fetches for the new horizon', () async {
      final insightsApi = FakeInsightsApi();
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'Trim crypto.', currency: 'CAD',
      );
      await provider.load();

      await provider.setHorizon(10);

      expect(provider.horizonYears, 10);
      expect(provider.state, ProjectionState.loaded);
    });

    test('a thrown ApiException sets state to error with its message', () async {
      final insightsApi = FakeInsightsApi(projectError: ApiException(503, "Couldn't generate a projection right now, try again."));
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'Trim crypto.', currency: 'CAD',
      );

      await provider.load();

      expect(provider.state, ProjectionState.error);
      expect(provider.errorMessage, "Couldn't generate a projection right now, try again.");
    });

    // Review Focus: a stale in-flight request must never overwrite state
    // set by a request started after it.
    test('switching horizon before the first request resolves discards the stale result',
        () async {
      final insightsApi = GatedInsightsApi();
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'Trim crypto.', currency: 'CAD',
      );

      final firstLoad = provider.load(); // horizonYears=5, gated, never resolves in this test
      await provider.setHorizon(10); // should win once both resolve

      insightsApi.gate.complete();
      await firstLoad;

      expect(provider.horizonYears, 10);
      expect(provider.state, ProjectionState.loaded);
      // The stale (horizon=5) response resolves last (after `gate`
      // completes) but must not overwrite the horizon=10 response that
      // was already written. Without the generation guard, this would be
      // 'horizon-5' instead.
      expect(provider.data!.reasoning, 'horizon-10');
    });
  });
}
