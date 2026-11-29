import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/dashboard.dart';
import '../theme.dart';
import 'grouped_trend_chart.dart';

/// A row of small stat tiles, one per [TrendSeries], showing that series'
/// key, current (latest) value, and the same color dot used to identify it
/// in [GroupedTrendChart] — giving the active group-by tab (account, asset
/// class, or currency) an objective at-a-glance summary alongside the
/// trend line. Not shown for the Total tab (one series would duplicate the
/// net-worth hero number); that's decided by the caller, not here.
class GroupSummaryTiles extends StatelessWidget {
  final List<TrendSeries> series;

  /// The currency series values are denominated in (e.g. 'CAD'), used to
  /// format each tile's value.
  final String currency;

  const GroupSummaryTiles({super.key, required this.series, required this.currency});

  @override
  Widget build(BuildContext context) {
    // Defensive: the backend does not currently emit series with no
    // points, but a tile has nothing to show for one (no "current" value).
    final visible = [for (final s in series) if (s.points.isNotEmpty) s];
    if (visible.isEmpty) {
      return const SizedBox.shrink();
    }

    final allKeys = [for (final s in series) s.key];
    final sorted = [...visible]..sort((a, b) => b.points.last.value.compareTo(a.points.last.value));
    final moneyFormat = NumberFormat.currency(name: currency, decimalDigits: 0);

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final s in sorted)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: kColorSurface,
              border: Border.all(color: kColorBorder),
              borderRadius: BorderRadius.circular(10),
            ),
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
                Text(s.key, style: const TextStyle(color: kColorTextSecondary)),
                const SizedBox(width: 6),
                Text(
                  moneyFormat.format(s.points.last.value),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
