import 'package:flutter/material.dart';

import '../providers/analysis_provider.dart';
import '../theme.dart';

/// Four tappable pills ("1M", "3M", "YTD", "All") for choosing an
/// [AnalysisPeriod]; the [selected] one is highlighted. Styled identically
/// to the projection screen's horizon switcher (`_HorizonTab`).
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
    return Row(
      children: [
        for (final period in AnalysisPeriod.values)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: _PeriodTab(
              label: _labels[period]!,
              selected: selected == period,
              onTap: () => onChanged(period),
            ),
          ),
      ],
    );
  }
}

class _PeriodTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PeriodTab({required this.label, required this.selected, required this.onTap});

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
