import '../models/dashboard.dart';
import 'api_client.dart';

abstract class DashboardApiBase {
  Future<DashboardData> getDashboard(String currency);
  Future<GroupedTrend> getTrend(String currency, String groupBy);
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
}
