import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/providers/analysis_provider.dart';
import 'package:personfin/widgets/allocation_drift_chart.dart';

void main() {
  testWidgets('renders one line per asset class plus a flat target line at its targetPct',
      (tester) async {
    final series = [
      AllocationSeries(assetClass: 'equity', targetPct: 60, points: [
        (date: DateTime(2026, 1, 1), pct: 50.0),
        (date: DateTime(2026, 2, 1), pct: 55.0),
      ]),
    ];
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AllocationDriftChart(series: series))));

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    // Two bars for one series: the actual line and its flat target line.
    expect(chart.data.lineBarsData, hasLength(2));
    expect(find.text('equity'), findsOneWidget);

    final actual = chart.data.lineBarsData[0];
    final target = chart.data.lineBarsData[1];
    expect(actual.spots.map((s) => s.y).toList(), [50.0, 55.0]);
    expect(target.spots.map((s) => s.y).toSet(), {60.0});
    expect(target.dashArray, [4, 4]);
    expect(actual.dashArray, isNull);
    expect(target.color, actual.color);
  });

  testWidgets('an empty series list renders without a LineChart', (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AllocationDriftChart(series: []))));
    expect(find.byType(LineChart), findsNothing);
  });

  testWidgets('a series with fewer points is aligned by date, not by index', (tester) async {
    // Series A has points in Jan/Feb/Mar; series B only in Mar. B's single
    // point must land at the same x as A's Mar point (x=2), not at x=0.
    final series = [
      AllocationSeries(assetClass: 'equity', targetPct: 60, points: [
        (date: DateTime(2026, 1, 1), pct: 50.0),
        (date: DateTime(2026, 2, 1), pct: 55.0),
        (date: DateTime(2026, 3, 1), pct: 58.0),
      ]),
      AllocationSeries(assetClass: 'cash', targetPct: 20, points: [
        (date: DateTime(2026, 3, 1), pct: 25.0),
      ]),
    ];
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AllocationDriftChart(series: series))));

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    final cashActual = chart.data.lineBarsData[2];
    expect(cashActual.spots.single.x, 2.0);
  });

  testWidgets(
      'a single-date series renders visibly: shown as a dot, and the target line '
      'has a non-zero span', (tester) async {
    final series = [
      AllocationSeries(assetClass: 'equity', targetPct: 60, points: [
        (date: DateTime(2026, 1, 1), pct: 50.0),
      ]),
    ];
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AllocationDriftChart(series: series))));

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    final actual = chart.data.lineBarsData[0];
    final target = chart.data.lineBarsData[1];

    // A line needs 2+ points to draw; with only one point and dots
    // hidden, nothing would be visible at all.
    expect(actual.spots, hasLength(1));
    expect(actual.dotData.show, isTrue);
    // The target reference line must not collapse to a zero-length
    // segment when there's only one unique date.
    expect(target.spots.first.x, isNot(target.spots.last.x));
  });

  testWidgets('each asset class gets its own color via colorForKey', (tester) async {
    final series = [
      AllocationSeries(assetClass: 'equity', targetPct: 60, points: [
        (date: DateTime(2026, 1, 1), pct: 50.0),
      ]),
      AllocationSeries(assetClass: 'cash', targetPct: 20, points: [
        (date: DateTime(2026, 1, 1), pct: 25.0),
      ]),
    ];
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AllocationDriftChart(series: series))));

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    // Bars are ordered [equity actual, equity target, cash actual, cash target].
    expect(chart.data.lineBarsData[0].color, isNot(chart.data.lineBarsData[2].color));
    expect(find.text('equity'), findsOneWidget);
    expect(find.text('cash'), findsOneWidget);
  });
}
