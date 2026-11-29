import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:personfin/api/api_client.dart';
import 'package:personfin/api/connections_api.dart';
import 'package:personfin/models/connection.dart';

void main() {
  group('BackendConnectionsApi', () {
    test('createConnection posts the setup token and parses connectionId/accounts', () async {
      http.Request? capturedRequest;
      Map<String, dynamic>? capturedBody;
      final mockClient = MockClient((request) async {
        capturedRequest = request;
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'connection_id': 7,
            'accounts': [
              {
                'external_account_id': 'ext-1',
                'name': 'Checking',
                'currency': 'CAD',
                'balance': 1234.56,
              },
            ],
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final connectionsApi = BackendConnectionsApi(apiClient);

      final result = await connectionsApi.createConnection('setup-token-abc');

      expect(capturedRequest!.method, 'POST');
      expect(capturedRequest!.url.path, '/connections');
      expect(capturedBody, {'setup_token': 'setup-token-abc'});
      expect(result.connectionId, 7);
      expect(result.accounts, hasLength(1));
      expect(result.accounts.first.externalAccountId, 'ext-1');
      expect(result.accounts.first.name, 'Checking');
      expect(result.accounts.first.currency, 'CAD');
      expect(result.accounts.first.balance, 1234.56);
    });

    test('createConnection surfaces a 422 as ApiException', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({'detail': 'Invalid setup token'}),
          422,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final connectionsApi = BackendConnectionsApi(apiClient);

      expect(
        () => connectionsApi.createConnection('bad-token'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 422)
            .having((e) => e.message, 'message', 'Invalid setup token')),
      );
    });

    // Review Focus (Fix 1): the backend maps a rejected setup token
    // (`BankSyncError(category="auth")`) to 422, specifically so it is NOT
    // treated as an expired PersonFin session. This test exercises the
    // REAL `ApiClient` (not a fake that already assumes a status code) end
    // to end, through `BackendConnectionsApi`, with a response shaped
    // exactly like that backend error — proving `onUnauthorized` (which
    // `main.dart` wires to `authService.logout()`, signing the user out of
    // the whole app) is never invoked for it. Before the fix, the backend
    // sent 401 for this case and this exact path would have wrongly
    // signed the user out.
    test('a rejected setup token (422) does not trigger onUnauthorized / sign the user out',
        () async {
      var onUnauthorizedCalled = false;
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'detail': "This bank connection's credentials are invalid or have expired — "
                "try connecting again.",
          }),
          422,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () => onUnauthorizedCalled = true,
      );
      final connectionsApi = BackendConnectionsApi(apiClient);

      await expectLater(
        () => connectionsApi.createConnection('already-used-token'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 422)),
      );

      expect(onUnauthorizedCalled, isFalse);
    });

    test('linkAccounts posts the selections to /connections/{id}/link-accounts and parses the result',
        () async {
      http.Request? capturedRequest;
      List<dynamic>? capturedBody;
      final mockClient = MockClient((request) async {
        capturedRequest = request;
        capturedBody = jsonDecode(request.body) as List<dynamic>;
        return http.Response(
          jsonEncode([
            {
              'id': 42,
              'name': 'Checking',
              'institution': 'Big Bank',
              'account_type': 'Checking',
              'created_at': '2026-11-01T00:00:00',
              'connection_id': 7,
              'country': 'CA',
            },
          ]),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final connectionsApi = BackendConnectionsApi(apiClient);
      final selections = [
        LinkAccountSelection(
          externalAccountId: 'ext-1',
          name: 'Checking',
          institution: 'Big Bank',
          accountType: 'Checking',
          country: 'CA',
        ),
      ];

      final linked = await connectionsApi.linkAccounts(7, selections);

      expect(capturedRequest!.method, 'POST');
      expect(capturedRequest!.url.path, '/connections/7/link-accounts');
      expect(capturedBody, [
        {
          'external_account_id': 'ext-1',
          'name': 'Checking',
          'institution': 'Big Bank',
          'account_type': 'Checking',
          'country': 'CA',
        },
      ]);
      expect(linked, hasLength(1));
      expect(linked.first.id, 42);
      expect(linked.first.name, 'Checking');
      expect(linked.first.institution, 'Big Bank');
      expect(linked.first.accountType, 'Checking');
      expect(linked.first.createdAt, DateTime(2026, 11, 1));
      expect(linked.first.connectionId, 7);
      expect(linked.first.country, 'CA');
    });

    test('listConnections gets /connections and parses lastSyncedAt/lastSyncError as nullable',
        () async {
      http.Request? capturedRequest;
      final mockClient = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode([
            {
              'id': 1,
              'provider': 'simplefin',
              'created_at': '2026-10-01T00:00:00',
              'last_synced_at': '2026-11-01T00:00:00',
              'last_sync_error': null,
            },
            {
              'id': 2,
              'provider': 'simplefin',
              'created_at': '2026-10-15T00:00:00',
              'last_synced_at': null,
              'last_sync_error': 'Invalid token',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final connectionsApi = BackendConnectionsApi(apiClient);

      final connections = await connectionsApi.listConnections();

      expect(capturedRequest!.method, 'GET');
      expect(capturedRequest!.url.path, '/connections');
      expect(connections, hasLength(2));
      expect(connections.first.id, 1);
      expect(connections.first.provider, 'simplefin');
      expect(connections.first.createdAt, DateTime(2026, 10, 1));
      // The backend sends `last_synced_at` as naive UTC (no `Z`/offset
      // suffix); `Connection.fromJson` must parse it as UTC regardless —
      // `DateTime.utc(...)` is the instant this JSON actually represents.
      expect(connections.first.lastSyncedAt, DateTime.utc(2026, 11, 1));
      expect(connections.first.lastSyncedAt!.isUtc, isTrue);
      expect(connections.first.lastSyncError, isNull);
      expect(connections[1].lastSyncedAt, isNull);
      expect(connections[1].lastSyncError, 'Invalid token');
    });

    // Review Focus (Fix 10): a naive-UTC timestamp with no timezone marker
    // must not be silently reinterpreted as the viewer's local time.
    // Regression guard for the specific symptom described in the review —
    // a 14:00 UTC sync must convert to the correct local wall-clock time,
    // not display as "14:00" verbatim for every viewer regardless of
    // their timezone.
    test('listConnections parses last_synced_at as UTC so toLocal() converts it correctly',
        () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode([
            {
              'id': 1,
              'provider': 'simplefin',
              'created_at': '2026-11-01T00:00:00',
              'last_synced_at': '2026-11-29T14:00:00',
              'last_sync_error': null,
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final connectionsApi = BackendConnectionsApi(apiClient);

      final connections = await connectionsApi.listConnections();

      final parsed = connections.first.lastSyncedAt!;
      expect(parsed.isUtc, isTrue);
      expect(parsed.toUtc(), DateTime.utc(2026, 11, 29, 14, 0, 0));
      // `.toLocal()` must land on the correct instant converted to this
      // machine's own timezone — not "14:00" verbatim.
      final expectedLocal = DateTime.utc(2026, 11, 29, 14, 0, 0).toLocal();
      expect(parsed.toLocal(), expectedLocal);
    });

    test('syncNow posts to /connections/{id}/sync and parses the sync result', () async {
      http.Request? capturedRequest;
      final mockClient = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode({
            'last_synced_at': '2026-11-29T00:00:00',
            'last_sync_error': null,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final connectionsApi = BackendConnectionsApi(apiClient);

      final result = await connectionsApi.syncNow(1);

      expect(capturedRequest!.method, 'POST');
      expect(capturedRequest!.url.path, '/connections/1/sync');
      // Same naive-UTC parsing as `Connection.fromJson` — see Fix 10.
      expect(result.lastSyncedAt, DateTime.utc(2026, 11, 29));
      expect(result.lastSyncedAt!.isUtc, isTrue);
      expect(result.lastSyncError, isNull);
    });

    test('syncNow surfaces a failed sync via last_sync_error, not an exception', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'last_synced_at': null,
            'last_sync_error': 'Provider unavailable',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final connectionsApi = BackendConnectionsApi(apiClient);

      final result = await connectionsApi.syncNow(1);

      expect(result.lastSyncedAt, isNull);
      expect(result.lastSyncError, 'Provider unavailable');
    });
  });
}
