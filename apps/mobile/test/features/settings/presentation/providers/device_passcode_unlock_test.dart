import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_authorization_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<ProviderContainer> container(Map<String, Object> stored) async {
    SharedPreferences.setMockInitialValues(stored);
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('with no stored choice, the device passcode opens Mooze', () async {
    final c = await container({});
    expect(c.read(devicePasscodeUnlockProvider), isTrue);
  });

  test('an update from a version without the setting turns it on', () async {
    // What an older version left: other settings, none for the passcode.
    final c = await container({
      'sessionLockEnabled': true,
      'privacyShieldEnabled': true,
    });
    expect(c.read(devicePasscodeUnlockProvider), isTrue);
  });

  test('a user who turns it off keeps it off, at once and after a '
      'restart', () async {
    final c = await container({});
    final passcode = c.read(devicePasscodeUnlockProvider.notifier);

    expect(await passcode.setAllowed(false), isTrue);
    expect(c.read(devicePasscodeUnlockProvider), isFalse);

    final prefs = c.read(sharedPreferencesProvider);
    expect(prefs.getBool(DevicePasscodeUnlockNotifier.prefsKey), isFalse);
    final next = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(next.dispose);
    expect(next.read(devicePasscodeUnlockProvider), isFalse);
  });

  test('turning it on again takes the PIN', () async {
    final c = await container({DevicePasscodeUnlockNotifier.prefsKey: false});
    final passcode = c.read(devicePasscodeUnlockProvider.notifier);

    expect(await passcode.setAllowed(true), isFalse);
    expect(c.read(devicePasscodeUnlockProvider), isFalse);
  });

  test('the choice is kept', () async {
    final c = await container({});
    final authorization = c
        .read(securitySettingsAuthorizationProvider.notifier)
        .issue();
    await c
        .read(devicePasscodeUnlockProvider.notifier)
        .setAllowed(true, authorization: authorization);
    final again = await container({
      DevicePasscodeUnlockNotifier.prefsKey: true,
    });
    expect(c.read(devicePasscodeUnlockProvider), isTrue);
    expect(again.read(devicePasscodeUnlockProvider), isTrue);
  });
}
