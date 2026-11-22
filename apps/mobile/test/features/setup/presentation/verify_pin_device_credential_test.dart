import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import 'setup_test_app.dart';

/// Biometrics turned off, and a device credential that records each use.
class _Biometrics extends FakeBiometrics {
  _Biometrics() : super(fingerprintDevice);

  int deviceCredentialCalls = 0;

  @override
  TaskEither<AuthError, bool> unlockWithDeviceCredential({
    required String reason,
    String? title,
    String? subtitle,
  }) {
    deviceCredentialCalls++;
    return TaskEither.right(true);
  }
}

GoRoute _route(String path) =>
    setupRoutes.whereType<GoRoute>().singleWhere((route) => route.path == path);

void main() {
  late _Biometrics biometrics;
  late bool confirmed;

  setUp(() {
    biometrics = _Biometrics();
    confirmed = false;
  });

  /// The PIN check over another screen, with biometrics off.
  Future<void> open(
    WidgetTester tester, {
    required bool forceAuth,
    required bool devicePasscodeAllowed,
  }) async {
    SharedPreferences.setMockInitialValues({
      DevicePasscodeUnlockNotifier.prefsKey: devicePasscodeAllowed,
    });
    final prefs = await SharedPreferences.getInstance();
    FlutterSecureStorage.setMockInitialValues({
      'hashedPin': 'hash',
      'pinSalt': 'salt',
    });
    usePhoneSize(tester);
    final router = GoRouter(
      initialLocation: '/before',
      routes: [
        GoRoute(path: '/before', builder: (_, _) => const Scaffold()),
        _route('/setup/pin/verify'),
      ],
    );
    await tester.pumpWidget(
      setupTestApp(
        router: router,
        overrides: [
          biometricServiceProvider.overrideWithValue(biometrics),
          sharedPreferencesProvider.overrideWithValue(prefs),
        ],
      ),
    );
    router.push(
      '/setup/pin/verify',
      extra: VerifyPinArgs(
        onPinConfirmed: () => confirmed = true,
        forceAuth: forceAuth,
      ),
    );
    await settle(tester);
  }

  Finder fallbackButton() =>
      find.textContaining('Use a senha do dispositivo', findRichText: true);

  VerifyPinScreenState screen(WidgetTester tester) =>
      tester.state<VerifyPinScreenState>(find.byType(VerifyPinScreen));

  group('a forced PIN check (seed, deletion, PIN change)', () {
    testWidgets('offers no device passcode, even with the setting on', (
      tester,
    ) async {
      await open(tester, forceAuth: true, devicePasscodeAllowed: true);
      expect(find.byType(VerifyPinScreen), findsOneWidget);
      expect(fallbackButton(), findsNothing);
    });

    testWidgets('never takes the device passcode for the PIN', (tester) async {
      await open(tester, forceAuth: true, devicePasscodeAllowed: true);

      await screen(tester).debugAuthWithDeviceCredential();
      await settle(tester);

      expect(biometrics.deviceCredentialCalls, 0);
      expect(confirmed, isFalse);
    });
  });

  group('unlocking the app', () {
    testWidgets('offers no device passcode while the setting is off', (
      tester,
    ) async {
      await open(tester, forceAuth: false, devicePasscodeAllowed: false);
      expect(fallbackButton(), findsNothing);

      await screen(tester).debugAuthWithDeviceCredential();
      await settle(tester);
      expect(biometrics.deviceCredentialCalls, 0);
      expect(confirmed, isFalse);
    });

    testWidgets('offers the device passcode once the user turned it on', (
      tester,
    ) async {
      await open(tester, forceAuth: false, devicePasscodeAllowed: true);
      expect(fallbackButton(), findsOneWidget);

      await tester.tap(fallbackButton());
      await settle(tester);
      expect(biometrics.deviceCredentialCalls, 1);
    });
  });
}
