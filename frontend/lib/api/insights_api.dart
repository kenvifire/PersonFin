import '../models/insights.dart';
import '../models/projection.dart';
import 'api_client.dart';

abstract class InsightsApiBase {
  Future<InsightsData> getInsights(String currency);

  Future<ProjectionResult> project({
    required String assetClass,
    required String suggestion,
    required int horizonYears,
    required String currency,
  });
}

/// Wraps the backend's `GET /insights` and `POST /insights/project` endpoints.
class InsightsApi implements InsightsApiBase {
  final ApiClient _client;

  InsightsApi(this._client);

  @override
  Future<InsightsData> getInsights(String currency) async {
    final body = await _client.get('/insights', query: {'currency': currency});
    return InsightsData.fromJson(body as Map<String, dynamic>);
  }

  @override
  Future<ProjectionResult> project({
    required String assetClass,
    required String suggestion,
    required int horizonYears,
    required String currency,
  }) async {
    final body = await _client.post('/insights/project', body: {
      'asset_class': assetClass,
      'suggestion': suggestion,
      'horizon_years': horizonYears,
      'currency': currency,
    });
    return ProjectionResult.fromJson(body as Map<String, dynamic>);
  }
}
