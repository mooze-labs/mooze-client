import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_dots.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_entry_view.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import '../../../support/fake_pin_kdf.dart';
import '../../../support/memory_key_store.dart';
import '../../../support/pump_app.dart';

const _pin = '111111';

/// A KDF whose checks wait for [release] once [hold] is called: the PIN
/// stays in its check as long as the test needs.
class _HeldVerifyKdf extends FakePinKdf {
  Completer<void>? _held;

  void hold() => _held = Completer<void>();

  void release() => _held?.complete();

  @override
  Future<bool> verify(String pin, String stored) async {
    final held = _held;
    if (held != null) await held.future;
    return super.verify(pin, stored);
  }
}

const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

/// The last digit checks the PIN: there is no button to press. Once the
/// PIN is accepted, the screen stays on view while the wallet comes in:
/// the route moves to the home, or the lock fades away. Until it is gone,
/// the form reads as done: the keypad takes no more digits.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late MemoryKeyStore storage;
  late _HeldVerifyKdf kdf;
  late int confirmations;

  setUp(() {
    storage = MemoryKeyStore({mnemonicKey: _phrase});
    kdf = _HeldVerifyKdf();
    confirmations = 0;
  });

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

  /// The PIN screen. Its confirmation leaves it on view, as a route
  /// transition or the fade of the lock does.
  Future<TestApp> open(WidgetTester tester) async {
    final app = await pumpApp(
      tester,
      home: VerifyPinScreen(
        onPinConfirmed: () => confirmations++,
        forceAuth: true,
        canGoBack: false,
      ),
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
        biometricServiceProvider.overrideWithValue(
          FakeBiometrics(passcodeDevice),
        ),
        appAuthStateProvider.overrideWithValue(AppAuthState()),
      ],
    );
    await app.settle(tester);
    return app;
  }

  Future<void> type(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.text(digit).last);
      await tester.pump();
    }
  }

  PinEntryView entry(WidgetTester tester) =>
      tester.widget<PinEntryView>(find.byType(PinEntryView));

  PinDots dots(WidgetTester tester) =>
      tester.widget<PinDots>(find.byType(PinDots));

  TextButton devicePasscode(WidgetTester tester) => tester.widget(
    find.ancestor(
      of: find.textContaining(t.pin_use_device_password, findRichText: true),
      matching: find.byType(TextButton),
    ),
  );

  testWidgets('the sixth digit checks the PIN, with no button to press', (
    tester,
  ) async {
    await givenPin();
    final app = await open(tester);
    expect(find.text(t.common_continue), findsNothing);

    await type(tester, _pin.substring(0, 5));
    await tester.pump(const Duration(seconds: 2));
    expect(kdf.verifies, 0);
    expect(confirmations, 0);

    await type(tester, _pin.substring(5));
    await tester.pump(const Duration(seconds: 2));
    expect(kdf.verifies, 1);
    expect(confirmations, 1);
    await app.close(tester);
  });

  testWidgets('while the PIN is checked, the dots show the wait and no other '
      'way in starts; once accepted, they turn positive', (tester) async {
    await givenPin();
    final app = await open(tester);
    expect(devicePasscode(tester).onPressed, isNotNull);
    kdf.hold();

    await type(tester, _pin);
    await tester.pump(const Duration(milliseconds: 300));

    expect(dots(tester).busy, isTrue);
    expect(dots(tester).accepted, isFalse);
    expect(entry(tester).enabled, isFalse);
    expect(devicePasscode(tester).onPressed, isNull);
    expect(find.bySemanticsLabel(t.pin_checking), findsOneWidget);

    kdf.release();
    await tester.pump(const Duration(milliseconds: 300));
    expect(dots(tester).busy, isFalse);
    expect(dots(tester).accepted, isTrue);
    expect(devicePasscode(tester).onPressed, isNull);

    await tester.pump(const Duration(seconds: 2));
    expect(confirmations, 1);
    await app.close(tester);
  });

  testWidgets('a wrong PIN ends the wait and opens the keypad and the other '
      'ways in again', (tester) async {
    await givenPin();
    final app = await open(tester);

    await type(tester, '222222');
    await tester.pump(const Duration(seconds: 1));

    expect(dots(tester).busy, isFalse);
    expect(dots(tester).accepted, isFalse);
    expect(dots(tester).hasError, isTrue);
    expect(entry(tester).enabled, isTrue);
    expect(devicePasscode(tester).onPressed, isNotNull);
    expect(confirmations, 0);
    await app.close(tester);
  });

  testWidgets('after the right PIN, the keypad stays closed until the '
      'screen is gone', (tester) async {
    await givenPin();
    final app = await open(tester);
    await type(tester, _pin);

    await tester.pump(const Duration(seconds: 2));
    expect(confirmations, 1);

    // The screen is still on view: done, not ready for another PIN.
    expect(entry(tester).enabled, isFalse);
    expect(entry(tester).busy, isFalse);
    expect(entry(tester).accepted, isTrue);

    // More digits check nothing and confirm nothing.
    final verifies = kdf.verifies;
    await type(tester, _pin);
    await tester.pump(const Duration(seconds: 2));
    expect(kdf.verifies, verifies);
    expect(confirmations, 1);
    await app.close(tester);
  });
}
