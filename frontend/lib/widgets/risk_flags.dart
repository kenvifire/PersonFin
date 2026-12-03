import 'package:flutter/material.dart';

import '../models/dashboard.dart';
import '../theme.dart';

/// A single holding above this share of net worth is flagged as concentration risk.
const double kConcentrationThresholdPct = 20;

/// A single currency above this share of net worth is flagged as currency risk.
const double kCurrencyThresholdPct = 70;

/// Shows the risk flags tripped by [risk], or a "No concerns" message when none trip.
///
/// The thresholds are fixed and frontend-only; they are not requested from or
/// validated against the backend. [currency] is accepted for the display
/// context and is not used to decide which flags trip.
class RiskFlags extends StatelessWidget {
  final RiskSummary risk;
  final String currency;

  const RiskFlags({super.key, required this.risk, required this.currency});

  @override
  Widget build(BuildContext context) {
    final messages = <String>[];

    final holding = risk.largestHolding;
    if (holding != null && holding.pctOfNetWorth > kConcentrationThresholdPct) {
      messages.add(
        '${holding.label} is ${_pct(holding.pctOfNetWorth)}% of your net worth',
      );
    }

    final total = risk.byCurrency.values.fold<double>(0, (sum, v) => sum + v);
    if (total > 0) {
      for (final entry in risk.byCurrency.entries) {
        final pct = entry.value / total * 100;
        if (pct > kCurrencyThresholdPct) {
          messages.add('${entry.key} is ${_pct(pct)}% of your net worth');
        }
      }
    }

    if (messages.isEmpty) {
      return const Text('No concerns', style: TextStyle(color: kColorPositive));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final message in messages)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(message, style: const TextStyle(color: kColorWarning)),
          ),
      ],
    );
  }

  /// Whole numbers render without a decimal; otherwise one decimal place.
  static String _pct(double value) =>
      value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
}
