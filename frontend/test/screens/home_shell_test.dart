import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:personfin/screens/home_shell.dart';

/// A minimal router with [HomeShell] as the `ShellRoute` builder and three
/// stub branch screens — enough to exercise `HomeShell`'s own
/// currentIndex/onTap logic without pulling in the real Dashboard/Insights/
/// Analysis screens and their providers.
GoRouter buildTestRouter() => GoRouter(
      initialLocation: '/dashboard',
      routes: [
        ShellRoute(
          builder: (c, s, child) => HomeShell(child: child),
          routes: [
            GoRoute(
              path: '/dashboard',
              builder: (c, s) => const Scaffold(body: Text('Dashboard Screen')),
            ),
            GoRoute(
              path: '/insights',
              builder: (c, s) => const Scaffold(body: Text('Insights Screen')),
            ),
            GoRoute(
              path: '/analysis',
              builder: (c, s) => const Scaffold(body: Text('Analysis Screen')),
            ),
          ],
        ),
      ],
    );

String currentLocation(GoRouter router) =>
    router.routerDelegate.currentConfiguration.uri.toString();

void main() {
  group('HomeShell', () {
    testWidgets('highlights the tab matching the current route', (tester) async {
      final router = buildTestRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar)).currentIndex, 0);

      router.go('/insights');
      await tester.pumpAndSettle();
      expect(tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar)).currentIndex, 1);

      router.go('/analysis');
      await tester.pumpAndSettle();
      expect(tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar)).currentIndex, 2);
    });

    testWidgets('tapping the Insights tab navigates to /insights', (tester) async {
      final router = buildTestRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Insights'));
      await tester.pumpAndSettle();

      expect(currentLocation(router), '/insights');
      expect(find.text('Insights Screen'), findsOneWidget);
    });

    testWidgets('tapping the Analysis tab navigates to /analysis', (tester) async {
      final router = buildTestRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Analysis'));
      await tester.pumpAndSettle();

      expect(currentLocation(router), '/analysis');
      expect(find.text('Analysis Screen'), findsOneWidget);
    });
  });
}
