import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_entry_view.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import '../../../support/fake_pin_kdf.dart';
import '../../../support/memory_key_store.dart';
import '../../../support/pump_app.dart';

const _pin = '111111';
const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

/// Once the PIN is accepted, the screen stays on view while the wallet
/// comes in: the route moves to the home, or the lock fades away. Until
/// it is gone, the form reads as done: Continue never turns active again,
/// and the keypad takes no more digits.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late MemoryKeyStore storage;
  late FakePinKdf kdf;
  late int confirmations;

  setUp(() {
    storage = MemoryKeyStore({mnemonicKey: _phrase});
    kdf = FakePinKdf();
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

  PrimaryButton continueButton(WidgetTester tester) => tester.widget(
    find.ancestor(
      of: find.text(t.common_continue),
      matching: find.byType(PrimaryButton),
    ),
  );

  testWidgets('after the right PIN, Continue stays off and the keypad '
      'closed until the screen is gone', (tester) async {
    await givenPin();
    final app = await open(tester);
    await type(tester, _pin);
    expect(continueButton(tester).isEnabled, isTrue);

    await tester.tap(find.text(t.common_continue));
    await tester.pump(const Duration(milliseconds: 300));
    expect(continueButton(tester).isLoading, isTrue);

    await tester.pump(const Duration(seconds: 2));
    expect(confirmations, 1);

    // The screen is still on view: done, not ready for another PIN.
    final button = continueButton(tester);
    expect(button.isEnabled, isFalse);
    expect(button.isLoading, isFalse);
    expect(
      tester.widget<PinEntryView>(find.byType(PinEntryView)).enabled,
      isFalse,
    );

    // A second tap checks nothing and confirms nothing.
    final verifies = kdf.verifies;
    await tester.tap(find.text(t.common_continue));
    await tester.pump(const Duration(seconds: 2));
    expect(kdf.verifies, verifies);
    expect(confirmations, 1);
    await app.close(tester);
  });
}
