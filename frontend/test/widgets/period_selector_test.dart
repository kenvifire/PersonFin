import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/providers/analysis_provider.dart';
import 'package:personfin/theme.dart';
import 'package:personfin/widgets/period_selector.dart';

void main() {
  testWidgets('PeriodSelector highlights the selected period and calls onChanged on tap', (tester) async {
    AnalysisPeriod? tapped;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PeriodSelector(
      selected: AnalysisPeriod.oneMonth,
      onChanged: (p) => tapped = p,
    ))));

    // The selected tab is filled with the accent; the others use the chip background.
    BoxDecoration decorationFor(String label) {
      final container = tester.widget<Container>(
        find.ancestor(of: find.text(label), matching: find.byType(Container)).first,
      );
      return container.decoration! as BoxDecoration;
    }

    expect(decorationFor('1M').color, kColorAccent);
    expect(decorationFor('YTD').color, kColorChipBackground);

    await tester.tap(find.text('YTD'));
    await tester.pump();
    expect(tapped, AnalysisPeriod.ytd);
  });
}
