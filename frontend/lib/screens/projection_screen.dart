import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/projection.dart';
import '../providers/projection_provider.dart';
import '../theme.dart';

/// The forward-projection screen, pushed from an Insights action item:
/// shows a three-segment chart (solid history, two dashed projected paths
/// — "if unchanged" and "if you follow this suggestion") over a
/// selectable horizon (1/5/10 years), plus the reasoning and disclaimer
/// behind it.
///
/// A fresh [ProjectionProvider] is created per visit by the route (see
/// `router.dart`) and read here via `context.watch`.
class ProjectionScreen extends StatelessWidget {
  final String suggestion;

  const ProjectionScreen({super.key, required this.suggestion});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ProjectionProvider>();

    return Scaffold(
      appBar: AppBar(title: const Text('Projection')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(suggestion),
            ),
          ),
          const SizedBox(height: 16),
          _HorizonControl(provider: provider),
          const SizedBox(height: 16),
          _buildBody(provider),
        ],
      ),
    );
  }

  Widget _buildBody(ProjectionProvider provider) {
    switch (provider.state) {
      case ProjectionState.loading:
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(child: CircularProgressIndicator()),
        );
      case ProjectionState.error:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 48),
          child: Center(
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
          ),
        );
      case ProjectionState.loaded:
        return _LoadedProjection(data: provider.data!);
    }
  }
}

/// The 1Y/5Y/10Y tappable segments, highlighting [ProjectionProvider.horizonYears].
class _HorizonControl extends StatelessWidget {
  final ProjectionProvider provider;

  const _HorizonControl({required this.provider});

  static const _horizons = [1, 5, 10];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final horizon in _horizons)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: _HorizonTab(
              label: '${horizon}Y',
              selected: provider.horizonYears == horizon,
              onTap: () => provider.setHorizon(horizon),
            ),
          ),
      ],
    );
  }
}

class _HorizonTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _HorizonTab({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? kColorAccent : kColorChipBackground,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: kColorBorder),
        ),
        child: Text(
          label,
          style: TextStyle(color: selected ? kColorBackground : kColorTextPrimary),
        ),
      ),
    );
  }
}

/// The chart, reasoning, headline numbers, and disclaimer for a loaded
/// [ProjectionResult].
class _LoadedProjection extends StatelessWidget {
  final ProjectionResult data;

  const _LoadedProjection({required this.data});

  @override
  Widget build(BuildContext context) {
    final history = data.history;
    final unchangedPath = data.unchangedPath;
    final suggestedPath = data.suggestedPath;
    final anchor = history.isNotEmpty ? history.last.value : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 240,
          child: LineChart(
            LineChartData(
              titlesData: const FlTitlesData(show: false),
              gridData: const FlGridData(show: false),
              borderData: FlBorderData(show: false),
              lineTouchData: const LineTouchData(enabled: false),
              lineBarsData: [
                LineChartBarData(
                  spots: [
                    for (var i = 0; i < history.length; i++) FlSpot(i.toDouble(), history[i].value),
                  ],
                  isCurved: false,
                  color: kColorAccent,
                  dotData: const FlDotData(show: false),
                ),
                _projectedLine(
                  path: unchangedPath,
                  anchorIndex: history.length - 1,
                  anchorValue: anchor,
                  color: kColorUnchanged,
                ),
                _projectedLine(
                  path: suggestedPath,
                  anchorIndex: history.length - 1,
                  anchorValue: anchor,
                  color: kColorPositive,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(data.reasoning),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _HeadlineNumber(
                label: 'If unchanged',
                value: unchangedPath.isNotEmpty ? unchangedPath.last.value : 0.0,
              ),
            ),
            Expanded(
              child: _HeadlineNumber(
                label: 'If you follow this suggestion',
                value: suggestedPath.isNotEmpty ? suggestedPath.last.value : 0.0,
                color: kColorPositive,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          data.disclaimer,
          style: const TextStyle(color: kColorTextMuted),
        ),
      ],
    );
  }

  /// Builds a dashed line for a projected path, anchored at
  /// [anchorIndex]/[anchorValue] (history's last actual value, per spec —
  /// never the model's raw year-0 number) and continuing at
  /// `anchorIndex + 1, +2, ...` for the path's remaining points.
  LineChartBarData _projectedLine({
    required List<ProjectionPathPoint> path,
    required int anchorIndex,
    required double anchorValue,
    required Color color,
  }) {
    final spots = <FlSpot>[];
    for (var i = 0; i < path.length; i++) {
      final x = (anchorIndex + i).toDouble();
      final y = i == 0 ? anchorValue : path[i].value;
      spots.add(FlSpot(x, y));
    }
    return LineChartBarData(
      spots: spots,
      isCurved: false,
      color: color,
      dotData: const FlDotData(show: false),
      dashArray: const [6, 4],
    );
  }
}

class _HeadlineNumber extends StatelessWidget {
  final String label;
  final double value;
  final Color? color;

  const _HeadlineNumber({required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: kColorTextSecondary)),
        const SizedBox(height: 4),
        Text(
          value.toStringAsFixed(0),
          style: TextStyle(
            fontFamily: kMonospaceFontFamily,
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: color ?? kColorTextPrimary,
          ),
        ),
      ],
    );
  }
}
