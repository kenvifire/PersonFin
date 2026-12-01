import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/widgets/attribution_list.dart';

void main() {
  testWidgets('AttributionList shows each item\'s change, formatted, with a "new this period" label when start_value is 0',
      (tester) async {
    final items = [
      AttributionItem(key: 'equity', startValue: 1000, endValue: 1500, change: 500),
      AttributionItem(key: 'crypto', startValue: 0, endValue: 300, change: 300),
    ];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AttributionList(items: items, currency: 'CAD'))));

    expect(find.text('equity'), findsOneWidget);
    expect(find.textContaining('new this period'), findsOneWidget); // only for crypto
  });
}
