import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/api/api_client.dart';
import 'package:personfin/models/connection.dart';
import 'package:personfin/providers/connections_provider.dart';
import 'package:personfin/providers/dashboard_provider.dart' show LoadState;

import '../fakes.dart';

void main() {
  group('ConnectionsProvider', () {
    test('load() populates connections from the API', () async {
      final api = FakeConnectionsApi();
      final provider = ConnectionsProvider(connectionsApi: api);

      await provider.load();

      expect(provider.state, LoadState.loaded);
      expect(provider.connections, hasLength(1));
      expect(provider.connections.first.provider, 'simplefin');
      expect(provider.errorMessage, isNull);
    });

    test('load() sets state to error with the ApiException message on a thrown ApiException',
        () async {
      final api = FakeConnectionsApi(listError: ApiException(503, 'Connections unavailable'));
      final provider = ConnectionsProvider(connectionsApi: api);

      await provider.load();

      expect(provider.state, LoadState.error);
      expect(provider.errorMessage, 'Connections unavailable');
    });

    test('beginConnectFlow() moves to enteringToken and clears any previous discovered data',
        () async {
      final provider = ConnectionsProvider(connectionsApi: FakeConnectionsApi());

      provider.beginConnectFlow();

      expect(provider.connectState, ConnectFlowState.enteringToken);
      expect(provider.discoveredAccounts, isEmpty);
      expect(provider.connectErrorMessage, isNull);
    });

    test('startConnection() claims the setup token and exposes the discovered accounts',
        () async {
      final api = FakeConnectionsApi();
      final provider = ConnectionsProvider(connectionsApi: api);
      provider.beginConnectFlow();

      await provider.startConnection('setup-token-abc');

      expect(api.lastSetupToken, 'setup-token-abc');
      expect(provider.connectState, ConnectFlowState.discovered);
      expect(provider.discoveredAccounts, hasLength(1));
      expect(provider.discoveredAccounts.first.externalAccountId, 'ext-1');
    });

    test('startConnection() failure sets connectState to error with connectErrorMessage',
        () async {
      final api = FakeConnectionsApi(createError: ApiException(422, 'Invalid setup token'));
      final provider = ConnectionsProvider(connectionsApi: api);
      provider.beginConnectFlow();

      await provider.startConnection('bad-token');

      expect(provider.connectState, ConnectFlowState.error);
      expect(provider.connectErrorMessage, 'Invalid setup token');
    });

    test('startConnection() then confirmLink() calls linkAccounts with the right connectionId',
        () async {
      final api = FakeConnectionsApi(
        fixedCreateResult: (
          connectionId: 7,
          accounts: [DiscoveredAccount(externalAccountId: 'ext-9', name: 'Savings', currency: 'CAD', balance: 500.0)],
        ),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      provider.beginConnectFlow();
      await provider.startConnection('setup-token-xyz');

      final selections = [
        LinkAccountSelection(
          externalAccountId: 'ext-9',
          name: 'Savings',
          institution: 'Big Bank',
          accountType: 'savings',
          country: 'CA',
        ),
      ];
      await provider.confirmLink(selections);

      expect(api.lastLinkConnectionId, 7);
      expect(api.lastSelections, selections);
      expect(provider.connectState, ConnectFlowState.idle);
      expect(provider.discoveredAccounts, isEmpty);
      // confirmLink reloads the connections list on success.
      expect(api.listCallCount, 1);
      expect(provider.state, LoadState.loaded);
    });

    test('confirmLink() failure sets connectState to error and keeps discoveredAccounts intact',
        () async {
      final api = FakeConnectionsApi(linkError: ApiException(500, 'Link failed'));
      final provider = ConnectionsProvider(connectionsApi: api);
      provider.beginConnectFlow();
      await provider.startConnection('setup-token-xyz');
      final discovered = provider.discoveredAccounts;

      await provider.confirmLink([
        LinkAccountSelection(
          externalAccountId: 'ext-1',
          name: 'Checking',
          institution: 'Big Bank',
          accountType: 'checking',
          country: 'CA',
        ),
      ]);

      expect(provider.connectState, ConnectFlowState.error);
      expect(provider.connectErrorMessage, 'Link failed');
      expect(provider.discoveredAccounts, discovered);
      expect(api.listCallCount, 0);
    });

    test('cancelConnectFlow() resets the connect flow state to idle from any step', () async {
      final provider = ConnectionsProvider(connectionsApi: FakeConnectionsApi());
      provider.beginConnectFlow();
      await provider.startConnection('setup-token-abc');
      expect(provider.connectState, ConnectFlowState.discovered);

      provider.cancelConnectFlow();

      expect(provider.connectState, ConnectFlowState.idle);
      expect(provider.discoveredAccounts, isEmpty);
      expect(provider.connectErrorMessage, isNull);
    });

    test('retryFromError() returns to discovered after a confirmLink failure', () async {
      final api = FakeConnectionsApi(linkError: ApiException(500, 'Link failed'));
      final provider = ConnectionsProvider(connectionsApi: api);
      provider.beginConnectFlow();
      await provider.startConnection('setup-token-abc');
      await provider.confirmLink([]);
      expect(provider.connectState, ConnectFlowState.error);

      provider.retryFromError();

      expect(provider.connectState, ConnectFlowState.discovered);
      expect(provider.discoveredAccounts, isNotEmpty);
    });

    test('retryFromError() returns to enteringToken after a startConnection failure', () async {
      final api = FakeConnectionsApi(createError: ApiException(422, 'Invalid setup token'));
      final provider = ConnectionsProvider(connectionsApi: api);
      provider.beginConnectFlow();
      await provider.startConnection('bad-token');
      expect(provider.connectState, ConnectFlowState.error);

      provider.retryFromError();

      expect(provider.connectState, ConnectFlowState.enteringToken);
    });

    test('syncNow() reloads the connection with its updated last_synced_at/last_sync_error',
        () async {
      final api = FakeConnectionsApi(
        fixedSyncResult: ConnectionSyncResult(lastSyncedAt: DateTime(2026, 11, 29), lastSyncError: null),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();
      final before = provider.connections.first;

      await provider.syncNow(before.id);

      expect(api.lastSyncedConnectionId, before.id);
      final updated = provider.connections.firstWhere((c) => c.id == before.id);
      expect(updated.lastSyncedAt, DateTime(2026, 11, 29));
      expect(updated.lastSyncError, isNull);
      // The rest of the connection's fields are preserved.
      expect(updated.provider, before.provider);
      expect(updated.createdAt, before.createdAt);
    });

    test('syncNow() surfaces a failed sync via last_sync_error, not an exception', () async {
      final api = FakeConnectionsApi(
        fixedSyncResult: ConnectionSyncResult(lastSyncedAt: null, lastSyncError: 'Provider unavailable'),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();
      final before = provider.connections.first;

      await provider.syncNow(before.id);

      final updated = provider.connections.firstWhere((c) => c.id == before.id);
      expect(updated.lastSyncError, 'Provider unavailable');
    });

    test('syncNow() sets errorMessage when the sync request itself throws, without touching '
        'connections', () async {
      final api = FakeConnectionsApi(syncError: ApiException(500, 'Sync request failed'));
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();
      final before = provider.connections.first;

      await provider.syncNow(before.id);

      expect(provider.errorMessage, 'Sync request failed');
      expect(provider.connections.first, same(before));
    });

    test('reset() clears connections/connect-flow state and returns state to loading', () async {
      final provider = ConnectionsProvider(connectionsApi: FakeConnectionsApi());
      await provider.load();
      provider.beginConnectFlow();
      await provider.startConnection('setup-token-abc');
      expect(provider.connectState, ConnectFlowState.discovered);
      var notified = 0;
      provider.addListener(() => notified++);

      provider.reset();

      expect(provider.state, LoadState.loading);
      expect(provider.connections, isEmpty);
      expect(provider.errorMessage, isNull);
      expect(provider.connectState, ConnectFlowState.idle);
      expect(provider.discoveredAccounts, isEmpty);
      expect(provider.connectErrorMessage, isNull);
      expect(notified, 1);
    });

    test('a load() still in flight when reset() is called does not write its result afterwards',
        () async {
      final api = GatedConnectionsApi();
      final provider = ConnectionsProvider(connectionsApi: api);

      final pending = provider.load();
      provider.reset();
      api.gate.complete();
      await pending;

      expect(provider.state, LoadState.loading);
      expect(provider.connections, isEmpty);
    });

    // Review Focus: a sync still in flight when the session ends (sign-out,
    // or a 401 anywhere else triggering reset()) must not let its response
    // land afterwards and overwrite whatever `connections` holds for the
    // new session — mirrors `DashboardProvider.refreshDrift`'s identical
    // `_generation` guard.
    test('a syncNow() still in flight when reset() is called does not write its result afterwards',
        () async {
      final api = GatedConnectionsApi();
      api.gate.complete(); // Only syncNow's gate matters for this test.
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();
      final connectionId = provider.connections.first.id;

      final pending = provider.syncNow(connectionId);
      provider.reset();
      api.syncGate.complete();
      await pending;

      expect(provider.state, LoadState.loading);
      expect(provider.connections, isEmpty);
    });

    // Review Focus (Fix 7): `startConnection()` had the same missing
    // `_generation` guard as `syncNow()` (fixed above in Task 8's own
    // review round), but with higher stakes — a response landing after
    // `reset()` would write `discoveredAccounts` (another bank's real
    // account names/balances) and `connectState` into the now-reset
    // provider, visible to the next user who signs in on this browser.
    test(
        'a startConnection() still in flight when reset() is called does not write its result '
        'afterwards',
        () async {
      final api = GatedConnectionsApi();
      final provider = ConnectionsProvider(connectionsApi: api);
      provider.beginConnectFlow();

      final pending = provider.startConnection('setup-token-abc');
      provider.reset();
      api.createGate.complete();
      await pending;

      expect(provider.connectState, ConnectFlowState.idle);
      expect(provider.discoveredAccounts, isEmpty);
    });
  });
}
