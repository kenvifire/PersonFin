import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/dashboard.dart';
import '../theme.dart';

/// One row per attribution item: its key, and its `change` formatted as
/// currency (green when positive, warning colour otherwise). An item with
/// `startValue == 0` had no prior data, so it is labelled "new this period".
class AttributionList extends StatelessWidget {
  final List<AttributionItem> items;
  final String currency;

  const AttributionList({super.key, required this.items, required this.currency});

  @override
  Widget build(BuildContext context) {
    final formatter = NumberFormat.currency(name: currency, decimalDigits: 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in items)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(item.key),
            subtitle: item.startValue == 0 ? const Text('new this period') : null,
            trailing: Text(
              formatter.format(item.change),
              style: TextStyle(
                color: item.change >= 0 ? kColorPositive : kColorWarning,
              ),
            ),
          ),
      ],
    );
  }
}
