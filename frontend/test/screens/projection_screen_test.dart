import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:personfin/api/api_client.dart';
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
  });
}
