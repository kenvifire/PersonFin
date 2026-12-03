import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/analysis_provider.dart';
import '../providers/dashboard_provider.dart' show LoadState;
import '../widgets/allocation_drift_chart.dart';
import '../widgets/attribution_list.dart';
import '../widgets/period_selector.dart';
import '../widgets/risk_flags.dart';
import '../widgets/sign_out_button.dart';

/// The app's third tab: allocation-drift history, period-scoped
/// attribution, and risk flags — all sourced from [AnalysisProvider].
///
/// Loading/error states follow `InsightsScreen`'s (and `DashboardScreen`'s)
/// pattern: a spinner while [LoadState.loading], and an error message plus
/// a Retry button on [LoadState.error].
class AnalysisScreen extends StatefulWidget {
  const AnalysisScreen({super.key});

  @override
  State<AnalysisScreen> createState() => _AnalysisScreenState();
}

class _AnalysisScreenState extends State<AnalysisScreen> {
  late final AnalysisProvider _provider;

  @override
  void initState() {
    super.initState();
    // A failed setPeriod() (Finding 4) leaves `state` at `loaded` and only
    // sets `errorMessage` — nothing in build() would otherwise show it.
    // Listening (rather than checking in build) fires once per failure,
    // including a repeat failure with the same message. A load()-level
    // failure (state == error) already has its own full-screen Retry UI,
    // so it's deliberately not re-shown here too. Mirrors
    // `DashboardScreen`'s/`InsightsScreen`'s identical pattern.
    _provider = context.read<AnalysisProvider>()..addListener(_onProviderChanged);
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
    final provider = context.watch<AnalysisProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Analysis'),
        actions: const [SignOutButton(), SizedBox(width: 8)],
      ),
      body: _buildBody(provider),
    );
  }

  Widget _buildBody(AnalysisProvider provider) {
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
        return _buildLoaded(provider);
    }
  }

  static const _sectionHeaderStyle = TextStyle(fontWeight: FontWeight.bold);

  /// Section order: allocation drift chart, then period selector +
  /// attribution list (scoped to the selected period), then risk flags —
  /// each under its own header, matching `InsightsScreen`'s convention
  /// (e.g. its "Allocation"/"To-dos" headers) so a lone "No concerns" or
  /// flag message isn't left with zero context about what section it's
  /// in.
  Widget _buildLoaded(AnalysisProvider provider) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Allocation Drift', style: _sectionHeaderStyle),
        const SizedBox(height: 8),
        AllocationDriftChart(series: provider.allocationHistory),
        const SizedBox(height: 24),
        const Text('Attribution', style: _sectionHeaderStyle),
        const SizedBox(height: 8),
        PeriodSelector(selected: provider.period, onChanged: provider.setPeriod),
        const SizedBox(height: 12),
        AttributionList(items: provider.attributionItems, currency: provider.currency),
        const SizedBox(height: 24),
        const Text('Risk', style: _sectionHeaderStyle),
        const SizedBox(height: 8),
        if (provider.risk != null) RiskFlags(risk: provider.risk!, currency: provider.currency),
      ],
    );
  }
}
