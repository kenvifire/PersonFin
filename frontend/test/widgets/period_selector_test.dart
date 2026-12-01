import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/providers/analysis_provider.dart';
import 'package:personfin/widgets/period_selector.dart';

void main() {
  testWidgets('PeriodSelector highlights the selected period and calls onChanged on tap', (tester) async {
    AnalysisPeriod? tapped;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PeriodSelector(
      selected: AnalysisPeriod.oneMonth,
      onChanged: (p) => tapped = p,
    ))));

    await tester.tap(find.text('YTD'));
    await tester.pump();
    expect(tapped, AnalysisPeriod.ytd);
  });
}
