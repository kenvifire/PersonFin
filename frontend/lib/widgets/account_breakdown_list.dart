import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../models/dashboard.dart';

/// Formats how long ago an account's holdings were last confirmed, relative
/// to [now] — "today", "N days ago", or "no data yet" for a `null` [asOf].
/// A pure function (no `BuildContext`/`DateTime.now()` inside) so it's easy
/// to unit test directly rather than only through the widget tree. Used for
/// both manual and synced accounts alike: both populate `asOf` the same
/// way, via their own `Snapshot`.
String relativeStaleness(DateTime? asOf, DateTime now) {
  if (asOf == null) return 'no data yet';
  final today = DateTime(now.year, now.month, now.day);
  final asOfDay = DateTime(asOf.year, asOf.month, asOf.day);
  final days = today.difference(asOfDay).inDays;
  if (days <= 0) return 'today';
  return days == 1 ? '1 day ago' : '$days days ago';
}

/// Two small summary rows (by country, by asset class) followed by a flat
/// list of accounts with their value and staleness.
///
/// Deliberately flat rather than grouped by country: `DashboardData` only
/// carries aggregate `byCountry` totals, not a per-account country, so
/// grouping accounts by country isn't possible from this shape. The
/// per-account `asOf` is what actually satisfies the staleness-visibility
/// requirement.
class AccountBreakdownList extends StatelessWidget {
  final DashboardData data;

  const AccountBreakdownList({super.key, required this.data});

  String _formatMoney(double value) =>
      NumberFormat.currency(name: data.currency, decimalDigits: 0).format(value);

  String _summaryLine(Map<String, double> byKey) =>
      byKey.entries.map((e) => '${e.key} ${_formatMoney(e.value)}').join(' · ');

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (data.byCountry.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(_summaryLine(data.byCountry), style: textTheme.bodySmall),
          ),
        if (data.byAssetClass.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(_summaryLine(data.byAssetClass), style: textTheme.bodySmall),
          ),
        const Divider(),
        for (final account in data.accounts)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(account.name),
            subtitle: Text(relativeStaleness(account.asOf, DateTime.now())),
            trailing: Text(_formatMoney(account.value)),
            onTap: () => context.push('/accounts/${account.accountId}'),
          ),
      ],
    );
  }
}
