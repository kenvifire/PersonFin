import '../models/dashboard.dart';
import 'api_client.dart';

abstract class DashboardApiBase {
  Future<DashboardData> getDashboard(String currency);
  Future<GroupedTrend> getTrend(String currency, String groupBy);
  Future<List<AttributionItem>> getAttribution(
      String currency, String groupBy, DateTime startDate, DateTime endDate);
  Future<RiskSummary> getRisk(String currency);
}

/// Wraps the backend's `GET /dashboard` endpoint.
class DashboardApi implements DashboardApiBase {
  final ApiClient _client;

  DashboardApi(this._client);

  @override
  Future<DashboardData> getDashboard(String currency) async {
    final body = await _client.get('/dashboard', query: {'currency': currency});
    return DashboardData.fromJson(body as Map<String, dynamic>);
  }

  @override
  Future<GroupedTrend> getTrend(String currency, String groupBy) async {
    final body = await _client.get('/dashboard/trend', query: {'currency': currency, 'group_by': groupBy});
    return GroupedTrend.fromJson(body as Map<String, dynamic>);
  }

  @override
  Future<List<AttributionItem>> getAttribution(
    String currency,
    String groupBy,
    DateTime startDate,
    DateTime endDate,
  ) async {
    final body = await _client.get('/dashboard/attribution', query: {
      'currency': currency,
      'group_by': groupBy,
      'start_date': startDate.toIso8601String().split('T').first,
      'end_date': endDate.toIso8601String().split('T').first,
    });
    return ((body as Map<String, dynamic>)['items'] as List)
        .map((entry) => AttributionItem.fromJson(entry as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<RiskSummary> getRisk(String currency) async {
    final body = await _client.get('/dashboard/risk', query: {'currency': currency});
    return RiskSummary.fromJson(body as Map<String, dynamic>);
  }
}
