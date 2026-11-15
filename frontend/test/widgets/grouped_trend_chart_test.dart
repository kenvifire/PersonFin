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

  test('colorForKey assigns the same color to a key regardless of allKeys order', () {
    final colorA = colorForKey('equity', ['equity', 'cash']);
    final colorB = colorForKey('equity', ['cash', 'equity']);

    expect(colorA, colorB);
  });
}
