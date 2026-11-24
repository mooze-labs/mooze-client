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

  test('the device passcode does not unlock Mooze unless turned on', () async {
    final c = await container({});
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
