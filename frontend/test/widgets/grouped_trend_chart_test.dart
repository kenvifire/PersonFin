import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/widgets/grouped_trend_chart.dart';

void main() {
  testWidgets('renders one LineChartBarData per series and a legend entry per key',
      (tester) async {
    final series = [
      TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0)]),
      TrendSeries(key: 'cash', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 50.0)]),
    ];

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupedTrendChart(series: series))));

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    expect(chart.data.lineBarsData, hasLength(2));
    expect(find.text('equity'), findsOneWidget);
    expect(find.text('cash'), findsOneWidget);
  });

  testWidgets('an empty series list renders without a LineChart', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: GroupedTrendChart(series: []))));

    expect(find.byType(LineChart), findsNothing);
  });

  testWidgets(
      "a series with fewer points is aligned by date, not by index, against a series with more",
      (tester) async {
    // Series A: a point in each of Jan/Feb/Mar. Series B: only a point in
    // Mar. Index-aligned, B's one point would land at x=0 (same as A's
    // Jan point); date-aligned, it must land at the same x as A's Mar
    // point (x=2, the 3rd of 3 distinct sorted dates).
    final series = [
      TrendSeries(key: 'A', points: [
        TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0),
        TrendSeriesPoint(takenAt: DateTime(2026, 2, 1), value: 110.0),
        TrendSeriesPoint(takenAt: DateTime(2026, 3, 1), value: 120.0),
      ]),
      TrendSeries(key: 'B', points: [
        TrendSeriesPoint(takenAt: DateTime(2026, 3, 1), value: 50.0),
      ]),
    ];

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupedTrendChart(series: series))));

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    final barA = chart.data.lineBarsData[0];
    final barB = chart.data.lineBarsData[1];

    expect(barA.spots.last.x, 2.0);
    expect(barB.spots, hasLength(1));
    expect(barB.spots.single.x, barA.spots.last.x);
    expect(barB.spots.single.x, isNot(0.0));
  });

  testWidgets('a single series gets a gradient fill below its line', (tester) async {
    final series = [
      TrendSeries(key: 'Total', points: [
        TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0),
        TrendSeriesPoint(takenAt: DateTime(2026, 2, 1), value: 120.0),
      ]),
    ];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupedTrendChart(series: series))));

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    expect(chart.data.lineBarsData.single.belowBarData.show, isTrue);
    expect(chart.data.lineBarsData.single.belowBarData.gradient, isNotNull);
  });

  testWidgets('multi-series charts have no gradient fill on any line', (tester) async {
    final series = [
      TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0)]),
      TrendSeries(key: 'cash', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 50.0)]),
    ];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupedTrendChart(series: series))));

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    for (final bar in chart.data.lineBarsData) {
      expect(bar.belowBarData.show, isFalse);
    }
  });

  test('colorForKey assigns the same color to a key regardless of allKeys order', () {
    final colorA = colorForKey('equity', ['equity', 'cash']);
    final colorB = colorForKey('equity', ['cash', 'equity']);

    expect(colorA, colorB);
  });
}
