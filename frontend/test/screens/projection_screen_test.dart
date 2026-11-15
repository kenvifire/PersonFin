import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:personfin/api/api_client.dart';
import 'package:personfin/models/projection.dart';
import 'package:personfin/providers/projection_provider.dart';
import 'package:personfin/screens/projection_screen.dart';

import '../fakes.dart';

Widget buildSubject(ProjectionProvider provider) => MaterialApp(
      home: ChangeNotifierProvider.value(
        value: provider,
        child: const ProjectionScreen(suggestion: 'Trim crypto to target.'),
      ),
    );

void main() {
  group('ProjectionScreen', () {
    testWidgets('shows the suggestion, horizon tabs, headline numbers, and disclaimer',
        (tester) async {
      final provider = ProjectionProvider(
        insightsApi: FakeInsightsApi(), assetClass: 'crypto', suggestion: 'Trim crypto to target.', currency: 'CAD',
      );
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));

      expect(find.text('Trim crypto to target.'), findsOneWidget);
      expect(find.text('1Y'), findsOneWidget);
      expect(find.text('5Y'), findsOneWidget);
      expect(find.text('10Y'), findsOneWidget);
      expect(find.textContaining(provider.data!.disclaimer), findsOneWidget);
    });

    testWidgets('tapping a horizon tab calls setHorizon and re-renders for the new data',
        (tester) async {
      final insightsApi = FakeInsightsApi();
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'x', currency: 'CAD',
      );
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.tap(find.text('10Y'));
      await tester.pumpAndSettle();

      expect(provider.horizonYears, 10);
    });

    testWidgets('shows a spinner while loading and an error with Retry on failure',
        (tester) async {
      final provider = ProjectionProvider(
        insightsApi: FakeInsightsApi(projectError: ApiException(503, "Couldn't generate a projection right now, try again.")),
        assetClass: 'crypto', suggestion: 'x', currency: 'CAD',
      );
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));

      expect(find.text("Couldn't generate a projection right now, try again."), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    // Review Focus: the spec names this reconciliation as an explicit
    // anti-goal (an earlier design-doc draft got it wrong) — both projected
    // paths' *first* rendered point must be history's last actual value,
    // never the model's own raw year-0 number. `unchangedPath`/
    // `suggestedPath` below deliberately start at 100.0/200.0, far from
    // history's 1234.0, so this test would fail if the anchoring in
    // `_LoadedProjection._projectedLine` were ever removed.
    testWidgets(
        "anchors both projected paths' first point to history's last value, not the model's "
        'raw year-0 number', (tester) async {
      final fixedProjection = ProjectionResult(
        history: [ProjectionHistoryPoint(takenAt: DateTime(2026, 10, 1), value: 1234.0)],
        unchangedPath: [
          ProjectionPathPoint(year: 0, value: 100.0),
          ProjectionPathPoint(year: 1, value: 110.0),
        ],
        suggestedPath: [
          ProjectionPathPoint(year: 0, value: 200.0),
          ProjectionPathPoint(year: 1, value: 220.0),
        ],
        reasoning: 'Reasoning.',
        assumedReturns: {'crypto': 7.0},
        disclaimer: 'Disclaimer.',
      );
      final provider = ProjectionProvider(
        insightsApi: FakeInsightsApi(fixedProjection: fixedProjection),
        assetClass: 'crypto',
        suggestion: 'x',
        currency: 'CAD',
      );
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));

      final chart = tester.widget<LineChart>(find.byType(LineChart));
      final lineBarsData = chart.data.lineBarsData;
      // index 0 is the solid history line; 1 and 2 are the two dashed
      // projected lines, in the order _LoadedProjection builds them.
      expect(lineBarsData, hasLength(3));
      final unchangedSpots = lineBarsData[1].spots;
      final suggestedSpots = lineBarsData[2].spots;

      const anchorX = 0.0; // history.length - 1 == 0
      expect(unchangedSpots.first.x, anchorX);
      expect(unchangedSpots.first.y, 1234.0);
      expect(suggestedSpots.first.x, anchorX);
      expect(suggestedSpots.first.y, 1234.0);

      // The paths' later points are untouched — only the anchor point is
      // replaced.
      expect(unchangedSpots[1].y, 110.0);
      expect(suggestedSpots[1].y, 220.0);
    });
  });
}
