import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/recover_pin_screen.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_lockout.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import '../../../support/fake_clock.dart';
import '../../../support/fake_pin_kdf.dart';
import '../../../support/memory_key_store.dart';
import '../../../support/pump_app.dart';

const _pin = '111111';
const _wrong = '222222';
const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late MemoryKeyStore storage;
  late FakePinKdf kdf;
  late FakeBiometrics biometrics;
  late AppAuthState auth;
  late bool confirmed;
  late FakeClock clock;

  setUp(() {
    storage = MemoryKeyStore({mnemonicKey: _phrase});
    kdf = FakePinKdf();
    biometrics = FakeBiometrics(passcodeDevice);
    auth = AppAuthState();
    confirmed = false;
    clock = FakeClock();
  });

  Future<TestApp> open(WidgetTester tester) async {
    final app = await pumpApp(
      tester,
      home: VerifyPinScreen(
        onPinConfirmed: () => confirmed = true,
        forceAuth: true,
        canGoBack: false,
      ),
      routes: [
        GoRoute(
          path: '/setup/pin/recover',
          builder: (_, _) => const RecoverPinScreen(),
        ),
      ],
      stubs: const ['/setup/pin/new'],
      clock: clock,
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
        biometricServiceProvider.overrideWithValue(biometrics),
        appAuthStateProvider.overrideWithValue(auth),
      ],
    );
    await app.settle(tester);
    return app;
  }

  /// The PIN of the wallet, created as the onboarding creates it, before
  /// the PIN screen opens.
  Future<void> givenPin() async {
    final setup = ProviderContainer(
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
      ],
    );
    addTearDown(setup.dispose);
    final r = await setup
        .read(pinSetupRepositoryProvider)
        .createPin(_pin, authorization: const InitialPinSetup())
        .run();
    expect(r.isRight(), isTrue);
  }

  Future<void> type(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.text(digit).last);
      await tester.pump();
    }
  }

  Future<void> enter(WidgetTester tester, String pin) async {
    await type(tester, pin);
    await tester.tap(find.text(t.common_continue));
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Fails until the hard lock, waiting out each delay on the clock and on
  /// the screen's countdown.
  Future<void> lockHard(WidgetTester tester, TestApp app) async {
    for (var i = 0; i < pinHardLockFailures; i++) {
      await enter(tester, _wrong);
      final wait = pinDelayAfter(i + 1);
      if (i + 1 < pinHardLockFailures && wait > Duration.zero) {
        app.clock.advance(wait);
        await tester.pump(wait + const Duration(seconds: 1));
      }
    }
  }

  testWidgets('the fifth wrong PIN turns the keypad off for 30 s, with the '
      'wait on screen; then the right PIN opens', (tester) async {
    await givenPin();
    final app = await open(tester);

    for (var i = 0; i < 5; i++) {
      await enter(tester, _wrong);
    }
    expect(find.text(t.pin_locked_wait('0:30')), findsOneWidget);

    // Typed during the wait: nothing is checked.
    final verifies = kdf.verifies;
    await enter(tester, _pin);
    expect(kdf.verifies, verifies);
    expect(confirmed, isFalse);

    app.clock.advance(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 31));
    expect(find.text(t.pin_attempts_left(5)), findsOneWidget);

    await enter(tester, _pin);
    await tester.pump(const Duration(seconds: 2));
    expect(confirmed, isTrue);
    await app.close(tester);
  });

  testWidgets('a restart in the middle of a wait keeps it: the screen opens '
      'with the keypad off and the time left', (tester) async {
    await givenPin();
    var app = await open(tester);
    for (var i = 0; i < 5; i++) {
      await enter(tester, _wrong);
    }
    app.clock.advance(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 31));
    await enter(tester, _wrong);
    expect(find.text(t.pin_locked_wait('1:00')), findsOneWidget);
    app.clock.advance(const Duration(seconds: 20));
    await app.close(tester);

    // The app is killed and starts again over the same secure storage.
    app = await open(tester);
    // The screen took one second to open.
    expect(find.text(t.pin_locked_wait('0:39')), findsOneWidget);
    final verifies = kdf.verifies;
    await enter(tester, _pin);
    expect(kdf.verifies, verifies);
    expect(confirmed, isFalse);

    app.clock.advance(const Duration(seconds: 40));
    await tester.pump(const Duration(seconds: 41));
    await enter(tester, _wrong);
    expect(find.text(t.pin_locked_wait('5:00')), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('under the hard lock only the recovery phrase opens; the '
      'biometric is not offered', (tester) async {
    biometrics = FakeBiometrics(fingerprintDevice, enabled: true);
    await givenPin();
    final app = await open(tester);
    // The open screen asked the biometric already; settle that prompt.
    for (final p in biometrics.prompts) {
      if (!p.isCompleted) p.complete(const Right(false));
    }
    await app.settle(tester);
    await tester.tap(find.text(t.pin_use_pin));
    await app.settle(tester);

    await lockHard(tester, app);
    expect(find.text(t.pin_hard_locked), findsOneWidget);
    expect(find.text(t.pin_recover_action), findsOneWidget);
    expect(find.byIcon(Icons.fingerprint_rounded), findsNothing);

    app.clock.advance(const Duration(days: 30));
    await enter(tester, _pin);
    await tester.pump(const Duration(seconds: 2));
    expect(confirmed, isFalse);
    await app.close(tester);
  });

  testWidgets('a wrong phrase keeps the lock; the wallet phrase lifts it, '
      'authenticates and opens the new PIN with a change token', (
    tester,
  ) async {
    await givenPin();
    final app = await open(tester);
    await lockHard(tester, app);

    await tester.tap(find.text(t.pin_recover_action));
    await app.settle(tester);
    await tester.enterText(
      find.byType(TextField),
      'legal winner thank year wave sausage worth useful legal winner '
      'thank yellow',
    );
    await tester.tap(find.text(t.pin_recover_confirm));
    await app.settle(tester);
    expect(find.text(t.pin_recover_mismatch), findsOneWidget);
    expect((await app.read(pinServiceProvider).status()).hardLocked, isTrue);
    expect(app.stubs.locations, isEmpty);

    await tester.enterText(find.byType(TextField), _phrase.toUpperCase());
    await tester.tap(find.text(t.pin_recover_confirm));
    await app.settle(tester);

    expect(app.stubs.locations, ['/setup/pin/new']);
    final token = app.stubs.extras.single as PinChangeAuthorization;
    expect(
      app.read(pinChangeAuthorizationProvider.notifier).accepts(token),
      isTrue,
    );
    expect(auth.status, AuthStatus.authenticated);
    expect((await app.read(pinServiceProvider).status()).blocked, isFalse);

    // The new PIN, written with the token, opens the screen.
    final changed = await app
        .read(pinServiceProvider)
        .create('333333', authorization: token)
        .run();
    expect(changed.isRight(), isTrue);
    app.router.go('/');
    await app.settle(tester);
    await enter(tester, '333333');
    await tester.pump(const Duration(seconds: 2));
    expect(confirmed, isTrue);
    await app.close(tester);
  });

  testWidgets('after the phrase the new PIN takes the time it needs: ten '
      'minutes later its token still writes the PIN, once', (tester) async {
    await givenPin();
    final app = await open(tester);
    await lockHard(tester, app);

    await tester.tap(find.text(t.pin_recover_action));
    await app.settle(tester);
    await tester.enterText(find.byType(TextField), _phrase);
    await tester.tap(find.text(t.pin_recover_confirm));
    await app.settle(tester);
    final token = app.stubs.extras.single as PinChangeAuthorization;

    app.clock.advance(const Duration(minutes: 10));
    final gate = app.read(pinChangeAuthorizationProvider.notifier);
    expect(gate.accepts(token), isTrue);
    final pins = app.read(pinServiceProvider);
    final changed = await pins.create('333333', authorization: token).run();
    expect(changed.isRight(), isTrue);

    expect(gate.accepts(token), isFalse);
    final again = await pins.create('444444', authorization: token).run();
    expect(again.getLeft().toNullable(), PinService.unauthorized);
    expect(await pins.verify('333333'), isA<PinAccepted>());
    await app.close(tester);
  });

  testWidgets('the PIN the onboarding creates is the one the PIN screen '
      'checks, through one service and as a v2 hash', (tester) async {
    await givenPin();
    expect(storage.keys[PinService.hashKey], startsWith('v2\$'));
    final app = await open(tester);

    await enter(tester, _pin);
    await tester.pump(const Duration(seconds: 2));
    expect(confirmed, isTrue);
    expect(kdf.verifies, 1);
    await app.close(tester);
  });
}
