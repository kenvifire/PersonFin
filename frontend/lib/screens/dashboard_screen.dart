import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/dashboard.dart';
import '../providers/dashboard_provider.dart';
import '../services/document_picker_service.dart';
import '../services/image_picker_service.dart';
import '../widgets/account_breakdown_list.dart';
import '../widgets/currency_switcher.dart';
import '../widgets/drift_alert_banner.dart';
import '../widgets/group_summary_tiles.dart';
import '../widgets/grouped_trend_chart.dart';
import '../widgets/net_worth_hero.dart';
import '../widgets/sign_out_button.dart';

/// The app's landing screen: a hero net-worth figure, a trend sparkline, a
/// drift alert when allocations are off target, and a per-account
/// breakdown — all in the currently selected display currency.
class DashboardScreen extends StatefulWidget {
  final ImagePickerService imagePickerService;
  final DocumentPickerService documentPickerService;

  DashboardScreen({
    super.key,
    ImagePickerService? imagePickerService,
    DocumentPickerService? documentPickerService,
  })  : imagePickerService = imagePickerService ?? RealImagePickerService(),
        documentPickerService = documentPickerService ?? RealDocumentPickerService();

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  /// Display label for each of [groupByOptions], in the same order.
  static const Map<String, String> _groupByLabels = {
    'none': 'Total',
    'account': 'By Account',
    'asset_class': 'By Asset Class',
    'currency': 'By Currency',
  };

  late final DashboardProvider _provider;

  @override
  void initState() {
    super.initState();
    // A trend-fetch failure (Finding 2) leaves `state` at `loaded` and only
    // sets `errorMessage` — nothing in build() would otherwise show it.
    // Listening (rather than checking in build) fires once per failure,
    // including a repeat failure with the same message. A load()-level
    // failure (state == error) already has its own full-screen Retry UI,
    // so it's deliberately not re-shown here too.
    _provider = context.read<DashboardProvider>()..addListener(_onProviderChanged);
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    super.dispose();
  }

  void _onProviderChanged() {
    final message = _provider.errorMessage;
    if (_provider.state != LoadState.loaded || message == null) return;
    _provider.clearErrorMessage();
    _showError(message);
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<DashboardProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        actions: [
          CurrencySwitcher(currency: provider.currency, onChanged: provider.setCurrency),
          IconButton(
            tooltip: 'Connections',
            icon: const Icon(Icons.account_balance),
            onPressed: () => context.push('/connections'),
          ),
          const SignOutButton(),
          const SizedBox(width: 8),
        ],
      ),
      body: _buildBody(context, provider),
      // Two separate, clearly labeled buttons rather than one icon doing
      // double duty — a single small app-bar icon for "import a statement"
      // turned out to not be noticed at all next to the much more
      // prominent camera FAB.
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            heroTag: 'import-statement-fab',
            onPressed: () => _pickDocumentAndReview(context),
            icon: const Icon(Icons.upload_file),
            label: const Text('Statement'),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.extended(
            heroTag: 'add-screenshot-fab',
            onPressed: () => _pickAndReview(context),
            icon: const Icon(Icons.camera_alt),
            label: const Text('Screenshot'),
          ),
        ],
      ),
    );
  }

  /// Picks an image, synchronously (from the engine's perspective) in
  /// response to the FAB tap, and only then navigates to `/upload` with it
  /// — see `RealImagePickerService`'s doc comment for why the picker must
  /// be called from here rather than from the pushed screen's `initState`.
  Future<void> _pickAndReview(BuildContext context) async {
    final router = GoRouter.of(context);
    final picked = await widget.imagePickerService.pickImage();
    if (!context.mounted) return;
    if (picked != null) {
      router.push('/upload', extra: picked);
    }
  }

  /// Same shape as [_pickAndReview], for a PDF statement instead of a
  /// screenshot — the review screen and upload pipeline don't care which
  /// one produced the bytes/filename/mimeType it's handed.
  Future<void> _pickDocumentAndReview(BuildContext context) async {
    final router = GoRouter.of(context);
    final picked = await widget.documentPickerService.pickDocument();
    if (!context.mounted) return;
    if (picked != null) {
      router.push('/upload', extra: picked);
    }
  }

  Widget _buildBody(BuildContext context, DashboardProvider provider) {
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
        final data = provider.data!;
        // Review Focus: zero net worth / no holdings yet must render a
        // deliberate empty state, not a zero-filled chart or blank screen.
        if (data.netWorth == 0) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No accounts yet — add your first screenshot or PDF statement below',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return _buildLoaded(context, provider, data);
    }
  }

  Widget _buildLoaded(BuildContext context, DashboardProvider provider, DashboardData data) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(child: NetWorthHero(netWorth: data.netWorth, currency: provider.currency)),
        const SizedBox(height: 16),
        _buildGroupBySelector(provider),
        const SizedBox(height: 12),
        GroupedTrendChart(
          key: ValueKey(provider.groupBy),
          series: _visibleSeries(provider, data),
          currency: data.currency,
        ),
        if (provider.groupBy != 'none') ...[
          const SizedBox(height: 12),
          GroupSummaryTiles(series: _visibleSeries(provider, data), currency: data.currency),
        ],
        // Account filtering is only meaningful once the trend is already
        // split by account — in the other three modes there's nothing for
        // the chips to filter, so they're omitted entirely (v1 limitation).
        if (provider.groupBy == 'account') ...[
          const SizedBox(height: 12),
          _buildAccountFilterChips(provider, data),
        ],
        if (provider.drift.isNotEmpty) ...[
          const SizedBox(height: 16),
          DriftAlertBanner(drift: provider.drift, onTap: () => context.go('/insights')),
        ],
        const SizedBox(height: 16),
        AccountBreakdownList(data: data),
      ],
    );
  }

  /// The trend series the chart should actually render: all of
  /// `provider.groupedTrend.series` normally, or — while `groupBy ==
  /// 'account'` and one or more account chips are selected — only the
  /// series whose key matches a selected account's *name*. Series in
  /// `group_by=account` mode are keyed by account name (a `String`) while
  /// `selectedAccountIds` holds account ids (`int`s), so the match goes
  /// through `data.accounts` to map id -> name. Two accounts sharing the
  /// same name is a known, accepted limitation, not handled here.
  List<TrendSeries> _visibleSeries(DashboardProvider provider, DashboardData data) {
    final series = provider.groupedTrend?.series ?? [];
    if (provider.groupBy != 'account' || provider.selectedAccountIds.isEmpty) {
      return series;
    }
    final selectedNames = {
      for (final account in data.accounts)
        if (provider.selectedAccountIds.contains(account.accountId)) account.name,
    };
    return [for (final s in series) if (selectedNames.contains(s.key)) s];
  }

  /// A segmented pill control for [groupByOptions], driving
  /// `provider.setGroupBy` on selection.
  Widget _buildGroupBySelector(DashboardProvider provider) {
    return SegmentedButton<String>(
      segments: [
        for (final option in groupByOptions)
          ButtonSegment(value: option, label: Text(_groupByLabels[option] ?? option)),
      ],
      selected: {provider.groupBy},
      showSelectedIcon: false,
      onSelectionChanged: (selection) => provider.setGroupBy(selection.first),
    );
  }

  /// `'All accounts'` plus one toggle chip per account, shown only while
  /// `provider.groupBy == 'account'`. Tapping `'All accounts'` clears any
  /// active per-account filter; tapping an account chip toggles it.
  Widget _buildAccountFilterChips(DashboardProvider provider, DashboardData data) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilterChip(
          label: const Text('All accounts'),
          selected: provider.selectedAccountIds.isEmpty,
          onSelected: (_) {
            for (final accountId in [...provider.selectedAccountIds]) {
              provider.toggleAccountFilter(accountId);
            }
          },
        ),
        for (final account in data.accounts)
          FilterChip(
            label: Text(account.name),
            selected: provider.selectedAccountIds.contains(account.accountId),
            onSelected: (_) => provider.toggleAccountFilter(account.accountId),
          ),
      ],
    );
  }
}
