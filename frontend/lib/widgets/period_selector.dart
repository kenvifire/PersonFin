import 'package:flutter/material.dart';

import '../providers/analysis_provider.dart';

/// Four tappable chips ("1M", "3M", "YTD", "All") for choosing an
/// [AnalysisPeriod]; the [selected] one is highlighted.
class PeriodSelector extends StatelessWidget {
  final AnalysisPeriod selected;
  final ValueChanged<AnalysisPeriod> onChanged;

  const PeriodSelector({super.key, required this.selected, required this.onChanged});

  static const _labels = {
    AnalysisPeriod.oneMonth: '1M',
    AnalysisPeriod.threeMonths: '3M',
    AnalysisPeriod.ytd: 'YTD',
    AnalysisPeriod.all: 'All',
  };

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: [
        for (final period in AnalysisPeriod.values)
          ChoiceChip(
            label: Text(_labels[period]!),
            selected: selected == period,
            onSelected: (_) => onChanged(period),
          ),
      ],
    );
  }
}
