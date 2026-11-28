import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/dashboard.dart';
import '../theme.dart';

/// Fixed, ordered palette cycled through by [colorForKey] to assign a
/// stable color to each series key.
const List<Color> _kSeriesPalette = [
  kColorAccent,
  kColorPositive,
  kColorWarning,
  kColorBond,
];

/// Returns a color for [key] that is stable regardless of the order
/// [allKeys] happens to be in (e.g. the order the backend returns series).
///
/// Sorts a copy of [allKeys] alphabetically, finds [key]'s index in that
/// sorted list, and indexes into [_kSeriesPalette] modulo its length — so a
/// given asset class (or account, or currency) always gets the same color
/// everywhere it appears, as long as the overall set of keys is unchanged.
Color colorForKey(String key, List<String> allKeys) {
  final sortedKeys = [...allKeys]..sort();
  final index = sortedKeys.indexOf(key);
  return _kSeriesPalette[index % _kSeriesPalette.length];
}

/// A multi-line chart drawing one line per [TrendSeries], with a legend
/// below it mapping each series' color to its key (an account name, asset
/// class, or currency, depending on how the backend grouped the trend).
class GroupedTrendChart extends StatelessWidget {
  final List<TrendSeries> series;

  const GroupedTrendChart({super.key, required this.series});

  @override
  Widget build(BuildContext context) {
    if (series.isEmpty) {
      return const SizedBox.shrink();
    }

    final allKeys = [for (final s in series) s.key];

    // Plot every series against one shared, sorted set of dates rather than
    // each series' own point index — otherwise two series with different
    // numbers of points (e.g. an account two years old next to one two
    // months old) would have their first points both land at x=0, visually
    // misaligning them even though they're different dates. A series
    // missing an earlier date just has no point there (a gap in its
    // line), instead of everything compressing to start together.
    final allDates = <DateTime>{};
    for (final s in series) {
      for (final point in s.points) {
        allDates.add(point.takenAt);
      }
    }
    final sortedDates = allDates.toList()..sort();
    final dateIndex = <DateTime, int>{
      for (var i = 0; i < sortedDates.length; i++) sortedDates[i]: i,
    };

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
              lineTouchData: const LineTouchData(enabled: false),
              lineBarsData: [
                for (final s in series)
                  LineChartBarData(
                    spots: [
                      for (final point in s.points)
                        FlSpot(dateIndex[point.takenAt]!.toDouble(), point.value),
                    ],
                    isCurved: true,
                    color: colorForKey(s.key, allKeys),
                    dotData: const FlDotData(show: false),
                    belowBarData: series.length == 1
                        ? BarAreaData(
                            show: true,
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                colorForKey(s.key, allKeys).withValues(alpha: 0.28),
                                colorForKey(s.key, allKeys).withValues(alpha: 0),
                              ],
                            ),
                          )
                        : null,
                  ),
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
                      color: colorForKey(s.key, allKeys),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(s.key),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
