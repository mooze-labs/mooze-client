import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/features/settings/domain/entities/security_settings_authorization.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_authorization_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';

import '../../../../shared/authentication/fake_biometrics.dart';
import '../../../../support/fake_clock.dart';

/// Turning biometric unlock on lets every face or finger enrolled on the
/// device open the app, so the setting itself refuses it without a fresh
/// authorization from the app PIN, whatever screen asks.
void main() {
  late FakeBiometrics biometrics;
  late FakeClock clock;
  late ProviderContainer container;

  setUp(() {
    biometrics = FakeBiometrics(faceIdDevice);
    clock = FakeClock();
    container = ProviderContainer(
      overrides: [
        biometricServiceProvider.overrideWithValue(biometrics),
        clockProvider.overrideWithValue(clock),
      ],
    );
    addTearDown(container.dispose);
  });

  BiometricUnlockSetting setting() =>
      container.read(biometricUnlockSettingProvider);

  /// A fresh token, as the settings screen issues after the PIN.
  SecuritySettingsAuthorization authorize() =>
      container.read(securitySettingsAuthorizationProvider.notifier).issue();

  test('turning it on without a token is refused, and nothing is '
      'written', () async {
    expect(await setting().setEnabled(true), const Right<String, bool>(false));
    expect(biometrics.saved, isEmpty);
    expect(await container.read(isBiometricEnabledProvider.future), isFalse);
  });

  test('turning it on with a fresh token writes, and spends the '
      'token', () async {
    // Read once, so a stale value would show.
    expect(await container.read(isBiometricEnabledProvider.future), isFalse);
    final token = authorize();

    expect(
      await setting().setEnabled(true, authorization: token),
      const Right<String, bool>(true),
    );
    expect(biometrics.saved, [true]);
    expect(await container.read(isBiometricEnabledProvider.future), isTrue);

    // Off, then on again with the same token: refused.
    expect(await setting().setEnabled(false), const Right<String, bool>(true));
    expect(
      await setting().setEnabled(true, authorization: token),
      const Right<String, bool>(false),
    );
    expect(biometrics.saved, [true, false]);
  });

  test('an expired token is refused', () async {
    final token = authorize();
    clock.advance(const Duration(seconds: 61));

    expect(
      await setting().setEnabled(true, authorization: token),
      const Right<String, bool>(false),
    );
    expect(biometrics.saved, isEmpty);
  });

  test('a token that is not the outstanding one is refused', () async {
    authorize();
    final forged = SecuritySettingsAuthorization(
      nonce: '00' * 16,
      issuedAt: clock.now(),
    );

    expect(
      await setting().setEnabled(true, authorization: forged),
      const Right<String, bool>(false),
    );
    expect(biometrics.saved, isEmpty);
  });

  test('turning it off needs nothing, and leaves an outstanding token '
      'unspent', () async {
    biometrics.enabled = true;
    final token = authorize();

    expect(await setting().setEnabled(false), const Right<String, bool>(true));
    expect(biometrics.saved, [false]);
    expect(await container.read(isBiometricEnabledProvider.future), isFalse);
    expect(
      container
          .read(securitySettingsAuthorizationProvider.notifier)
          .accepts(token),
      isTrue,
    );
  });

  test('a storage failure is an error, not a refusal', () async {
    biometrics.saveFails = true;

    expect(
      await setting().setEnabled(true, authorization: authorize()),
      isA<Left<String, bool>>(),
    );
    expect(await setting().setEnabled(false), isA<Left<String, bool>>());
  });
}
