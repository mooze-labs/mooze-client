import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import '../../../support/fake_clock.dart';
import 'setup_test_app.dart';

/// Brute force of the PIN screen. Only APIs older than the lockout, so the
/// same test runs on the code before it.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  Future<void> type(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.text(digit).last);
      await tester.pump();
    }
  }

  testWidgets('eleven wrong PINs, each after any wait, lock the PIN: the '
      'right one no longer opens', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const salt = 'c2FsdHNhbHRzYWx0c2FsdA==';
    FlutterSecureStorage.setMockInitialValues({
      'pinSalt': salt,
      'hashedPin': sha256.convert(utf8.encode('111111$salt')).toString(),
    });
    final clock = FakeClock();
    var confirmed = false;

    await tester.pumpWidget(
      setupTestApp(
        router: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => VerifyPinScreen(
                onPinConfirmed: () => confirmed = true,
                forceAuth: true,
              ),
            ),
          ],
        ),
        overrides: [
          biometricServiceProvider.overrideWithValue(
            FakeBiometrics(passcodeDevice),
          ),
          clockProvider.overrideWithValue(clock),
          sharedPreferencesProvider.overrideWithValue(prefs),
        ],
      ),
    );
    await tester.pump(const Duration(seconds: 1));

    for (var i = 0; i < 11; i++) {
      await type(tester, '222222');
      await tester.tap(find.text(t.common_continue));
      await tester.pump(const Duration(seconds: 1));
      // Whatever wait the screen imposes, it is over before the next try.
      clock.advance(const Duration(hours: 1, seconds: 1));
      await tester.pump(const Duration(hours: 1, seconds: 1));
    }

    await type(tester, '111111');
    await tester.tap(find.text(t.common_continue));
    await tester.pump(const Duration(seconds: 2));

    expect(confirmed, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
