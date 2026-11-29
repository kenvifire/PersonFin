import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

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
class GroupedTrendChart extends StatefulWidget {
  final List<TrendSeries> series;

  /// The currency series values are denominated in (e.g. 'CAD'), used only
  /// to format money amounts in the tap/hover tooltip.
  final String currency;

  const GroupedTrendChart({super.key, required this.series, required this.currency});

  @override
  State<GroupedTrendChart> createState() => _GroupedTrendChartState();
}

class _GroupedTrendChartState extends State<GroupedTrendChart> {
  /// Keys of series currently hidden from the chart via a legend tap. The
  /// series itself stays listed in the legend (dimmed), just excluded from
  /// the plotted lines and tooltip.
  final Set<String> _hiddenKeys = {};

  @override
  Widget build(BuildContext context) {
    if (widget.series.isEmpty) {
      return const SizedBox.shrink();
    }

    final allKeys = [for (final s in widget.series) s.key];
    final visibleSeries = [for (final s in widget.series) if (!_hiddenKeys.contains(s.key)) s];

    // Plot every series against one shared, sorted set of dates rather than
    // each series' own point index — otherwise two series with different
    // numbers of points (e.g. an account two years old next to one two
    // months old) would have their first points both land at x=0, visually
    // misaligning them even though they're different dates. A series
    // missing an earlier date just has no point there (a gap in its
    // line), instead of everything compressing to start together.
    final allDates = <DateTime>{};
    for (final s in widget.series) {
      for (final point in s.points) {
        allDates.add(point.takenAt);
      }
    }
    final sortedDates = allDates.toList()..sort();
    final dateIndex = <DateTime, int>{
      for (var i = 0; i < sortedDates.length; i++) sortedDates[i]: i,
    };

    final moneyFormat = NumberFormat.currency(name: widget.currency, decimalDigits: 0);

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
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) => kColorChipBackground,
                  getTooltipItems: (touchedSpots) {
                    if (touchedSpots.isEmpty) {
                      return [];
                    }
                    // fl_chart lets each line independently pick its own
                    // nearest point to the touch (within
                    // touchSpotThreshold). When chart dates are packed
                    // closely, different lines can end up reporting points
                    // from different dates in the same callback. Anchor the
                    // tooltip to the first spot's date and exclude (return
                    // null for) any touched spot whose date doesn't match
                    // it, rather than showing a date heading that doesn't
                    // apply to every row, or summing values across dates
                    // into one wrong Total.
                    final anchorX = touchedSpots.first.x;
                    final matchingIndices = [
                      for (var i = 0; i < touchedSpots.length; i++)
                        if (touchedSpots[i].x == anchorX) i,
                    ];
                    final date = sortedDates[anchorX.round()];
                    final total = matchingIndices.fold<double>(
                        0, (sum, i) => sum + touchedSpots[i].y);
                    final lastMatchingIndex = matchingIndices.last;

                    return [
                      for (var i = 0; i < touchedSpots.length; i++)
                        if (touchedSpots[i].x != anchorX)
                          null
                        else
                          LineTooltipItem(
                            [
                              if (i == 0) DateFormat.yMMMd().format(date),
                              '${visibleSeries[touchedSpots[i].barIndex].key}: ${moneyFormat.format(touchedSpots[i].y)}',
                              if (i == lastMatchingIndex && matchingIndices.length > 1)
                                'Total: ${moneyFormat.format(total)}',
                            ].join('\n'),
                            const TextStyle(color: kColorTextPrimary, fontSize: 12),
                          ),
                    ];
                  },
                ),
              ),
              lineBarsData: [
                for (final s in visibleSeries)
                  LineChartBarData(
                    spots: [
                      for (final point in s.points)
                        FlSpot(dateIndex[point.takenAt]!.toDouble(), point.value),
                    ],
                    isCurved: true,
                    color: colorForKey(s.key, allKeys),
                    dotData: const FlDotData(show: false),
                    belowBarData: visibleSeries.length == 1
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
            for (final s in widget.series)
              GestureDetector(
                onTap: () => setState(() {
                  _hiddenKeys.contains(s.key) ? _hiddenKeys.remove(s.key) : _hiddenKeys.add(s.key);
                }),
                child: Row(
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
                    Text(
                      s.key,
                      style: _hiddenKeys.contains(s.key)
                          ? const TextStyle(
                              color: kColorTextMuted,
                              decoration: TextDecoration.lineThrough,
                            )
                          : null,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}
