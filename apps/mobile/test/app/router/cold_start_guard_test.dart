import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/routes.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A process that never confirmed the PIN reaches no wallet screen.
///
/// Uses only the router of the app and the process-wide auth state, as a
/// fresh process has them, so it runs on the code before the guard too.
void main() {
  testWidgets('a navigation to the wallet before the PIN opens the splash', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final built = <String>[];
    GoRoute screen(String path) => GoRoute(
      path: path,
      builder: (_, _) {
        built.add(path);
        return Scaffold(body: Text('screen $path'));
      },
    );
    final router = createAppRouter(
      routes: [
        screen('/splash'),
        screen('/home'),
        screen('/settings/delete-wallet/deleting'),
        screen('/setup/pin/new'),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    for (final path in [
      '/home',
      '/settings/delete-wallet/deleting',
      '/setup/pin/new',
    ]) {
      router.go(path);
      await tester.pumpAndSettle();
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/splash',
        reason: path,
      );
    }
    expect(built, ['/splash']);
  });
}
