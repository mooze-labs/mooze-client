import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/merchant/external/datasources/merchant_mode_local_datasource.dart';
import 'package:mooze_mobile/routes.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The screens of the flows below, as stand-ins.
const _paths = [
  '/splash',
  '/setup/pin/verify',
  '/setup/first-access',
  '/setup/onboarding',
  '/setup/create-wallet/configure-seeds',
  '/setup/create-wallet/display-seeds',
  '/setup/create-wallet/confirm-seeds',
  '/setup/import-wallet',
  '/setup/pin/new',
  '/setup/pin/confirm',
  '/setup/biometric',
  '/setup/wallet-import-loading',
  '/home',
  '/settings',
  '/settings/delete-wallet',
  '/settings/delete-wallet/deleting',
  '/merchant',
  '/merchant/exit',
  '/pix/payment/:transaction_id',
  '/level-upgrade',
];

void main() {
  late AppAuthState auth;
  late GoRouter router;
  late ProviderContainer container;
  late SharedPreferences prefs;

  setUp(() async {
    auth = AppAuthState();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  tearDown(() => router.dispose());

  Future<void> pumpApp(WidgetTester tester) async {
    router = createAppRouter(
      authState: auth,
      routes: [
        for (final path in _paths)
          GoRoute(
            path: path,
            builder: (_, _) => Scaffold(body: Text('screen $path')),
          ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator)),
    );
  }

  /// The location on top, pushed or not.
  String location() {
    final config = router.routerDelegate.currentConfiguration;
    final top = config.matches.isEmpty ? null : config.matches.last;
    return (top is ImperativeRouteMatch ? top.matches.uri : config.uri).path;
  }

  Future<void> go(WidgetTester tester, String path, {Object? extra}) async {
    router.go(path, extra: extra);
    await tester.pumpAndSettle();
  }

  Future<void> push(WidgetTester tester, String path, {Object? extra}) async {
    router.push(path, extra: extra);
    await tester.pumpAndSettle();
  }

  Future<void> setMerchantMode(bool active) =>
      prefs.setBool(MerchantModeLocalDataSource.merchantModeActiveKey, active);

  group('before the PIN', () {
    testWidgets('locked: a navigation is redirected, and the internal '
        'location waits for the PIN', (tester) async {
      await pumpApp(tester);
      auth.lock();

      await go(tester, '/settings');

      expect(location(), '/splash');
      auth.authenticate();
      expect(auth.takePendingLocation(), '/settings');
    });

    testWidgets('no wallet: only the onboarding opens', (tester) async {
      await pumpApp(tester);
      auth.setNoWallet();

      await go(tester, '/setup/first-access');
      expect(location(), '/setup/first-access');
      await go(tester, '/home');
      expect(location(), '/splash');
    });
  });

  group('after the PIN', () {
    testWidgets('the wallet opens', (tester) async {
      await pumpApp(tester);
      auth
        ..lock()
        ..authenticate();

      await go(tester, '/home');
      expect(location(), '/home');
      await push(tester, '/settings');
      expect(location(), '/settings');
    });

    testWidgets('setup routes stay closed once a wallet exists', (
      tester,
    ) async {
      await pumpApp(tester);
      auth
        ..lock()
        ..authenticate();

      for (final path in [
        '/setup/first-access',
        '/setup/import-wallet',
        '/setup/pin/new',
        '/setup/create-wallet/display-seeds',
      ]) {
        await go(tester, path);
        expect(location(), '/splash', reason: path);
      }
    });

    testWidgets('the session lock keeps the page under it', (tester) async {
      await pumpApp(tester);
      auth
        ..lock()
        ..authenticate();
      await go(tester, '/home');
      await push(tester, '/settings');

      auth.lockSession();
      await tester.pumpAndSettle();

      expect(location(), '/settings');
      expect(router.routerDelegate.currentConfiguration.matches, hasLength(2));
    });
  });

  group('PIN change', () {
    testWidgets('opens the PIN screens with a valid token only', (
      tester,
    ) async {
      await pumpApp(tester);
      auth
        ..lock()
        ..authenticate();
      await go(tester, '/settings');

      await push(tester, '/setup/pin/new');
      expect(location(), '/splash', reason: 'no token');

      await go(tester, '/settings');
      final token = container
          .read(pinChangeAuthorizationProvider.notifier)
          .issue();
      await push(tester, '/setup/pin/new', extra: token);
      expect(location(), '/setup/pin/new');
      await push(
        tester,
        '/setup/pin/confirm',
        extra: {'pin': '123456', 'authorization': token},
      );
      expect(location(), '/setup/pin/confirm');
    });

    testWidgets('a token that is not the outstanding one is refused', (
      tester,
    ) async {
      await pumpApp(tester);
      auth
        ..lock()
        ..authenticate();
      await go(tester, '/settings');
      final gate = container.read(pinChangeAuthorizationProvider.notifier);
      final old = gate.issue();
      gate.issue();

      await push(tester, '/setup/pin/new', extra: old);

      expect(location(), '/splash');
    });
  });

  group('merchant mode', () {
    testWidgets('a restart in merchant mode opens the kiosk, not the wallet', (
      tester,
    ) async {
      await setMerchantMode(true);
      await pumpApp(tester);
      auth.lock();

      await go(tester, '/merchant/exit');
      expect(location(), '/merchant/exit');
      await go(tester, '/merchant');
      expect(location(), '/merchant');
      await push(tester, '/pix/payment/abc');
      expect(location(), '/pix/payment/abc');

      for (final path in ['/home', '/settings', '/setup/first-access']) {
        await go(tester, path);
        expect(location(), '/merchant/exit', reason: path);
      }
    });

    testWidgets('the kiosk is not left without the exit PIN, even after the '
        'PIN of the session', (tester) async {
      await pumpApp(tester);
      auth
        ..lock()
        ..authenticate();
      await go(tester, '/home');

      // Enter merchant mode from the settings.
      await push(tester, '/merchant');
      await setMerchantMode(true);
      expect(location(), '/merchant');

      await go(tester, '/home');
      expect(location(), '/merchant/exit');

      // The exit: the PIN, then merchant mode off, then back.
      await push(tester, '/setup/pin/verify');
      expect(location(), '/setup/pin/verify');
      auth.authenticate();
      await setMerchantMode(false);
      await go(tester, '/home');
      expect(location(), '/home');
    });
  });

  group('flows', () {
    testWidgets('create a wallet', (tester) async {
      await pumpApp(tester);
      auth.setNoWallet();

      for (final path in [
        '/setup/onboarding',
        '/setup/first-access',
        '/setup/create-wallet/configure-seeds',
        '/setup/create-wallet/display-seeds',
        '/setup/create-wallet/confirm-seeds',
        '/setup/pin/new',
        '/setup/pin/confirm',
      ]) {
        await push(tester, path);
        expect(location(), path);
      }
      auth.completeInitialPinSetup();
      await go(tester, '/setup/biometric');
      expect(location(), '/setup/biometric');
      await go(tester, '/setup/wallet-import-loading');
      expect(location(), '/setup/wallet-import-loading');
      auth.endOnboarding();
      await go(tester, '/home');
      expect(location(), '/home');

      await go(tester, '/setup/biometric');
      expect(location(), '/splash', reason: 'the onboarding is over');
    });

    testWidgets('import a wallet', (tester) async {
      await pumpApp(tester);
      auth.setNoWallet();

      for (final path in [
        '/setup/first-access',
        '/setup/import-wallet',
        '/setup/pin/new',
        '/setup/pin/confirm',
      ]) {
        await push(tester, path);
        expect(location(), path);
      }
      auth.completeInitialPinSetup();
      await go(tester, '/setup/wallet-import-loading');
      expect(location(), '/setup/wallet-import-loading');
      auth.endOnboarding();
      await go(tester, '/home');
      expect(location(), '/home');
    });

    testWidgets('use the wallet of an earlier installation: its PIN opens '
        'the loading of the wallet, then the wallet', (tester) async {
      await pumpApp(tester);
      auth.lock();
      await go(tester, '/setup/wallet-import-loading');
      expect(location(), '/splash', reason: 'not before its PIN');

      auth
        ..authenticate()
        ..openPreviousWallet();
      await go(tester, '/setup/wallet-import-loading');
      expect(location(), '/setup/wallet-import-loading');
      auth.endOnboarding();
      await go(tester, '/home');
      expect(location(), '/home');

      await go(tester, '/setup/wallet-import-loading');
      expect(location(), '/splash', reason: 'the loading is over');
    });

    testWidgets('delete the wallet', (tester) async {
      await pumpApp(tester);
      auth
        ..lock()
        ..authenticate();
      await go(tester, '/settings');
      await push(tester, '/settings/delete-wallet');
      await push(tester, '/settings/delete-wallet/deleting');
      expect(location(), '/settings/delete-wallet/deleting');

      auth.setNoWallet();
      await go(tester, '/setup/onboarding');
      expect(location(), '/setup/onboarding');
      await go(tester, '/home');
      expect(location(), '/splash', reason: 'no wallet any more');
    });

    testWidgets('a cold start returns to the place a navigation asked for', (
      tester,
    ) async {
      await pumpApp(tester);
      auth.lock();

      // A screen pushed before the PIN, as the level listener does.
      await push(tester, '/level-upgrade?oldLevel=1&newLevel=2');
      expect(location(), '/splash');

      auth.authenticate();
      await go(tester, auth.takePendingLocation() ?? '/home');
      expect(
        router.routerDelegate.currentConfiguration.uri.toString(),
        '/level-upgrade?oldLevel=1&newLevel=2',
      );
    });
  });
}
