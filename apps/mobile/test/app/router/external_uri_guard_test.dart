import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/routes.dart';
import 'package:mooze_mobile/shared/deep_links/external_link_interceptor.dart';
import 'package:mooze_mobile/shared/deep_links/pending_payment_link.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Routes that must never open from outside the app.
const _sensitive = [
  '/settings/delete-wallet/deleting',
  '/setup/pin/new',
  '/dev/swap-simulator',
];

/// Crafted links whose path names a real route.
const _crafted = [
  'bitcoin:/settings/delete-wallet/deleting',
  'bitcoin:/home',
  'bitcoin:///home',
  'BITCOIN:/home',
  'liquidnetwork:/setup/pin/new',
  'liquid:/dev/swap-simulator',
];

const _bip21 =
    'bitcoin:bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh?amount=0.001';

void main() {
  late List<String> built;
  late GoRouter router;
  late SharedPreferences prefs;

  setUp(() async {
    built = [];
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  tearDown(() {
    PendingPaymentLink.take();
    router.dispose();
  });

  GoRoute screen(String path) => GoRoute(
    path: path,
    builder: (_, _) {
      built.add(path);
      return Scaffold(body: Text('screen $path'));
    },
  );

  Future<void> pumpApp(WidgetTester tester) async {
    router = createAppRouter(
      // These tests are about links from outside, so the PIN of the
      // process is already confirmed; the route guard has its own tests.
      authState: AppAuthState()
        ..lock()
        ..authenticate(),
      routes: [
        screen('/splash'),
        screen('/home'),
        screen('/settings'),
        for (final path in _sensitive) screen(path),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  String location() =>
      router.routerDelegate.currentConfiguration.uri.toString();

  /// Delivers [uri] the way the engine does for a link opened while the app
  /// runs.
  Future<void> platformPush(WidgetTester tester, String uri) async {
    final message = const JSONMethodCodec().encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': uri, 'state': null}),
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      message,
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  for (final uri in _crafted) {
    testWidgets('a link while running ("$uri") does not navigate', (
      tester,
    ) async {
      await pumpApp(tester);
      router.go('/home');
      await tester.pumpAndSettle();
      built.clear();

      await platformPush(tester, uri);

      expect(location(), '/home');
      for (final path in _sensitive) {
        expect(built, isNot(contains(path)));
      }
    });

    testWidgets('a link at cold start ("$uri") opens the splash only', (
      tester,
    ) async {
      tester.binding.platformDispatcher.defaultRouteNameTestValue = uri;
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );

      await pumpApp(tester);

      expect(location(), '/splash');
      expect(built, ['/splash']);
    });
  }

  // Another app can launch the activity with an initial route of its choice
  // (`am start --es route /settings/...`). A path has no scheme, so the
  // external-link guard lets it through: the router must not read it at all.
  for (final path in ['/home', ..._sensitive]) {
    testWidgets('an initial route from the platform ("$path") opens the '
        'splash only', (tester) async {
      tester.binding.platformDispatcher.defaultRouteNameTestValue = path;
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );

      await pumpApp(tester);

      expect(location(), '/splash');
      expect(built, ['/splash']);
    });
  }

  testWidgets('a payment link while running is captured as data and the '
      'location returns to where the user was', (tester) async {
    await pumpApp(tester);
    router.go('/home');
    await tester.pumpAndSettle();

    await platformPush(tester, _bip21);

    expect(PendingPaymentLink.value.value, _bip21);
    expect(location(), '/home');
  });

  // The payment link channel delivers the launch link. The router does not
  // read the platform's initial route, so it neither navigates to it nor
  // captures it twice.
  testWidgets('a payment link as the initial route is not read by the '
      'router, and boot starts at the splash', (tester) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = _bip21;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );

    await pumpApp(tester);

    expect(PendingPaymentLink.value.value, isNull);
    expect(location(), '/splash');
    expect(built, ['/splash']);
  });

  testWidgets('a link with another scheme is dropped, not captured', (
    tester,
  ) async {
    await pumpApp(tester);
    router.go('/home');
    await tester.pumpAndSettle();

    await platformPush(
      tester,
      'https://evil.example/settings/delete-wallet/deleting',
    );

    expect(PendingPaymentLink.value.value, isNull);
    expect(location(), '/home');
    expect(built, isNot(contains('/settings/delete-wallet/deleting')));
  });

  testWidgets('internal navigation still works', (tester) async {
    await pumpApp(tester);

    router.go('/settings');
    await tester.pumpAndSettle();

    expect(location(), '/settings');
    expect(built.last, '/settings');
  });

  testWidgets('an unknown internal path falls back to the last good one', (
    tester,
  ) async {
    await pumpApp(tester);
    router.go('/home');
    await tester.pumpAndSettle();

    router.go('/no-such-route');
    await tester.pumpAndSettle();

    expect(location(), '/home');
  });

  group('with the link interceptor installed before the app', () {
    setUp(() => ExternalLinkInterceptor.install());
    tearDown(ExternalLinkInterceptor.uninstall);

    testWidgets('a running link never reaches the router: the pages and '
        'their arguments stay as they were', (tester) async {
      await pumpApp(tester);
      router.go('/home');
      await tester.pumpAndSettle();
      unawaited(router.push('/settings', extra: 'argument'));
      await tester.pumpAndSettle();
      final before = router.routerDelegate.currentConfiguration;

      await platformPush(tester, 'bitcoin:/settings/delete-wallet/deleting');
      await platformPush(tester, _bip21);

      final after = router.routerDelegate.currentConfiguration;
      expect(identical(after, before), isTrue);
      expect(after.matches, hasLength(2));
      expect(PendingPaymentLink.value.value, _bip21);
      expect(built, isNot(contains('/settings/delete-wallet/deleting')));
    });

    testWidgets('internal route information still reaches the router', (
      tester,
    ) async {
      await pumpApp(tester);

      await platformPush(tester, '/settings');

      expect(location(), '/settings');
    });
  });
}
