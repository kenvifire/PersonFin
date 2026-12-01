import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../providers/analysis_provider.dart';
import 'grouped_trend_chart.dart' show colorForKey;

/// A line chart showing each asset class's allocation percentage over time,
/// with a flat dashed line at its target percentage in the same color.
/// A legend below the chart lists each asset class once.
class AllocationDriftChart extends StatelessWidget {
  final List<AllocationSeries> series;

  const AllocationDriftChart({super.key, required this.series});

  @override
  Widget build(BuildContext context) {
    if (series.isEmpty) {
      return const SizedBox.shrink();
    }

    final allAssetClasses = [for (final s in series) s.assetClass];

    // Plot every series against one shared, sorted set of dates so that
    // series with different point counts line up by date rather than index.
    final allDates = <DateTime>{};
    for (final s in series) {
      for (final point in s.points) {
        allDates.add(point.date);
      }
    }
    final sortedDates = allDates.toList()..sort();
    final dateIndex = <DateTime, int>{
      for (var i = 0; i < sortedDates.length; i++) sortedDates[i]: i,
    };
    final lastX = sortedDates.isEmpty ? 0.0 : (sortedDates.length - 1).toDouble();
    // When there's only one unique date, lastX is 0 and a target line
    // spanning [0, lastX] would collapse to a zero-length (invisible)
    // segment. Give it a minimum visible span instead.
    final targetLineEndX = lastX == 0 ? 1.0 : lastX;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 240,
          child: LineChart(
            LineChartData(
              titlesData: const FlTitlesData(show: false),
              gridData: const FlGridData(show: false),
              borderData: FlBorderData(show: false),
              lineBarsData: [
                for (final s in series) ...[
                  LineChartBarData(
                    spots: [
                      for (final point in s.points)
                        FlSpot(dateIndex[point.date]!.toDouble(), point.pct),
                    ],
                    isCurved: true,
                    color: colorForKey(s.assetClass, allAssetClasses),
                    // A line needs 2+ points to draw anything; with
                    // exactly one point (e.g. a user's very first
                    // snapshot) and dots hidden, the series would render
                    // completely invisibly. Show a dot only in that case,
                    // so a multi-point series still renders as a clean
                    // line with no dot clutter.
                    dotData: FlDotData(show: s.points.length == 1),
                  ),
                  LineChartBarData(
                    spots: [
                      FlSpot(0, s.targetPct),
                      FlSpot(targetLineEndX, s.targetPct),
                    ],
                    color: colorForKey(s.assetClass, allAssetClasses),
                    dashArray: const [4, 4],
                    dotData: const FlDotData(show: false),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            for (final s in series)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: colorForKey(s.assetClass, allAssetClasses),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(s.assetClass),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
