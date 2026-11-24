import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/features/settings/domain/entities/security_settings_authorization.dart';
import 'package:mooze_mobile/features/settings/domain/entities/session_lock_timeout.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_authorization_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

import '../../../../support/fake_clock.dart';

late FakeClock _clock;

Future<ProviderContainer> _container(Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  _clock = FakeClock();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(sp),
      clockProvider.overrideWithValue(_clock),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// A fresh token, as the security screen issues after the PIN.
SecuritySettingsAuthorization _authorize(ProviderContainer container) =>
    container.read(securitySettingsAuthorizationProvider.notifier).issue();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('security settings providers', () {
    test('default: lock and shield enabled, immediate timeout', () async {
      final container = await _container({});
      expect(container.read(sessionLockEnabledProvider), isTrue);
      expect(container.read(privacyShieldEnabledProvider), isTrue);
      expect(
        container.read(sessionLockTimeoutProvider),
        SessionLockTimeout.immediate,
      );
    });

    test('reads persisted values', () async {
      final container = await _container({
        'sessionLockEnabled': false,
        'privacyShieldEnabled': false,
        SessionLockTimeout.prefsKey: SessionLockTimeout.minutes5.storageValue,
      });
      expect(container.read(sessionLockEnabledProvider), isFalse);
      expect(container.read(privacyShieldEnabledProvider), isFalse);
      expect(
        container.read(sessionLockTimeoutProvider),
        SessionLockTimeout.minutes5,
      );
    });

    test('setTimeout persists and updates state', () async {
      final container = await _container({});
      await container
          .read(sessionLockTimeoutProvider.notifier)
          .setTimeout(
            SessionLockTimeout.seconds30,
            authorization: _authorize(container),
          );

      expect(
        container.read(sessionLockTimeoutProvider),
        SessionLockTimeout.seconds30,
      );
      final sp = await SharedPreferences.getInstance();
      expect(
        sp.getString(SessionLockTimeout.prefsKey),
        SessionLockTimeout.seconds30.storageValue,
      );
    });

    test('toggles persist and update state', () async {
      final container = await _container({});
      await container
          .read(sessionLockEnabledProvider.notifier)
          .setEnabled(false, authorization: _authorize(container));
      await container
          .read(privacyShieldEnabledProvider.notifier)
          .setEnabled(false, authorization: _authorize(container));

      expect(container.read(sessionLockEnabledProvider), isFalse);
      expect(container.read(privacyShieldEnabledProvider), isFalse);
    });

    test('unknown stored timeout falls back to default', () async {
      final container = await _container({
        SessionLockTimeout.prefsKey: 'bogus-value',
      });
      expect(
        container.read(sessionLockTimeoutProvider),
        SessionLockTimeout.defaultValue,
      );
    });
  });

  group('a change that lowers the protection', () {
    test('turning the lock off without a token is refused, and nothing '
        'is written', () async {
      final container = await _container({});

      final wrote = await container
          .read(sessionLockEnabledProvider.notifier)
          .setEnabled(false);

      expect(wrote, isFalse);
      expect(container.read(sessionLockEnabledProvider), isTrue);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getBool('sessionLockEnabled'), isNull);
    });

    test('turning the lock off with a fresh token writes, and spends '
        'the token', () async {
      final container = await _container({});
      final lock = container.read(sessionLockEnabledProvider.notifier);
      final token = _authorize(container);

      expect(await lock.setEnabled(false, authorization: token), isTrue);
      expect(container.read(sessionLockEnabledProvider), isFalse);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getBool('sessionLockEnabled'), isFalse);

      // Back on, then off again with the same token: refused.
      expect(await lock.setEnabled(true), isTrue);
      expect(await lock.setEnabled(false, authorization: token), isFalse);
      expect(container.read(sessionLockEnabledProvider), isTrue);
    });

    test('an expired token is refused', () async {
      final container = await _container({});
      final token = _authorize(container);
      _clock.advance(const Duration(seconds: 61));

      final wrote = await container
          .read(sessionLockEnabledProvider.notifier)
          .setEnabled(false, authorization: token);

      expect(wrote, isFalse);
      expect(container.read(sessionLockEnabledProvider), isTrue);
    });

    test('a token that is not the outstanding one is refused', () async {
      final container = await _container({});
      _authorize(container);
      final forged = SecuritySettingsAuthorization(
        nonce: '00' * 16,
        issuedAt: _clock.now(),
      );

      final wrote = await container
          .read(sessionLockEnabledProvider.notifier)
          .setEnabled(false, authorization: forged);

      expect(wrote, isFalse);
      expect(container.read(sessionLockEnabledProvider), isTrue);
    });

    test('turning the shield off needs a token', () async {
      final container = await _container({});
      final shield = container.read(privacyShieldEnabledProvider.notifier);

      expect(await shield.setEnabled(false), isFalse);
      expect(container.read(privacyShieldEnabledProvider), isTrue);

      expect(
        await shield.setEnabled(false, authorization: _authorize(container)),
        isTrue,
      );
      expect(container.read(privacyShieldEnabledProvider), isFalse);
    });

    test('a longer timeout needs a token', () async {
      final container = await _container({
        SessionLockTimeout.prefsKey: SessionLockTimeout.seconds15.storageValue,
      });
      final timeout = container.read(sessionLockTimeoutProvider.notifier);

      expect(await timeout.setTimeout(SessionLockTimeout.seconds30), isFalse);
      expect(
        container.read(sessionLockTimeoutProvider),
        SessionLockTimeout.seconds15,
      );
      final sp = await SharedPreferences.getInstance();
      expect(
        sp.getString(SessionLockTimeout.prefsKey),
        SessionLockTimeout.seconds15.storageValue,
      );

      expect(
        await timeout.setTimeout(
          SessionLockTimeout.minutes5,
          authorization: _authorize(container),
        ),
        isTrue,
      );
      expect(
        container.read(sessionLockTimeoutProvider),
        SessionLockTimeout.minutes5,
      );
    });

    test('allowing the device passcode needs a token', () async {
      final container = await _container({
        DevicePasscodeUnlockNotifier.prefsKey: false,
      });
      final passcode = container.read(devicePasscodeUnlockProvider.notifier);

      expect(await passcode.setAllowed(true), isFalse);
      expect(container.read(devicePasscodeUnlockProvider), isFalse);

      expect(
        await passcode.setAllowed(true, authorization: _authorize(container)),
        isTrue,
      );
      expect(container.read(devicePasscodeUnlockProvider), isTrue);
    });
  });

  group('a change that raises the protection needs nothing', () {
    test('lock and shield on, a shorter timeout, the device passcode '
        'off', () async {
      final container = await _container({
        'sessionLockEnabled': false,
        'privacyShieldEnabled': false,
        SessionLockTimeout.prefsKey: SessionLockTimeout.minutes5.storageValue,
        DevicePasscodeUnlockNotifier.prefsKey: true,
      });

      expect(
        await container
            .read(sessionLockEnabledProvider.notifier)
            .setEnabled(true),
        isTrue,
      );
      expect(
        await container
            .read(privacyShieldEnabledProvider.notifier)
            .setEnabled(true),
        isTrue,
      );
      expect(
        await container
            .read(sessionLockTimeoutProvider.notifier)
            .setTimeout(SessionLockTimeout.seconds15),
        isTrue,
      );
      expect(
        await container
            .read(devicePasscodeUnlockProvider.notifier)
            .setAllowed(false),
        isTrue,
      );

      expect(container.read(sessionLockEnabledProvider), isTrue);
      expect(container.read(privacyShieldEnabledProvider), isTrue);
      expect(
        container.read(sessionLockTimeoutProvider),
        SessionLockTimeout.seconds15,
      );
      expect(container.read(devicePasscodeUnlockProvider), isFalse);
    });

    test('the same timeout again needs nothing', () async {
      final container = await _container({
        SessionLockTimeout.prefsKey: SessionLockTimeout.minute1.storageValue,
      });

      expect(
        await container
            .read(sessionLockTimeoutProvider.notifier)
            .setTimeout(SessionLockTimeout.minute1),
        isTrue,
      );
    });

    test('it leaves an outstanding token unspent', () async {
      final container = await _container({'sessionLockEnabled': false});
      final token = _authorize(container);

      await container
          .read(sessionLockEnabledProvider.notifier)
          .setEnabled(true, authorization: token);

      expect(
        container
            .read(securitySettingsAuthorizationProvider.notifier)
            .accepts(token),
        isTrue,
      );
    });
  });
}
