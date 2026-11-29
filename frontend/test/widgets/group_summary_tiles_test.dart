import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/widgets/group_summary_tiles.dart';

void main() {
  testWidgets('renders one tile per series, sorted by value descending', (tester) async {
    final series = [
      TrendSeries(key: 'bond', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 50.0)]),
      TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 200.0)]),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: GroupSummaryTiles(series: series, currency: 'CAD')),
    ));

    expect(find.text('equity'), findsOneWidget);
    expect(find.text('bond'), findsOneWidget);
    expect(find.text(NumberFormat.currency(name: 'CAD', decimalDigits: 0).format(200.0)), findsOneWidget);

    // equity (200) must come before bond (50) in the render order.
    final equityPos = tester.getTopLeft(find.text('equity'));
    final bondPos = tester.getTopLeft(find.text('bond'));
    expect(equityPos.dy <= bondPos.dy && equityPos.dx <= bondPos.dx, isTrue);
  });

  testWidgets('a single series still renders one tile (not a Total-tab concept)', (tester) async {
    final series = [
      TrendSeries(key: 'Futu HK', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 300.0)]),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: GroupSummaryTiles(series: series, currency: 'CAD')),
    ));

    expect(find.text('Futu HK'), findsOneWidget);
  });

  testWidgets('an empty series list renders nothing', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: GroupSummaryTiles(series: const [], currency: 'CAD')),
    ));

    expect(find.byType(GroupSummaryTiles), findsOneWidget);
    expect(tester.widget<GroupSummaryTiles>(find.byType(GroupSummaryTiles)).series, isEmpty);
    // Assert on what actually rendered, not just on the widget's input:
    // GroupSummaryTiles lays its tiles out in a Wrap, so an empty series
    // list must render no Wrap at all (SizedBox.shrink instead) — this
    // would still pass the two assertions above even if the widget drew
    // visible (but empty) tile content.
    expect(find.byType(Wrap), findsNothing);
  });
}
