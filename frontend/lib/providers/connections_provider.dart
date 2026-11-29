import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/connections_api.dart';
import '../models/connection.dart';
import 'dashboard_provider.dart' show LoadState;

/// Steps of the connect-a-bank flow, driven by [ConnectionsProvider] and
/// rendered by `ConnectionsScreen`:
///
/// - [idle]: no flow in progress — the screen shows the connections list.
/// - [enteringToken]: the user is entering a SimpleFIN setup token.
/// - [discovering]: [ConnectionsProvider.startConnection] is in flight.
/// - [discovered]: the token was claimed; [ConnectionsProvider.discoveredAccounts]
///   holds the balances the user can choose to link.
/// - [linking]: [ConnectionsProvider.confirmLink] is in flight.
/// - [error]: either step failed; [ConnectionsProvider.connectErrorMessage]
///   holds why, and [ConnectionsProvider.retryFromError] goes back to the
///   right prior step.
enum ConnectFlowState { idle, enteringToken, discovering, discovered, linking, error }

/// Loads the user's bank connections and drives the connect-a-bank flow:
/// claim a SimpleFIN setup token ([startConnection]), review the discovered
/// balances it returns, and link the ones the user wants to keep as real
/// `Account`s ([confirmLink]).
class ConnectionsProvider extends ChangeNotifier {
  final ConnectionsApiBase _connectionsApi;

  ConnectionsProvider({required ConnectionsApiBase connectionsApi}) : _connectionsApi = connectionsApi;

  LoadState state = LoadState.loading;
  List<Connection> connections = [];
  String? errorMessage;

  ConnectFlowState connectState = ConnectFlowState.idle;
  List<DiscoveredAccount> discoveredAccounts = [];
  String? connectErrorMessage;

  /// Set by a successful [startConnection]; consumed by [confirmLink]. Not
  /// exposed directly — the screen only ever needs [discoveredAccounts].
  int? _pendingConnectionId;

  /// Bumped by [reset]; see `DashboardProvider._generation`.
  int _generation = 0;

  /// Fetches all connections. On success, updates [connections] and sets
  /// [state] to [LoadState.loaded]. If the request throws an
  /// [ApiException], sets [errorMessage] to its message and [state] to
  /// [LoadState.error].
  Future<void> load() async {
    final generation = _generation;
    try {
      final loaded = await _connectionsApi.listConnections();
      if (generation != _generation) return;
      connections = loaded;
      errorMessage = null;
      state = LoadState.loaded;
    } on ApiException catch (e) {
      if (generation != _generation) return;
      errorMessage = e.message;
      state = LoadState.error;
    }
    notifyListeners();
  }

  /// Returns to the initial, empty `loading` state and abandons any
  /// in-progress connect flow — called when the session ends, so neither a
  /// stale error nor the previous user's connections survive into the next
  /// sign-in (see `DashboardProvider.reset`).
  void reset() {
    _generation++;
    state = LoadState.loading;
    connections = [];
    errorMessage = null;
    connectState = ConnectFlowState.idle;
    discoveredAccounts = [];
    connectErrorMessage = null;
    _pendingConnectionId = null;
    notifyListeners();
  }

  /// Starts the connect-a-bank flow at its first step: the setup-token
  /// entry form.
  void beginConnectFlow() {
    connectState = ConnectFlowState.enteringToken;
    connectErrorMessage = null;
    discoveredAccounts = [];
    _pendingConnectionId = null;
    notifyListeners();
  }

  /// Abandons the connect-a-bank flow at any step, returning to
  /// [ConnectFlowState.idle] without affecting [connections].
  void cancelConnectFlow() {
    connectState = ConnectFlowState.idle;
    connectErrorMessage = null;
    discoveredAccounts = [];
    _pendingConnectionId = null;
    notifyListeners();
  }

  /// Claims [setupToken]. On success, exposes the discovered balances via
  /// [discoveredAccounts] and moves to [ConnectFlowState.discovered]. On a
  /// thrown [ApiException], sets [connectErrorMessage] and moves to
  /// [ConnectFlowState.error].
  ///
  /// Guarded by [_generation] (captured before the request, checked after
  /// it resolves — same pattern as [syncNow]): if the user signs out while
  /// this claim is in flight, the response (which can carry another
  /// bank's real account names/balances via [discoveredAccounts]) must
  /// never be written into the now-reset provider, where the next user to
  /// sign in on this browser could see it.
  Future<void> startConnection(String setupToken) async {
    final generation = _generation;
    connectState = ConnectFlowState.discovering;
    connectErrorMessage = null;
    notifyListeners();
    try {
      final result = await _connectionsApi.createConnection(setupToken);
      if (generation != _generation) return;
      _pendingConnectionId = result.connectionId;
      discoveredAccounts = result.accounts;
      connectState = ConnectFlowState.discovered;
    } on ApiException catch (e) {
      if (generation != _generation) return;
      connectErrorMessage = e.message;
      connectState = ConnectFlowState.error;
    }
    notifyListeners();
  }

  /// Links [selections] (a subset of [discoveredAccounts], each carrying
  /// the user-supplied name/institution/accountType/country) to the
  /// connection claimed by the last [startConnection] call. On success,
  /// returns to [ConnectFlowState.idle] and reloads [connections]. A
  /// thrown [ApiException] sets [connectErrorMessage] and moves to
  /// [ConnectFlowState.error], leaving [discoveredAccounts] (and the
  /// pending connection) intact so the user can retry via
  /// [retryFromError] without re-entering the setup token.
  ///
  /// Does nothing if called outside the flow (no pending connection) —
  /// defensive only; the screen never calls this before a successful
  /// [startConnection].
  ///
  /// Guarded by [_generation] (same pattern as [startConnection]/
  /// [syncNow]): lower stakes than [startConnection] since this only
  /// writes [connections] (via [load]) on success, but the same class of
  /// bug — a response landing after sign-out must not write into the
  /// reset provider.
  Future<void> confirmLink(List<LinkAccountSelection> selections) async {
    final connectionId = _pendingConnectionId;
    if (connectionId == null) return;
    final generation = _generation;
    connectState = ConnectFlowState.linking;
    notifyListeners();
    try {
      await _connectionsApi.linkAccounts(connectionId, selections);
      if (generation != _generation) return;
      connectState = ConnectFlowState.idle;
      discoveredAccounts = [];
      connectErrorMessage = null;
      _pendingConnectionId = null;
      await load();
    } on ApiException catch (e) {
      if (generation != _generation) return;
      connectErrorMessage = e.message;
      connectState = ConnectFlowState.error;
      notifyListeners();
    }
  }

  /// Backs out of [ConnectFlowState.error] to whichever step can be
  /// retried without losing work: [ConnectFlowState.discovered] when a
  /// [confirmLink] failure left [discoveredAccounts] populated, or
  /// [ConnectFlowState.enteringToken] when a [startConnection] failure left
  /// it empty.
  void retryFromError() {
    connectErrorMessage = null;
    connectState =
        discoveredAccounts.isNotEmpty ? ConnectFlowState.discovered : ConnectFlowState.enteringToken;
    notifyListeners();
  }

  /// Triggers a manual sync for [connectionId] and, on success, updates
  /// that connection's `lastSyncedAt`/`lastSyncError` in [connections] in
  /// place with the result — a failed *sync run* (as opposed to a failed
  /// *request*) is reported this way, not as a thrown exception (mirrors
  /// `BackendConnectionsApi.syncNow`'s doc comment). A thrown
  /// [ApiException] (the sync request itself failed) sets [errorMessage]
  /// instead, leaving [connections] untouched.
  ///
  /// Guarded by [_generation] (captured before the request, checked after
  /// it resolves — see `DashboardProvider.refreshDrift`'s identical
  /// pattern): a response that lands after [reset] (e.g. the user signed
  /// out while this sync was in flight) must never overwrite whatever
  /// [connections] holds for the new session.
  Future<void> syncNow(int connectionId) async {
    final generation = _generation;
    try {
      final result = await _connectionsApi.syncNow(connectionId);
      if (generation != _generation) return;
      connections = [
        for (final connection in connections)
          if (connection.id == connectionId)
            Connection(
              id: connection.id,
              provider: connection.provider,
              createdAt: connection.createdAt,
              lastSyncedAt: result.lastSyncedAt,
              lastSyncError: result.lastSyncError,
            )
          else
            connection,
      ];
      errorMessage = null;
    } on ApiException catch (e) {
      if (generation != _generation) return;
      errorMessage = e.message;
    }
    notifyListeners();
  }

  /// Marks a failed [syncNow]'s [errorMessage] as shown, without
  /// notifying — called by the screen right after it surfaces the
  /// message, mirroring `DashboardProvider.clearErrorMessage`.
  void clearErrorMessage() {
    errorMessage = null;
  }
}
