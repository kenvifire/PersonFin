import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/widgets/account_breakdown_list.dart';

DashboardData _dataWithAccounts(List<AccountSummary> accounts) => DashboardData(
      netWorth: 1000.0,
      currency: 'CAD',
      byAssetClass: const {},
      byCountry: const {},
      accounts: accounts,
      trend: const [],
    );

void main() {
  group('relativeStaleness', () {
    test('formats "today", "N days ago", and null as expected', () {
      expect(relativeStaleness(DateTime(2026, 11, 29), DateTime(2026, 11, 29)), 'today');
      expect(relativeStaleness(DateTime(2026, 11, 20), DateTime(2026, 11, 29)), '9 days ago');
      expect(relativeStaleness(null, DateTime(2026, 11, 29)), 'no data yet');
    });

    test('a single day ago is singular', () {
      expect(relativeStaleness(DateTime(2026, 11, 28), DateTime(2026, 11, 29)), '1 day ago');
    });

    test('a timestamp earlier the same day still reads "today"', () {
      expect(relativeStaleness(DateTime(2026, 11, 29, 2), DateTime(2026, 11, 29, 23)), 'today');
    });
  });

  group('AccountBreakdownList', () {
    testWidgets('shows "no data yet" for an account with no snapshot', (tester) async {
      final data = _dataWithAccounts([
        AccountSummary(accountId: 1, name: 'Checking', asOf: null, value: 100.0),
      ]);

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AccountBreakdownList(data: data))));

      expect(find.text('no data yet'), findsOneWidget);
    });

    testWidgets('shows the same relative-staleness text for a manual-looking and a synced-looking account',
        (tester) async {
      // AccountSummary (the dashboard breakdown's per-account shape) has no
      // notion of "manual" vs "synced" — both populate `asOf` identically
      // via their own `Snapshot`, so the widget renders both the same way.
      final asOf = DateTime(2026, 11, 20);
      final data = _dataWithAccounts([
        AccountSummary(accountId: 1, name: 'Manual Brokerage', asOf: asOf, value: 500.0),
        AccountSummary(accountId: 2, name: 'Synced Checking', asOf: asOf, value: 200.0),
      ]);

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AccountBreakdownList(data: data))));

      final expectedText = relativeStaleness(asOf, DateTime.now());
      expect(find.text(expectedText), findsNWidgets(2));
    });
  });
}
