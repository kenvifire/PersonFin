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
class AnalysisScreen extends StatelessWidget {
  const AnalysisScreen({super.key});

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

  /// Section order: allocation drift chart, then period selector +
  /// attribution list (scoped to the selected period), then risk flags.
  Widget _buildLoaded(AnalysisProvider provider) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        AllocationDriftChart(series: provider.allocationHistory),
        const SizedBox(height: 24),
        PeriodSelector(selected: provider.period, onChanged: provider.setPeriod),
        const SizedBox(height: 12),
        AttributionList(items: provider.attributionItems, currency: provider.currency),
        const SizedBox(height: 24),
        const Text('Risk', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (provider.risk != null) RiskFlags(risk: provider.risk!, currency: provider.currency),
      ],
    );
  }
}
