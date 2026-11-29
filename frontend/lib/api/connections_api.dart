import '../models/connection.dart';
import 'api_client.dart';

abstract class ConnectionsApiBase {
  Future<({int connectionId, List<DiscoveredAccount> accounts})> createConnection(String setupToken);
  Future<List<LinkedAccount>> linkAccounts(int connectionId, List<LinkAccountSelection> selections);
  Future<List<Connection>> listConnections();
  Future<ConnectionSyncResult> syncNow(int connectionId);
}

/// Wraps the backend's `/connections` endpoints: claiming a SimpleFIN setup
/// token, linking the discovered balances to real `Account` rows, listing
/// connections, and triggering a manual sync.
class BackendConnectionsApi implements ConnectionsApiBase {
  final ApiClient _client;

  BackendConnectionsApi(this._client);

  @override
  Future<({int connectionId, List<DiscoveredAccount> accounts})> createConnection(
      String setupToken) async {
    final body = await _client.post('/connections', body: {'setup_token': setupToken});
    final map = body as Map<String, dynamic>;
    return (
      connectionId: map['connection_id'] as int,
      accounts: (map['accounts'] as List)
          .map((entry) => DiscoveredAccount.fromJson(entry as Map<String, dynamic>))
          .toList(),
    );
  }

  @override
  Future<List<LinkedAccount>> linkAccounts(
      int connectionId, List<LinkAccountSelection> selections) async {
    final body = await _client.post(
      '/connections/$connectionId/link-accounts',
      body: selections.map((selection) => selection.toJson()).toList(),
    );
    return (body as List)
        .map((entry) => LinkedAccount.fromJson(entry as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<List<Connection>> listConnections() async {
    final body = await _client.get('/connections');
    return (body as List)
        .map((entry) => Connection.fromJson(entry as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<ConnectionSyncResult> syncNow(int connectionId) async {
    final body = await _client.post('/connections/$connectionId/sync');
    return ConnectionSyncResult.fromJson(body as Map<String, dynamic>);
  }
}
