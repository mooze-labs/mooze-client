import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/pin_check_purpose.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import '../../../support/fake_pin_kdf.dart';
import '../../../support/memory_key_store.dart';
import '../../../support/pump_app.dart';

const _pin = '111111';

/// What the device storage or the platform says when it fails.
const _raw = 'RAW PlatformException(errSecInteractionNotAllowed)';

/// Secure storage that fails every read once [failing] is set.
class _FailingStore extends MemoryKeyStore {
  bool failing = false;

  @override
  TaskEither<String, Option<String>> getKey(String key) =>
      failing ? TaskEither.left(_raw) : super.getKey(key);
}

/// A device credential prompt that fails with [code] and the platform's
/// own text.
class _FailingCredential extends FakeBiometrics {
  _FailingCredential(this.code) : super(passcodeDevice);

  final String code;

  @override
  TaskEither<AuthError, bool> unlockWithDeviceCredential({
    required String reason,
    String? title,
    String? subtitle,
  }) => TaskEither.left(AuthError(code: code, message: _raw));
}

/// The PIN screen shows its errors in the user's language: neither the
/// storage text nor the platform's own message reaches the screen.
void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    final t = lookupAppLocalizations(locale);

    Future<TestApp> open(
      WidgetTester tester, {
      required _FailingStore storage,
      required BiometricService biometrics,
      PinCheckPurpose purpose = PinCheckPurpose.sensitiveAction,
    }) async {
      final app = await pumpApp(
        tester,
        locale: locale,
        home: VerifyPinScreen(
          onPinConfirmed: () {},
          forceAuth: true,
          canGoBack: false,
          purpose: purpose,
        ),
        preferences: {DevicePasscodeUnlockNotifier.prefsKey: true},
        overrides: [
          keyStoreProvider.overrideWithValue(storage),
          pinKdfProvider.overrideWithValue(FakePinKdf()),
          biometricServiceProvider.overrideWithValue(biometrics),
          appAuthStateProvider.overrideWithValue(AppAuthState()),
        ],
      );
      await app.settle(tester);
      return app;
    }

    Future<void> givenPin(_FailingStore storage) async {
      final setup = ProviderContainer(
        overrides: [
          keyStoreProvider.overrideWithValue(storage),
          pinKdfProvider.overrideWithValue(FakePinKdf()),
        ],
      );
      addTearDown(setup.dispose);
      final created = await setup
          .read(pinSetupRepositoryProvider)
          .createPin(_pin, authorization: const InitialPinSetup())
          .run();
      expect(created.isRight(), isTrue);
    }

    testWidgets('$locale: a PIN that cannot be checked says so, without the '
        'storage text', (tester) async {
      final storage = _FailingStore();
      await givenPin(storage);
      final app = await open(
        tester,
        storage: storage,
        biometrics: FakeBiometrics(passcodeDevice),
      );

      storage.failing = true;
      for (final digit in _pin.split('')) {
        await tester.tap(find.text(digit).last);
        await tester.pump();
      }
      await tester.tap(find.text(t.common_continue));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text(t.pin_check_unavailable), findsOneWidget);
      expect(find.textContaining('RAW'), findsNothing);
      await app.close(tester);
    });

    testWidgets('$locale: a device credential that cannot be used says so, '
        'without the platform text', (tester) async {
      final storage = _FailingStore();
      await givenPin(storage);
      final app = await open(
        tester,
        storage: storage,
        biometrics: _FailingCredential('NO_DEVICE_CREDENTIAL'),
        purpose: PinCheckPurpose.unlockApp,
      );

      await tester
          .state<VerifyPinScreenState>(find.byType(VerifyPinScreen))
          .debugAuthWithDeviceCredential();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text(t.pin_biometric_unavailable), findsOneWidget);
      expect(find.textContaining('RAW'), findsNothing);
      await app.close(tester);
    });
  }
}
