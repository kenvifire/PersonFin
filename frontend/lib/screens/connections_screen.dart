import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/connection.dart';
import '../providers/analysis_provider.dart';
import '../providers/connections_provider.dart';
import '../providers/dashboard_provider.dart';

/// Lists the user's bank connections (provider, last-synced/error status, a
/// "Sync now" button per row) and hosts the connect-a-bank flow: tapping
/// "Connect a bank" walks through entering a SimpleFIN setup token,
/// reviewing the discovered balances it returns, and confirming which ones
/// to link as real `Account`s. The flow's state lives entirely in
/// [ConnectionsProvider] ([ConnectFlowState]); this widget only renders it
/// and owns the text-editing controllers for the two in-progress steps.
class ConnectionsScreen extends StatefulWidget {
  const ConnectionsScreen({super.key});

  @override
  State<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

class _ConnectionsScreenState extends State<ConnectionsScreen> {
  final _setupTokenController = TextEditingController();
  final _institutionController = TextEditingController();
  final _countryController = TextEditingController();

  /// External account ids the user has chosen to link, from the current
  /// [ConnectionsProvider.discoveredAccounts].
  final Set<String> _selectedExternalIds = {};
  final Map<String, TextEditingController> _nameControllers = {};
  final Map<String, TextEditingController> _accountTypeControllers = {};

  /// True once [_nameControllers]/[_accountTypeControllers] have been
  /// seeded for the current [ConnectFlowState.discovered] step — reset to
  /// false whenever the provider leaves that step, so the next
  /// [ConnectFlowState.discovered] (a fresh `startConnection` call) seeds
  /// fresh controllers instead of reusing stale ones.
  bool _discoveredFormInitialized = false;

  late ConnectionsProvider _provider;

  @override
  void initState() {
    super.initState();
    _provider = context.read<ConnectionsProvider>()..addListener(_onProviderChanged);
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    _setupTokenController.dispose();
    _institutionController.dispose();
    _countryController.dispose();
    for (final controller in _nameControllers.values) {
      controller.dispose();
    }
    for (final controller in _accountTypeControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Surfaces a failed [ConnectionsProvider.syncNow] request (the sync
  /// *request* failing, not the sync *run* — see that method's doc
  /// comment) as a SnackBar, mirroring `DashboardScreen`'s handling of its
  /// own background-fetch failures.
  ///
  /// Guarded by `state != LoadState.loaded` (mirrors
  /// `DashboardScreen._onProviderChanged`'s identical guard): without it,
  /// a failed [ConnectionsProvider.load] notifies with [errorMessage] set
  /// and `state == LoadState.error`, and this listener would immediately
  /// clear that message as if it were a background-fetch failure — so the
  /// full-screen error view (`_buildConnectionsList`'s `LoadState.error`
  /// case) would then read a `null` message and fall back to the generic
  /// "Something went wrong" instead of the real error.
  void _onProviderChanged() {
    final message = _provider.errorMessage;
    if (_provider.state != LoadState.loaded || message == null) return;
    _provider.clearErrorMessage();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ConnectionsProvider>();

    if (provider.connectState == ConnectFlowState.discovered && !_discoveredFormInitialized) {
      _initDiscoveredForm(provider.discoveredAccounts);
      _discoveredFormInitialized = true;
    } else if (provider.connectState != ConnectFlowState.discovered) {
      _discoveredFormInitialized = false;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Connections')),
      body: _buildBody(context, provider),
      floatingActionButton: provider.connectState == ConnectFlowState.idle
          ? FloatingActionButton.extended(
              onPressed: () {
                _setupTokenController.clear();
                provider.beginConnectFlow();
              },
              icon: const Icon(Icons.add_link),
              label: const Text('Connect a bank'),
            )
          : null,
    );
  }

  void _initDiscoveredForm(List<DiscoveredAccount> accounts) {
    for (final controller in _nameControllers.values) {
      controller.dispose();
    }
    for (final controller in _accountTypeControllers.values) {
      controller.dispose();
    }
    _nameControllers.clear();
    _accountTypeControllers.clear();
    _selectedExternalIds
      ..clear()
      // A negative balance (a liability account — credit card, line of
      // credit) isn't supported yet (see `sync_runner.py`'s negative-
      // balance handling): don't pre-select it, so a user who doesn't
      // notice the "not supported yet" label doesn't try to link one by
      // default.
      ..addAll(accounts.where((account) => account.balance >= 0).map((account) => account.externalAccountId));
    for (final account in accounts) {
      _nameControllers[account.externalAccountId] = TextEditingController(text: account.name);
      _accountTypeControllers[account.externalAccountId] = TextEditingController();
    }
    _institutionController.clear();
    _countryController.clear();
  }

  Widget _buildBody(BuildContext context, ConnectionsProvider provider) {
    switch (provider.connectState) {
      case ConnectFlowState.idle:
        return _buildConnectionsList(provider);
      case ConnectFlowState.enteringToken:
        return _buildTokenEntry(provider);
      case ConnectFlowState.discovering:
      case ConnectFlowState.linking:
        return const Center(child: CircularProgressIndicator());
      case ConnectFlowState.discovered:
        return _buildDiscoveredForm(provider);
      case ConnectFlowState.error:
        return _buildConnectError(provider);
    }
  }

  Widget _buildConnectionsList(ConnectionsProvider provider) {
    switch (provider.state) {
      case LoadState.loading:
        return const Center(child: CircularProgressIndicator());
      case LoadState.error:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  provider.errorMessage ?? 'Something went wrong',
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton(onPressed: provider.load, child: const Text('Retry')),
            ],
          ),
        );
      case LoadState.loaded:
        if (provider.connections.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No bank connections yet — tap "Connect a bank" below to add one.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final connection in provider.connections) _buildConnectionTile(provider, connection),
          ],
        );
    }
  }

  Widget _buildConnectionTile(ConnectionsProvider provider, Connection connection) {
    return Card(
      key: ValueKey(connection.id),
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        title: Text(connection.provider),
        subtitle: Text(
          _statusText(connection),
          style: connection.lastSyncError != null ? const TextStyle(color: Colors.red) : null,
        ),
        trailing: ElevatedButton(
          onPressed: () => _onSyncNow(provider, connection.id),
          child: const Text('Sync now'),
        ),
      ),
    );
  }

  /// Triggers a manual sync and, only if the *request* succeeded AND the
  /// sync *run* actually created new data (`last_sync_error` came back
  /// null — a failed sync run, or a failed request, leaves nothing new
  /// for the dashboard to reflect), reloads [DashboardProvider] so the
  /// dashboard's net worth/staleness pick up the new snapshot(s) without
  /// waiting for an unrelated navigation to trigger a reload.
  ///
  /// Can't tell success from failure via `provider.errorMessage` here —
  /// `_onProviderChanged` (this screen's own listener) already clears it
  /// synchronously, inside `syncNow`'s own `notifyListeners()` call,
  /// before this `await` even returns. Instead, [before] is the exact
  /// [Connection] object `syncNow` either leaves untouched (the request
  /// itself failed — see `ConnectionsProvider.syncNow`'s doc comment) or
  /// replaces with a new instance (the request succeeded, whether or not
  /// the sync *run* itself then recorded a `last_sync_error`).
  Future<void> _onSyncNow(ConnectionsProvider provider, int connectionId) async {
    // Captured before the `await`, same as `_onConfirmLink` below — using
    // `context` again after an `await`, even behind a `mounted` check,
    // trips `use_build_context_synchronously`.
    final dashboardProvider = context.read<DashboardProvider>();
    final analysisProvider = context.read<AnalysisProvider>();
    final before = provider.connections.firstWhere((c) => c.id == connectionId);
    await provider.syncNow(connectionId);
    if (!mounted) return;
    final after = provider.connections.firstWhere((c) => c.id == connectionId, orElse: () => before);
    if (!identical(after, before) && after.lastSyncError == null) {
      await dashboardProvider.load();
      await analysisProvider.load();
    }
  }

  String _statusText(Connection connection) {
    if (connection.lastSyncError != null) {
      return 'Error: ${connection.lastSyncError}';
    }
    if (connection.lastSyncedAt == null) {
      return 'Never synced';
    }
    // `lastSyncedAt` is parsed as UTC (see `Connection.fromJson`); convert
    // to the viewer's local time before formatting, so e.g. a 14:00 UTC
    // sync displays as the viewer's actual local time, not "14:00"
    // regardless of timezone.
    return 'Last synced: ${DateFormat('yyyy-MM-dd HH:mm').format(connection.lastSyncedAt!.toLocal())}';
  }

  Widget _buildTokenEntry(ConnectionsProvider provider) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _setupTokenController,
              decoration: const InputDecoration(labelText: 'Setup token'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ElevatedButton(
                  onPressed: _setupTokenController.text.trim().isEmpty
                      ? null
                      : () => provider.startConnection(_setupTokenController.text.trim()),
                  child: const Text('Continue'),
                ),
                const SizedBox(width: 16),
                OutlinedButton(onPressed: provider.cancelConnectFlow, child: const Text('Cancel')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiscoveredForm(ConnectionsProvider provider) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Institution details', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        TextField(
          controller: _institutionController,
          decoration: const InputDecoration(labelText: 'Institution'),
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          controller: _countryController,
          decoration: const InputDecoration(labelText: 'Country'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        const Text('Discovered accounts', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        for (final account in provider.discoveredAccounts) _buildDiscoveredAccountRow(account),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: ElevatedButton(
                onPressed: _isConfirmEnabled() ? () => _onConfirmLink(provider) : null,
                child: const Text('Confirm'),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: OutlinedButton(onPressed: provider.cancelConnectFlow, child: const Text('Cancel')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDiscoveredAccountRow(DiscoveredAccount account) {
    final selected = _selectedExternalIds.contains(account.externalAccountId);
    // SimpleFIN reports liability balances (credit cards, lines of
    // credit) as negative; the backend doesn't support linking them yet
    // (see `sync_runner.py`'s negative-balance handling) — disabled
    // rather than hidden, so the user can still see the account exists
    // and understands why it can't be linked.
    final unsupported = account.balance < 0;
    return Card(
      key: ValueKey(account.externalAccountId),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                '${account.name} · ${account.currency} ${account.balance.toStringAsFixed(2)}',
              ),
              subtitle: unsupported
                  ? const Text(
                      "Not supported yet — liability accounts (negative balance) can't be linked",
                      style: TextStyle(color: Colors.orange),
                    )
                  : null,
              value: unsupported ? false : selected,
              onChanged: unsupported
                  ? null
                  : (value) => setState(() {
                        if (value ?? false) {
                          _selectedExternalIds.add(account.externalAccountId);
                        } else {
                          _selectedExternalIds.remove(account.externalAccountId);
                        }
                      }),
            ),
            if (selected && !unsupported)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Column(
                  children: [
                    TextField(
                      controller: _nameControllers[account.externalAccountId],
                      decoration: const InputDecoration(labelText: 'Account name'),
                      onChanged: (_) => setState(() {}),
                    ),
                    TextField(
                      controller: _accountTypeControllers[account.externalAccountId],
                      decoration: const InputDecoration(labelText: 'Account type'),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  bool _isConfirmEnabled() {
    if (_institutionController.text.trim().isEmpty) return false;
    if (_countryController.text.trim().isEmpty) return false;
    if (_selectedExternalIds.isEmpty) return false;
    for (final externalId in _selectedExternalIds) {
      if ((_nameControllers[externalId]?.text.trim() ?? '').isEmpty) return false;
      if ((_accountTypeControllers[externalId]?.text.trim() ?? '').isEmpty) return false;
    }
    return true;
  }

  Future<void> _onConfirmLink(ConnectionsProvider provider) async {
    // Captured before the `await` — see `_onSyncNow`'s doc comment.
    final dashboardProvider = context.read<DashboardProvider>();
    final analysisProvider = context.read<AnalysisProvider>();
    final institution = _institutionController.text.trim();
    final country = _countryController.text.trim();
    final selections = [
      for (final account in provider.discoveredAccounts)
        if (_selectedExternalIds.contains(account.externalAccountId))
          LinkAccountSelection(
            externalAccountId: account.externalAccountId,
            name: _nameControllers[account.externalAccountId]!.text.trim(),
            institution: institution,
            accountType: _accountTypeControllers[account.externalAccountId]!.text.trim(),
            country: country,
          ),
    ];
    await provider.confirmLink(selections);
    if (!mounted) return;
    // `confirmLink` only returns to `idle` on success (a failure moves to
    // `ConnectFlowState.error` instead — see its doc comment); newly
    // linked accounts change net worth, so the dashboard must pick them
    // up without waiting for an unrelated navigation to trigger a reload.
    if (provider.connectState == ConnectFlowState.idle) {
      await dashboardProvider.load();
      await analysisProvider.load();
    }
  }

  Widget _buildConnectError(ConnectionsProvider provider) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              provider.connectErrorMessage ?? 'Something went wrong',
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ElevatedButton(onPressed: provider.retryFromError, child: const Text('Back')),
              const SizedBox(width: 16),
              OutlinedButton(onPressed: provider.cancelConnectFlow, child: const Text('Cancel')),
            ],
          ),
        ],
      ),
    );
  }
}
