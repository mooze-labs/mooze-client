import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/session_lock_controller.dart';
import 'package:mooze_mobile/app/session/session_lock_state.dart';
import 'package:mooze_mobile/app/session/widgets/session_lock_gate.dart';
import 'package:mooze_mobile/app/session/widgets/wallet_lock_overlay.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/new_pin_setup.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/recover_pin_screen.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/routes.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_lockout.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/authentication/fake_biometrics.dart';
import '../../support/fake_clock.dart';
import '../../support/fake_pin_kdf.dart';
import '../../support/memory_key_store.dart';

const _pin = '111111';
const _newPin = '333333';
const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';
const _screenshots = MethodChannel('com.flutterplaza.no_screenshot_methods');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// Biometrics whose device-credential prompts the test settles too.
class _Biometrics extends FakeBiometrics {
  _Biometrics({required bool enabled})
    : super(fingerprintDevice, enabled: enabled);

  final passcodePrompts = <Completer<Either<AuthError, bool>>>[];

  @override
  TaskEither<AuthError, bool> unlockWithDeviceCredential({
    required String reason,
    String? title,
    String? subtitle,
  }) {
    final prompt = Completer<Either<AuthError, bool>>();
    passcodePrompts.add(prompt);
    return TaskEither(() => prompt.future);
  }
}

GoRoute _route(String path) =>
    setupRoutes.whereType<GoRoute>().singleWhere((route) => route.path == path);

/// The lock of the session for a user who forgot the PIN: the device
/// passcode, and the recovery phrase under the hard lock. The app is built
/// as `main.dart` builds it: the router of the app with its guard, and the
/// lock above the router's navigator.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late MemoryKeyStore storage;
  late FakePinKdf kdf;
  late _Biometrics biometrics;
  late AppAuthState auth;
  late ProviderContainer container;
  late FakeClock clock;

  setUp(() {
    clock = FakeClock();
    storage = MemoryKeyStore({mnemonicKey: _phrase});
    kdf = FakePinKdf();
    auth = AppAuthState();
    // The platform applies screen protection at once.
    _messenger.setMockMethodCallHandler(_screenshots, (_) async => true);
  });

  tearDown(() => _messenger.setMockMethodCallHandler(_screenshots, null));

  Future<void> settle(WidgetTester tester, {int frames = 10}) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> givenPin({required bool hardLocked}) async {
    final setup = ProviderContainer(
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
      ],
    );
    addTearDown(setup.dispose);
    final created = await setup
        .read(pinSetupRepositoryProvider)
        .createPin(_pin, authorization: const InitialPinSetup())
        .run();
    expect(created.isRight(), isTrue);
    if (hardLocked) {
      storage.keys[PinService.lockoutKey] = const PinLockout(
        failures: pinHardLockFailures,
        hardLocked: true,
      ).encode();
    }
  }

  bool locked() =>
      container.read(sessionLockControllerProvider) == SessionLockState.locked;

  /// Whether the cover is off the screen.
  bool coverGone(WidgetTester tester) => tester
      .widget<Offstage>(
        find
            .descendant(
              of: find.byType(WalletLockOverlay),
              matching: find.byType(Offstage, skipOffstage: false),
              skipOffstage: false,
            )
            .first,
      )
      .offstage;

  /// The user unlocked the app and opened the wallet; the app comes back
  /// after the timeout, locked. [allowed] null leaves the device passcode
  /// setting unchosen. With biometrics on, the prompt the lock opens is
  /// dismissed and the user chooses the PIN, unless [choosePin] is false.
  Future<GoRouter> resumeLocked(
    WidgetTester tester, {
    required bool? allowed,
    bool biometricsOn = false,
    bool hardLocked = false,
    bool choosePin = true,
  }) async {
    ScreenSecurityController.instance.reset();
    await givenPin(hardLocked: hardLocked);
    biometrics = _Biometrics(enabled: biometricsOn);
    SharedPreferences.setMockInitialValues({
      if (allowed != null) DevicePasscodeUnlockNotifier.prefsKey: allowed,
    });
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        biometricServiceProvider.overrideWithValue(biometrics),
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
        appAuthStateProvider.overrideWithValue(auth),
        clockProvider.overrideWithValue(clock),
      ],
    );
    addTearDown(container.dispose);
    final router = createAppRouter(
      navigatorKey: rootNavigatorKey,
      authState: auth,
      routes: [
        GoRoute(
          path: '/splash',
          builder: (_, _) => const Scaffold(body: Text('splash')),
        ),
        GoRoute(
          path: '/home',
          builder: (_, _) =>
              const Scaffold(body: Center(child: Text('wallet'))),
        ),
        _route('/setup/pin/new'),
        _route('/setup/pin/confirm'),
      ],
    );
    addTearDown(router.dispose);
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
          builder: (context, navigator) => Theme(
            data: AppTheme.darkTheme(context),
            child: Stack(children: [navigator!, const SessionLockGate()]),
          ),
        ),
      ),
    );
    auth.authenticate();
    router.go('/home');
    await settle(tester);
    expect(find.text('wallet'), findsOneWidget);

    container.read(sessionLockControllerProvider.notifier)
      ..debugSetBackgroundedAt(DateTime(2000))
      ..onResumed();
    await settle(tester);
    expect(locked(), isTrue);
    if (biometricsOn && choosePin) {
      biometrics.prompts.single.complete(const Right(false));
      await settle(tester);
      await tester.tap(find.text(t.pin_use_pin));
      await settle(tester);
    }
    return router;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  Finder devicePasscode() =>
      find.textContaining(t.pin_use_device_password, findRichText: true);

  /// Opens the recovery on the lock and gives it the wallet phrase: the new
  /// PIN opens on the router.
  Future<void> recover(WidgetTester tester) async {
    await tester.tap(find.text(t.pin_recover_action));
    await settle(tester);
    await tester.enterText(find.byType(TextField), _phrase);
    await tester.tap(find.text(t.pin_recover_confirm));
    await settle(tester, frames: 20);
    expect(find.byType(NewPinSetupScreen).hitTestable(), findsOneWidget);
  }

  /// Types [pin] on the keypad and taps [action].
  Future<void> enterPin(
    WidgetTester tester,
    String pin, {
    required String action,
  }) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.text(digit).last);
      await tester.pump();
    }
    await tester.tap(find.text(action).last);
    await settle(tester);
  }

  group('the device passcode, with the setting on', () {
    testWidgets('is offered with biometrics off', (tester) async {
      await resumeLocked(tester, allowed: true);

      expect(devicePasscode().hitTestable(), findsOneWidget);
      await close(tester);
    });

    testWidgets('is offered with biometrics on, next to the biometric key', (
      tester,
    ) async {
      await resumeLocked(tester, allowed: true, biometricsOn: true);

      expect(find.byIcon(Icons.fingerprint_rounded), findsOneWidget);
      expect(devicePasscode().hitTestable(), findsOneWidget);
      await close(tester);
    });

    testWidgets('is offered when the user never chose', (tester) async {
      await resumeLocked(tester, allowed: null);

      expect(devicePasscode().hitTestable(), findsOneWidget);
      await close(tester);
    });

    testWidgets('a confirmed passcode unlocks the session', (tester) async {
      await resumeLocked(tester, allowed: true, biometricsOn: true);

      await tester.tap(devicePasscode());
      await tester.pump();
      expect(biometrics.passcodePrompts, hasLength(1));
      expect(locked(), isTrue);

      biometrics.passcodePrompts.single.complete(const Right(true));
      await settle(tester);

      expect(locked(), isFalse);
      expect(auth.status, AuthStatus.authenticated);
      expect(coverGone(tester), isTrue);
      expect(find.text('wallet').hitTestable(), findsOneWidget);
      await close(tester);
    });

    testWidgets('a cancelled prompt keeps the lock', (tester) async {
      await resumeLocked(tester, allowed: true);

      await tester.tap(devicePasscode());
      await tester.pump();
      biometrics.passcodePrompts.single.complete(const Right(false));
      await settle(tester);

      expect(locked(), isTrue);
      expect(auth.status, AuthStatus.locked);
      expect(coverGone(tester), isFalse);
      expect(devicePasscode().hitTestable(), findsOneWidget);
      await close(tester);
    });

    testWidgets('under the hard lock it is offered with the phrase, and '
        'unlocks the session; the PIN stays locked', (tester) async {
      await resumeLocked(tester, allowed: true, hardLocked: true);

      expect(find.text(t.pin_hard_locked), findsOneWidget);
      expect(find.text(t.pin_recover_action).hitTestable(), findsOneWidget);
      expect(devicePasscode().hitTestable(), findsOneWidget);

      await tester.tap(devicePasscode());
      await tester.pump();
      biometrics.passcodePrompts.single.complete(const Right(true));
      await settle(tester);

      expect(locked(), isFalse);
      expect(coverGone(tester), isTrue);
      final status = await container.read(pinServiceProvider).status();
      expect(status.hardLocked, isTrue);
      await close(tester);
    });
  });

  group('the device passcode, with the setting off', () {
    for (final biometricsOn in [false, true]) {
      testWidgets('is not offered, biometrics '
          '${biometricsOn ? 'on' : 'off'}', (tester) async {
        await resumeLocked(tester, allowed: false, biometricsOn: biometricsOn);

        expect(find.text(t.pin_validate_body).hitTestable(), findsOneWidget);
        expect(
          find.byIcon(Icons.fingerprint_rounded),
          biometricsOn ? findsOneWidget : findsNothing,
        );
        expect(devicePasscode(), findsNothing);
        await close(tester);
      });
    }

    testWidgets('under the hard lock, only the phrase is offered', (
      tester,
    ) async {
      await resumeLocked(tester, allowed: false, hardLocked: true);

      expect(find.text(t.pin_recover_action).hitTestable(), findsOneWidget);
      expect(devicePasscode(), findsNothing);
      await close(tester);
    });
  });

  group('the biometric under the hard lock of the PIN', () {
    testWidgets('the lock asks it at once, and it opens the session; the PIN '
        'stays locked', (tester) async {
      await resumeLocked(
        tester,
        allowed: false,
        biometricsOn: true,
        hardLocked: true,
        choosePin: false,
      );

      expect(biometrics.prompts, hasLength(1));
      biometrics.prompts.single.complete(const Right(true));
      await settle(tester, frames: 20);

      expect(locked(), isFalse);
      expect(coverGone(tester), isTrue);
      final status = await container.read(pinServiceProvider).status();
      expect(status.hardLocked, isTrue);
      await close(tester);
    });

    testWidgets('the PIN keypad keeps its key, next to the phrase', (
      tester,
    ) async {
      await resumeLocked(
        tester,
        allowed: false,
        biometricsOn: true,
        hardLocked: true,
      );

      expect(find.text(t.pin_hard_locked), findsOneWidget);
      expect(find.text(t.pin_recover_action).hitTestable(), findsOneWidget);
      final key = find.byIcon(Icons.fingerprint_rounded);
      expect(key.hitTestable(), findsOneWidget);

      await tester.tap(key);
      await tester.pump();
      expect(biometrics.prompts, hasLength(2));
      biometrics.prompts.last.complete(const Right(true));
      await settle(tester, frames: 20);

      expect(locked(), isFalse);
      expect(coverGone(tester), isTrue);
      await close(tester);
    });
  });

  group('the recovery with the phrase', () {
    testWidgets('opens on the lock, where the user sees it, and the way back '
        'is the PIN keypad', (tester) async {
      await resumeLocked(tester, allowed: false, hardLocked: true);

      await tester.tap(find.text(t.pin_recover_action));
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(RecoverPinScreen).hitTestable(), findsOneWidget);
      expect(find.text(t.pin_recover_title).hitTestable(), findsOneWidget);
      expect(locked(), isTrue);
      expect(coverGone(tester), isFalse);
      // The same protection as the route of the recovery.
      expect(ScreenSecurityController.instance.isProtected, isTrue);

      await tester.tap(find.byType(BackButton));
      await settle(tester);

      expect(find.byType(RecoverPinScreen), findsNothing);
      expect(find.text(t.pin_recover_action).hitTestable(), findsOneWidget);
      expect(ScreenSecurityController.instance.isProtected, isFalse);
      expect(locked(), isTrue);
      await close(tester);
    });

    testWidgets('a wrong phrase keeps the lock; the wallet phrase opens the '
        'new PIN, and the user unlocks with it', (tester) async {
      final router = await resumeLocked(
        tester,
        allowed: false,
        hardLocked: true,
      );

      await tester.tap(find.text(t.pin_recover_action));
      await settle(tester);
      await tester.enterText(
        find.byType(TextField),
        'legal winner thank year wave sausage worth useful legal winner '
        'thank yellow',
      );
      await tester.tap(find.text(t.pin_recover_confirm));
      await settle(tester);
      expect(find.text(t.pin_recover_mismatch), findsOneWidget);
      expect(locked(), isTrue);
      expect(auth.status, AuthStatus.locked);

      await tester.enterText(find.byType(TextField), _phrase);
      await tester.tap(find.text(t.pin_recover_confirm));
      await settle(tester, frames: 20);

      // The new PIN shows, on the router, with the cover gone.
      expect(locked(), isFalse);
      expect(coverGone(tester), isTrue);
      expect(find.byType(NewPinSetupScreen).hitTestable(), findsOneWidget);
      expect(router.state.matchedLocation, '/setup/pin/new');
      final pins = container.read(pinServiceProvider);
      expect((await pins.status()).blocked, isFalse);

      // No minute to beat: the user takes the time they need.
      clock.advance(const Duration(minutes: 10));
      await enterPin(tester, _newPin, action: t.common_continue);
      clock.advance(const Duration(minutes: 10));
      await enterPin(tester, _newPin, action: t.common_confirm);

      // Back where the user was, with the new PIN.
      expect(find.text(t.pin_change_unauthorized), findsNothing);
      expect(find.text('wallet').hitTestable(), findsOneWidget);
      expect(router.state.matchedLocation, '/home');
      expect(await pins.verify(_newPin), isA<PinAccepted>());
      await close(tester);
    });

    testWidgets('leaving the new PIN withdraws its token: the PIN of before '
        'opens again, and the new PIN does not open with it', (tester) async {
      final router = await resumeLocked(
        tester,
        allowed: false,
        hardLocked: true,
      );
      await recover(tester);
      final token = container.read(pinChangeAuthorizationProvider)!;

      await tester.tap(find.byType(BackButton));
      await settle(tester);

      expect(router.state.matchedLocation, '/home');
      final gate = container.read(pinChangeAuthorizationProvider.notifier);
      expect(gate.accepts(token), isFalse);
      final pins = container.read(pinServiceProvider);
      expect(await pins.verify(_pin), isA<PinAccepted>());

      router.push('/setup/pin/new', extra: token);
      await settle(tester);
      expect(find.byType(NewPinSetupScreen), findsNothing);
      await close(tester);
    });

    testWidgets('leaving at the confirmation withdraws it too', (tester) async {
      final router = await resumeLocked(
        tester,
        allowed: false,
        hardLocked: true,
      );
      await recover(tester);
      final token = container.read(pinChangeAuthorizationProvider)!;
      await enterPin(tester, _newPin, action: t.common_continue);
      expect(router.state.matchedLocation, '/setup/pin/confirm');
      expect(
        container.read(pinChangeAuthorizationProvider.notifier).accepts(token),
        isTrue,
      );

      await tester.tap(find.byType(BackButton));
      await settle(tester);

      expect(router.state.matchedLocation, '/home');
      expect(
        container.read(pinChangeAuthorizationProvider.notifier).accepts(token),
        isFalse,
      );
      final pins = container.read(pinServiceProvider);
      expect(await pins.verify(_pin), isA<PinAccepted>());
      await close(tester);
    });
  });
}
