import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/pin_check_purpose.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_lockout.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import '../../../support/fake_pin_kdf.dart';
import '../../../support/memory_key_store.dart';
import 'setup_test_app.dart';

const _pin = '111111';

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

/// The PIN check of the app's own route, for each purpose, with the device
/// passcode setting on, off or never chosen, with or without biometrics,
/// and under the hard lock.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late MemoryKeyStore storage;
  late FakePinKdf kdf;
  late _Biometrics biometrics;
  late AppAuthState auth;
  late ProviderContainer container;
  late bool confirmed;

  setUp(() {
    storage = MemoryKeyStore();
    kdf = FakePinKdf();
    confirmed = false;
    // A wallet exists and its PIN is needed.
    auth = AppAuthState()..lock();
  });

  Future<void> givenPin({bool hardLocked = false}) async {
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

  /// Opens the PIN check for [purpose], as its callers push it. [allowed]
  /// null leaves the setting unchosen. With biometrics on, the prompt the
  /// screen opens is dismissed and the user goes to the PIN. Under the hard
  /// lock, only the opening of the app opens a prompt. [onFirstFrame] runs
  /// on the first frame of the screen, while it still loads.
  Future<void> open(
    WidgetTester tester, {
    required PinCheckPurpose purpose,
    required bool? allowed,
    bool biometricsOn = false,
    bool hardLocked = false,
    void Function()? onFirstFrame,
  }) async {
    await givenPin(hardLocked: hardLocked);
    biometrics = _Biometrics(enabled: biometricsOn);
    SharedPreferences.setMockInitialValues({
      if (allowed != null) DevicePasscodeUnlockNotifier.prefsKey: allowed,
    });
    final prefs = await SharedPreferences.getInstance();
    usePhoneSize(tester);
    final router = GoRouter(
      initialLocation: '/before',
      routes: [
        GoRoute(path: '/before', builder: (_, _) => const Scaffold()),
        _route('/setup/pin/verify'),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      setupTestApp(
        router: router,
        overrides: [
          biometricServiceProvider.overrideWithValue(biometrics),
          sharedPreferencesProvider.overrideWithValue(prefs),
          keyStoreProvider.overrideWithValue(storage),
          pinKdfProvider.overrideWithValue(kdf),
          appAuthStateProvider.overrideWithValue(auth),
        ],
      ),
    );
    router.push(
      '/setup/pin/verify',
      extra: VerifyPinArgs(
        onPinConfirmed: () => confirmed = true,
        forceAuth: true,
        canGoBack: purpose != PinCheckPurpose.unlockApp,
        purpose: purpose,
      ),
    );
    if (onFirstFrame != null) {
      // The router builds the route a few frames after the push, with no
      // time passing.
      for (var i = 0; i < 5; i++) {
        if (find.byType(VerifyPinScreen).evaluate().isNotEmpty) break;
        await tester.pump();
      }
      onFirstFrame();
    }
    await settle(tester);
    container = ProviderScope.containerOf(
      tester.element(find.byType(VerifyPinScreen)),
    );
    if (biometricsOn && (!hardLocked || purpose == PinCheckPurpose.unlockApp)) {
      biometrics.prompts.single.complete(const Right(false));
      await settle(tester);
      await tester.tap(find.text(t.pin_use_pin));
      await settle(tester);
    }
  }

  Finder devicePasscode() =>
      find.textContaining(t.pin_use_device_password, findRichText: true);

  Finder biometricKey() => find.byIcon(Icons.fingerprint_rounded);

  VerifyPinScreenState screen(WidgetTester tester) =>
      tester.state<VerifyPinScreenState>(find.byType(VerifyPinScreen));

  Future<bool> stillHardLocked() async =>
      (await container.read(pinServiceProvider).status()).hardLocked;

  group('the app bar', () {
    Finder title() => find.text(t.pin_validate_security);

    for (final biometricsOn in [false, true]) {
      testWidgets('opening the app says the security check from the first '
          'frame to the PIN, biometrics ${biometricsOn ? 'on' : 'off'}', (
        tester,
      ) async {
        await open(
          tester,
          purpose: PinCheckPurpose.unlockApp,
          allowed: true,
          biometricsOn: biometricsOn,
          onFirstFrame: () => expect(title(), findsOneWidget),
        );

        // The PIN shows, with the device passcode next to it.
        expect(devicePasscode(), findsOneWidget);
        expect(title(), findsOneWidget);
      });
    }
  });

  group('opening the app, with the setting on', () {
    testWidgets('offers the device passcode with biometrics off', (
      tester,
    ) async {
      await open(tester, purpose: PinCheckPurpose.unlockApp, allowed: true);

      expect(devicePasscode(), findsOneWidget);
      expect(
        find.text('${t.pin_forgot} ${t.pin_use_device_password}'),
        findsOneWidget,
      );
      expect(biometricKey(), findsNothing);
    });

    testWidgets('offers it with biometrics on, next to the biometric key', (
      tester,
    ) async {
      await open(
        tester,
        purpose: PinCheckPurpose.unlockApp,
        allowed: true,
        biometricsOn: true,
      );

      expect(biometricKey(), findsOneWidget);
      expect(devicePasscode(), findsOneWidget);
    });

    testWidgets('offers it when the user never chose: the default is on', (
      tester,
    ) async {
      await open(tester, purpose: PinCheckPurpose.unlockApp, allowed: null);

      expect(devicePasscode(), findsOneWidget);
    });

    testWidgets('a confirmed device passcode opens the app', (tester) async {
      await open(
        tester,
        purpose: PinCheckPurpose.unlockApp,
        allowed: true,
        biometricsOn: true,
      );

      await tester.tap(devicePasscode());
      await tester.pump();
      expect(biometrics.passcodePrompts, hasLength(1));
      expect(confirmed, isFalse);

      biometrics.passcodePrompts.single.complete(const Right(true));
      await settle(tester);

      expect(confirmed, isTrue);
      expect(auth.status, AuthStatus.authenticated);
    });

    testWidgets('a cancelled prompt stays on the PIN, still locked', (
      tester,
    ) async {
      await open(tester, purpose: PinCheckPurpose.unlockApp, allowed: true);

      await tester.tap(devicePasscode());
      await tester.pump();
      biometrics.passcodePrompts.single.complete(const Right(false));
      await settle(tester);

      expect(confirmed, isFalse);
      expect(auth.status, AuthStatus.locked);
      expect(find.byType(VerifyPinScreen), findsOneWidget);
      expect(devicePasscode(), findsOneWidget);
    });

    testWidgets('under the hard lock it offers the phrase and the device '
        'passcode; the passcode opens the app and the PIN stays locked', (
      tester,
    ) async {
      await open(
        tester,
        purpose: PinCheckPurpose.unlockApp,
        allowed: true,
        biometricsOn: true,
        hardLocked: true,
      );

      expect(find.text(t.pin_hard_locked), findsOneWidget);
      expect(find.text(t.pin_recover_action), findsOneWidget);
      expect(devicePasscode(), findsOneWidget);
      // The hard lock blocks guessing the PIN; the biometric is the owner.
      expect(biometricKey(), findsOneWidget);

      await tester.tap(devicePasscode());
      await tester.pump();
      biometrics.passcodePrompts.single.complete(const Right(true));
      await settle(tester);

      expect(confirmed, isTrue);
      expect(auth.status, AuthStatus.authenticated);
      // The hard lock blocks the PIN alone; only the phrase lifts it.
      expect(await stillHardLocked(), isTrue);
    });

    testWidgets('both ways out of the hard lock fit a small phone', (
      tester,
    ) async {
      await open(
        tester,
        purpose: PinCheckPurpose.unlockApp,
        allowed: true,
        hardLocked: true,
      );
      tester.view.physicalSize = const Size(320, 568) * 3;
      await settle(tester);

      expect(tester.takeException(), isNull);
      await tester.ensureVisible(devicePasscode());
      await tester.tap(devicePasscode());
      await tester.pump();
      expect(biometrics.passcodePrompts, hasLength(1));
    });
  });

  group('opening the app, with the setting off', () {
    for (final biometricsOn in [false, true]) {
      testWidgets('offers no device passcode, biometrics '
          '${biometricsOn ? 'on' : 'off'}', (tester) async {
        await open(
          tester,
          purpose: PinCheckPurpose.unlockApp,
          allowed: false,
          biometricsOn: biometricsOn,
        );

        expect(devicePasscode(), findsNothing);
        await screen(tester).debugAuthWithDeviceCredential();
        await settle(tester);
        expect(biometrics.passcodePrompts, isEmpty);
        expect(confirmed, isFalse);
      });
    }

    testWidgets('under the hard lock only the phrase is offered', (
      tester,
    ) async {
      await open(
        tester,
        purpose: PinCheckPurpose.unlockApp,
        allowed: false,
        hardLocked: true,
      );

      expect(find.text(t.pin_recover_action), findsOneWidget);
      expect(devicePasscode(), findsNothing);
      await screen(tester).debugAuthWithDeviceCredential();
      await settle(tester);
      expect(biometrics.passcodePrompts, isEmpty);
      expect(confirmed, isFalse);
    });
  });

  /// Checks that nothing offers or runs the device passcode, and that the
  /// hard lock leaves the recovery phrase alone.
  Future<void> expectNoDevicePasscode(
    WidgetTester tester, {
    required bool hardLocked,
  }) async {
    expect(find.byType(VerifyPinScreen), findsOneWidget);
    expect(devicePasscode(), findsNothing);
    if (hardLocked) {
      expect(find.text(t.pin_recover_action), findsOneWidget);
      expect(biometrics.prompts, isEmpty);
      expect(biometricKey(), findsNothing);
    }
    await screen(tester).debugAuthWithDeviceCredential();
    await settle(tester);
    expect(biometrics.passcodePrompts, isEmpty);
    expect(confirmed, isFalse);
  }

  // Seed reveal, deletion, PIN change, security settings, merchant mode
  // exit: the device passcode while the user allows it.
  group('a sensitive action, with the setting on', () {
    for (final biometricsOn in [false, true]) {
      testWidgets('offers the device passcode, biometrics '
          '${biometricsOn ? 'on' : 'off'}', (tester) async {
        await open(
          tester,
          purpose: PinCheckPurpose.sensitiveAction,
          allowed: true,
          biometricsOn: biometricsOn,
        );

        expect(
          find.text('${t.pin_forgot} ${t.pin_use_device_password}'),
          findsOneWidget,
        );
        expect(biometricKey(), biometricsOn ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('offers it when the user never chose: the default is on', (
      tester,
    ) async {
      await open(
        tester,
        purpose: PinCheckPurpose.sensitiveAction,
        allowed: null,
      );

      expect(devicePasscode(), findsOneWidget);
    });

    testWidgets('a confirmed device passcode goes on with the action, and '
        'the wrong PINs typed before no longer count', (tester) async {
      await open(
        tester,
        purpose: PinCheckPurpose.sensitiveAction,
        allowed: true,
      );
      await container.read(pinServiceProvider).verify('222222');
      expect((await container.read(pinServiceProvider).status()).failures, 1);

      await tester.tap(devicePasscode());
      await tester.pump();
      expect(biometrics.passcodePrompts, hasLength(1));
      expect(confirmed, isFalse);

      biometrics.passcodePrompts.single.complete(const Right(true));
      await settle(tester);

      expect(confirmed, isTrue);
      expect(auth.status, AuthStatus.authenticated);
      expect((await container.read(pinServiceProvider).status()).failures, 0);
    });

    testWidgets('a cancelled prompt stays on the PIN', (tester) async {
      await open(
        tester,
        purpose: PinCheckPurpose.sensitiveAction,
        allowed: true,
      );

      await tester.tap(devicePasscode());
      await tester.pump();
      biometrics.passcodePrompts.single.complete(const Right(false));
      await settle(tester);

      expect(confirmed, isFalse);
      expect(find.byType(VerifyPinScreen), findsOneWidget);
      expect(devicePasscode(), findsOneWidget);
    });

    for (final biometricsOn in [false, true]) {
      testWidgets('under the hard lock, the recovery phrase alone, '
          'biometrics ${biometricsOn ? 'on' : 'off'}', (tester) async {
        await open(
          tester,
          purpose: PinCheckPurpose.sensitiveAction,
          allowed: true,
          biometricsOn: biometricsOn,
          hardLocked: true,
        );

        await expectNoDevicePasscode(tester, hardLocked: true);
      });
    }

    test('a caller that names no purpose is a sensitive action', () {
      expect(VerifyPinArgs().purpose, PinCheckPurpose.sensitiveAction);
      expect(
        VerifyPinScreen(onPinConfirmed: () {}).purpose,
        PinCheckPurpose.sensitiveAction,
      );
    });
  });

  // The owner turned it off: whoever knows the device passcode, an
  // employee in merchant mode for one, needs the app PIN.
  group('a sensitive action, with the setting off', () {
    for (final (biometricsOn, hardLocked) in [
      (false, false),
      (true, false),
      (false, true),
    ]) {
      testWidgets('offers no device passcode, biometrics '
          '${biometricsOn ? 'on' : 'off'}'
          '${hardLocked ? ', under the hard lock' : ''}', (tester) async {
        await open(
          tester,
          purpose: PinCheckPurpose.sensitiveAction,
          allowed: false,
          biometricsOn: biometricsOn,
          hardLocked: hardLocked,
        );

        await expectNoDevicePasscode(tester, hardLocked: hardLocked);
      });
    }
  });

  // The reinstall erased the choice, so the setting reads its default, on.
  group('the wallet of an earlier installation, with the setting on', () {
    for (final (biometricsOn, hardLocked) in [
      (false, false),
      (true, false),
      (false, true),
    ]) {
      testWidgets('offers no device passcode, biometrics '
          '${biometricsOn ? 'on' : 'off'}'
          '${hardLocked ? ', under the hard lock' : ''}', (tester) async {
        await open(
          tester,
          purpose: PinCheckPurpose.earlierInstallation,
          allowed: null,
          biometricsOn: biometricsOn,
          hardLocked: hardLocked,
        );

        await expectNoDevicePasscode(tester, hardLocked: hardLocked);
      });
    }
  });
}
