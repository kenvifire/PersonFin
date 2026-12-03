import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/widgets/risk_flags.dart';

Future<void> pumpFlags(WidgetTester tester, RiskSummary risk) {
  return tester.pumpWidget(
    MaterialApp(home: Scaffold(body: RiskFlags(risk: risk, currency: 'CAD'))),
  );
}

void main() {
  testWidgets('shows a flag when the largest holding exceeds 20% of net worth', (tester) async {
    final risk = RiskSummary(
      byCurrency: {'CAD': 1000},
      largestHolding: LargestHolding(label: 'Big ETF', assetClass: 'equity', value: 250, pctOfNetWorth: 25.0),
    );
    await pumpFlags(tester, risk);
    expect(find.textContaining('Big ETF'), findsOneWidget);
    expect(find.textContaining('25%'), findsOneWidget);
    expect(find.textContaining('No concerns'), findsNothing);
  });

  testWidgets('shows no concentration flag when the largest holding is under 20%', (tester) async {
    final risk = RiskSummary(
      byCurrency: {'CAD': 500, 'USD': 500},
      largestHolding: LargestHolding(label: 'Small position', assetClass: 'equity', value: 100, pctOfNetWorth: 10.0),
    );
    await pumpFlags(tester, risk);
    expect(find.textContaining('Small position'), findsNothing);
    expect(find.textContaining('No concerns'), findsOneWidget);
  });

  testWidgets('a holding at exactly 20% does not trip the flag (strictly over)', (tester) async {
    final risk = RiskSummary(
      byCurrency: {'CAD': 500, 'USD': 500},
      largestHolding: LargestHolding(label: 'Edge ETF', assetClass: 'equity', value: 200, pctOfNetWorth: 20.0),
    );
    await pumpFlags(tester, risk);
    expect(find.textContaining('Edge ETF'), findsNothing);
    expect(find.textContaining('No concerns'), findsOneWidget);
  });

  testWidgets('shows a flag when one currency exceeds 70% of net worth', (tester) async {
    final risk = RiskSummary(byCurrency: {'CAD': 800, 'USD': 200}, largestHolding: null);
    await pumpFlags(tester, risk);
    expect(find.textContaining('CAD'), findsOneWidget);
    expect(find.textContaining('80%'), findsOneWidget);
    expect(find.textContaining('No concerns'), findsNothing);
  });

  testWidgets('a currency at exactly 70% does not trip the flag (strictly over)', (tester) async {
    final risk = RiskSummary(byCurrency: {'CAD': 700, 'USD': 300}, largestHolding: null);
    await pumpFlags(tester, risk);
    expect(find.textContaining('CAD'), findsNothing);
    expect(find.textContaining('No concerns'), findsOneWidget);
  });

  testWidgets('shows both flags when concentration and currency both trip', (tester) async {
    final risk = RiskSummary(
      byCurrency: {'CAD': 900, 'USD': 100},
      largestHolding: LargestHolding(label: 'Big ETF', assetClass: 'equity', value: 500, pctOfNetWorth: 50.0),
    );
    await pumpFlags(tester, risk);
    expect(find.textContaining('Big ETF'), findsOneWidget);
    expect(find.textContaining('CAD'), findsOneWidget);
    expect(find.textContaining('No concerns'), findsNothing);
  });

  testWidgets('shows a quiet "no concerns" state when nothing trips', (tester) async {
    final risk = RiskSummary(byCurrency: {'CAD': 500, 'USD': 500}, largestHolding: null);
    await pumpFlags(tester, risk);
    expect(find.textContaining('No concerns'), findsOneWidget);
  });

  testWidgets('empty byCurrency with no holding shows "no concerns"', (tester) async {
    final risk = RiskSummary(byCurrency: {}, largestHolding: null);
    await pumpFlags(tester, risk);
    expect(find.textContaining('No concerns'), findsOneWidget);
  });
}
