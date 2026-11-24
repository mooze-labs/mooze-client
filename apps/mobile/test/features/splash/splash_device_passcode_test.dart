import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/features/splash/presentation/splash_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/routes.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_lockout.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/has_pin_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/mnemonic_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';

import '../../shared/authentication/fake_biometrics.dart';
import '../../support/fake_pin_kdf.dart';
import '../../support/memory_key_store.dart';
import '../../support/pump_app.dart';

const _pin = '111111';
const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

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

/// The PIN of a cold start, opened by the splash through the app's own
/// route: the device passcode stands in for a forgotten PIN while the user
/// allows it.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late MemoryKeyStore storage;
  late FakePinKdf kdf;
  late _Biometrics biometrics;
  late AppAuthState auth;

  setUp(() {
    storage = MemoryKeyStore({mnemonicKey: _phrase});
    kdf = FakePinKdf();
    auth = AppAuthState();
  });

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

  /// Launches the app on a wallet of this installation. [allowed] null
  /// leaves the device passcode setting unchosen. With biometrics on, the
  /// prompt the PIN screen opens is dismissed and the user goes to the PIN,
  /// unless [choosePin] is false.
  Future<TestApp> launch(
    WidgetTester tester, {
    required bool? allowed,
    bool biometricsOn = false,
    bool hardLocked = false,
    bool choosePin = true,
  }) async {
    await givenPin(hardLocked: hardLocked);
    biometrics = _Biometrics(enabled: biometricsOn);
    final app = await pumpApp(
      tester,
      routes: [
        GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
        setupRoutes.whereType<GoRoute>().singleWhere(
          (route) => route.path == '/setup/pin/verify',
        ),
      ],
      initialLocation: '/splash',
      stubs: const ['/home'],
      // The splash opens the wallet on the root navigator of the app.
      navigatorKey: rootNavigatorKey,
      preferences: {
        PreviousInstall.installIdKey: 'install-1',
        if (allowed != null) DevicePasscodeUnlockNotifier.prefsKey: allowed,
      },
      overrides: [
        mnemonicProvider.overrideWith((_) async => const Option.of(_phrase)),
        hasPinProvider.overrideWith((_) async => true),
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
        biometricServiceProvider.overrideWithValue(biometrics),
        appAuthStateProvider.overrideWithValue(auth),
      ],
    );
    await app.settle(tester, frames: 30);
    expect(find.byType(VerifyPinScreen), findsOneWidget);
    if (biometricsOn && choosePin) {
      biometrics.prompts.single.complete(const Right(false));
      await app.settle(tester);
      await tester.tap(find.text(t.pin_use_pin));
      await app.settle(tester);
    }
    return app;
  }

  Finder devicePasscode() =>
      find.textContaining(t.pin_use_device_password, findRichText: true);

  testWidgets('with the setting on, the PIN offers the device passcode', (
    tester,
  ) async {
    final app = await launch(tester, allowed: true);

    expect(devicePasscode().hitTestable(), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('with the setting on and biometrics on, it is offered next to '
      'the biometric key', (tester) async {
    final app = await launch(tester, allowed: true, biometricsOn: true);

    expect(find.byIcon(Icons.fingerprint_rounded), findsOneWidget);
    expect(devicePasscode().hitTestable(), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a user who never chose has it on', (tester) async {
    final app = await launch(tester, allowed: null);

    expect(devicePasscode().hitTestable(), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('with the setting off, it is not offered', (tester) async {
    final app = await launch(tester, allowed: false, biometricsOn: true);

    expect(find.byIcon(Icons.fingerprint_rounded), findsOneWidget);
    expect(devicePasscode(), findsNothing);
    await app.close(tester);
  });

  testWidgets('a confirmed device passcode opens the wallet', (tester) async {
    final app = await launch(tester, allowed: true);

    await tester.tap(devicePasscode());
    await tester.pump();
    expect(biometrics.passcodePrompts, hasLength(1));
    biometrics.passcodePrompts.single.complete(const Right(true));
    await app.settle(tester);

    expect(app.stubs.locations, ['/home']);
    expect(auth.status, AuthStatus.authenticated);
    await app.close(tester);
  });

  testWidgets('a cancelled prompt stays on the PIN', (tester) async {
    final app = await launch(tester, allowed: true);

    await tester.tap(devicePasscode());
    await tester.pump();
    biometrics.passcodePrompts.single.complete(const Right(false));
    await app.settle(tester);

    expect(app.stubs.locations, isEmpty);
    expect(auth.status, AuthStatus.locked);
    expect(find.byType(VerifyPinScreen), findsOneWidget);
    await app.close(tester);
  });

  group('under the hard lock of the PIN', () {
    testWidgets('Face ID is asked at once and opens the wallet; the PIN '
        'stays locked', (tester) async {
      final app = await launch(
        tester,
        allowed: false,
        biometricsOn: true,
        hardLocked: true,
        choosePin: false,
      );

      expect(biometrics.prompts, hasLength(1));
      biometrics.prompts.single.complete(const Right(true));
      await app.settle(tester, frames: 30);

      expect(app.stubs.locations, ['/home']);
      expect(auth.status, AuthStatus.authenticated);
      final status = await app.read(pinServiceProvider).status();
      expect(status.hardLocked, isTrue);
      await app.close(tester);
    });

    testWidgets('the PIN keypad keeps the biometric key, the phrase and the '
        'device passcode', (tester) async {
      final app = await launch(
        tester,
        allowed: true,
        biometricsOn: true,
        hardLocked: true,
      );

      expect(find.text(t.pin_hard_locked), findsOneWidget);
      expect(find.text(t.pin_recover_action).hitTestable(), findsOneWidget);
      expect(devicePasscode().hitTestable(), findsOneWidget);
      final key = find.byIcon(Icons.fingerprint_rounded);
      expect(key.hitTestable(), findsOneWidget);

      await tester.tap(key);
      await tester.pump();
      expect(biometrics.prompts, hasLength(2));
      biometrics.prompts.last.complete(const Right(true));
      await app.settle(tester, frames: 30);

      expect(app.stubs.locations, ['/home']);
      await app.close(tester);
    });
  });
}
