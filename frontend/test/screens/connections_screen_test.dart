import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:personfin/api/api_client.dart';
import 'package:personfin/models/connection.dart';
import 'package:personfin/providers/connections_provider.dart';
import 'package:personfin/screens/connections_screen.dart';

import '../fakes.dart';

Widget buildSubject(ConnectionsProvider provider) {
  return ChangeNotifierProvider.value(
    value: provider,
    child: const MaterialApp(home: ConnectionsScreen()),
  );
}

void main() {
  group('ConnectionsScreen', () {
    testWidgets('shows each connection with its staleness/error', (tester) async {
      final api = FakeConnectionsApi(fixedConnections: [
        Connection(
          id: 1,
          provider: 'simplefin',
          createdAt: DateTime(2026, 10, 1),
          lastSyncedAt: DateTime(2026, 11, 1),
          lastSyncError: null,
        ),
        Connection(
          id: 2,
          provider: 'simplefin',
          createdAt: DateTime(2026, 10, 15),
          lastSyncedAt: null,
          lastSyncError: 'Invalid token',
        ),
      ]);
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      expect(find.textContaining('2026-11-01'), findsOneWidget);
      expect(find.textContaining('Invalid token'), findsOneWidget);
      expect(find.text('Sync now'), findsNWidgets(2));
    });

    testWidgets('shows a spinner while connections are loading', (tester) async {
      final provider = ConnectionsProvider(connectionsApi: FakeConnectionsApi());

      await tester.pumpWidget(buildSubject(provider));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('shows an empty state and Connect a bank button when there are no connections',
        (tester) async {
      final provider = ConnectionsProvider(connectionsApi: FakeConnectionsApi(fixedConnections: []));
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      expect(find.textContaining('No bank connections'), findsOneWidget);
      expect(find.text('Connect a bank'), findsOneWidget);
    });

    testWidgets(
        'tapping Connect a bank, entering a setup token, and confirming creates the linked '
        'accounts', (tester) async {
      final api = FakeConnectionsApi(
        fixedConnections: [],
        fixedCreateResult: (
          connectionId: 7,
          accounts: [
            DiscoveredAccount(externalAccountId: 'ext-1', name: 'Checking', currency: 'CAD', balance: 1234.56),
          ],
        ),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();

      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connect a bank'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Setup token'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Setup token'), 'setup-token-abc');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(api.lastSetupToken, 'setup-token-abc');
      expect(find.textContaining('Checking'), findsWidgets);

      await tester.enterText(find.widgetWithText(TextField, 'Institution'), 'Big Bank');
      await tester.enterText(find.widgetWithText(TextField, 'Country'), 'CA');
      await tester.enterText(find.widgetWithText(TextField, 'Account type'), 'checking');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(api.lastLinkConnectionId, 7);
      expect(api.lastSelections, hasLength(1));
      expect(api.lastSelections!.first.externalAccountId, 'ext-1');
      expect(api.lastSelections!.first.institution, 'Big Bank');
      expect(api.lastSelections!.first.country, 'CA');
      expect(api.lastSelections!.first.accountType, 'checking');
      // Back on the (now reloaded) connections list.
      expect(provider.connectState, ConnectFlowState.idle);
      expect(find.text('Connect a bank'), findsOneWidget);
    });

    testWidgets('tapping Cancel during the setup-token step returns to the connections list',
        (tester) async {
      final provider =
          ConnectionsProvider(connectionsApi: FakeConnectionsApi(fixedConnections: []));
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connect a bank'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Setup token'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Setup token'), findsNothing);
      expect(find.text('Connect a bank'), findsOneWidget);
    });

    testWidgets('a failed setup token shows the error with a way back', (tester) async {
      final api = FakeConnectionsApi(
        fixedConnections: [],
        createError: ApiException(422, 'Invalid setup token'),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connect a bank'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Setup token'), 'bad-token');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Invalid setup token'), findsOneWidget);

      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Setup token'), findsOneWidget);
    });

    testWidgets('tapping sync now calls syncNow and shows the updated status', (tester) async {
      final api = FakeConnectionsApi(
        fixedConnections: [
          Connection(
            id: 1,
            provider: 'simplefin',
            createdAt: DateTime(2026, 10, 1),
            lastSyncedAt: null,
            lastSyncError: 'Invalid token',
          ),
        ],
        fixedSyncResult:
            ConnectionSyncResult(lastSyncedAt: DateTime(2026, 11, 29), lastSyncError: null),
      );
      final provider = ConnectionsProvider(connectionsApi: api);
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.pumpAndSettle();
      expect(find.textContaining('Invalid token'), findsOneWidget);

      await tester.tap(find.text('Sync now'));
      await tester.pumpAndSettle();

      expect(api.lastSyncedConnectionId, 1);
      expect(find.textContaining('Invalid token'), findsNothing);
      expect(find.textContaining('2026-11-29'), findsOneWidget);
    });
  });
}
