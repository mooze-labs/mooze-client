import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/settings/domain/entities/session_lock_timeout.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_authorization_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/security_settings_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_switch_row.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/pin_check_purpose.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../setup/presentation/setup_test_app.dart';

/// Each change that lowers the protection of the app goes through a forced
/// PIN check and applies only after it; each change that raises it applies
/// at once.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late List<VerifyPinArgs> pinChecks;
  late ProviderContainer container;
  late GoRouter router;

  Future<void> open(WidgetTester tester, Map<String, Object> stored) async {
    SharedPreferences.setMockInitialValues(stored);
    final prefs = await SharedPreferences.getInstance();
    pinChecks = [];
    usePhoneSize(tester);
    router = GoRouter(
      initialLocation: '/settings/security',
      routes: [
        GoRoute(
          path: '/settings/security',
          builder: (_, _) => const SecuritySettingsScreen(),
        ),
        GoRoute(
          path: '/setup/pin/verify',
          builder: (_, state) {
            pinChecks.add(state.extra! as VerifyPinArgs);
            return const Scaffold(body: Text('pin check'));
          },
        ),
      ],
    );
    await tester.pumpWidget(
      setupTestApp(
        router: router,
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      ),
    );
    await settle(tester);
    container = ProviderScope.containerOf(
      tester.element(find.byType(SecuritySettingsScreen)),
    );
  }

  Finder switchOf(String title) => find.descendant(
    of: find.widgetWithText(SettingsSwitchRow, title),
    matching: find.byType(SwitchListTile),
  );

  /// Taps [control], checks a forced PIN check opened and [applied] does
  /// not hold yet, passes the check, and checks [applied] holds and the
  /// check closed.
  Future<void> expectPinFirst(
    WidgetTester tester,
    Finder control,
    bool Function() applied,
  ) async {
    await tester.tap(control);
    await settle(tester);

    expect(pinChecks, hasLength(1));
    expect(pinChecks.single.forceAuth, isTrue);
    // A sensitive action: the device passcode only while the user allows
    // it, so turning it on takes the app PIN or the biometric.
    expect(pinChecks.single.purpose, PinCheckPurpose.sensitiveAction);
    expect(find.text('pin check'), findsOneWidget);
    expect(applied(), isFalse);

    await pinChecks.single.onPinConfirmed!();
    await settle(tester);

    expect(applied(), isTrue);
    expect(find.text('pin check'), findsNothing);
    expect(find.byType(SecuritySettingsScreen), findsOneWidget);
  }

  group('a change that lowers the protection asks for the PIN first', () {
    testWidgets('turning the lock off', (tester) async {
      await open(tester, {});

      await expectPinFirst(
        tester,
        switchOf(t.security_session_lock_title),
        () => !container.read(sessionLockEnabledProvider),
      );
    });

    testWidgets('turning the app switcher shield off', (tester) async {
      // The shield has its own switch only while the lock is off.
      await open(tester, {'sessionLockEnabled': false});

      await expectPinFirst(
        tester,
        switchOf(t.security_privacy_shield_title),
        () => !container.read(privacyShieldEnabledProvider),
      );
    });

    testWidgets('a longer time before the lock', (tester) async {
      await open(tester, {
        SessionLockTimeout.prefsKey: SessionLockTimeout.seconds15.storageValue,
      });

      await expectPinFirst(
        tester,
        find.text(t.security_timeout_5m),
        () =>
            container.read(sessionLockTimeoutProvider) ==
            SessionLockTimeout.minutes5,
      );
    });

    testWidgets('letting the device passcode open the app again', (
      tester,
    ) async {
      await open(tester, {DevicePasscodeUnlockNotifier.prefsKey: false});

      await expectPinFirst(
        tester,
        switchOf(t.security_device_passcode_title),
        () => container.read(devicePasscodeUnlockProvider),
      );
    });

    testWidgets('leaving the PIN check changes nothing', (tester) async {
      await open(tester, {});

      await tester.tap(switchOf(t.security_session_lock_title));
      await settle(tester);
      expect(pinChecks, hasLength(1));

      router.pop();
      await settle(tester);

      expect(container.read(sessionLockEnabledProvider), isTrue);
      expect(container.read(securitySettingsAuthorizationProvider), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('sessionLockEnabled'), isNull);
    });
  });

  group('a change that raises the protection asks nothing', () {
    testWidgets('the shield and the lock on, the device passcode off', (
      tester,
    ) async {
      await open(tester, {
        'sessionLockEnabled': false,
        'privacyShieldEnabled': false,
        DevicePasscodeUnlockNotifier.prefsKey: true,
      });

      await tester.tap(switchOf(t.security_privacy_shield_title));
      await settle(tester);
      await tester.tap(switchOf(t.security_device_passcode_title));
      await settle(tester);
      await tester.tap(switchOf(t.security_session_lock_title));
      await settle(tester);

      expect(pinChecks, isEmpty);
      expect(container.read(privacyShieldEnabledProvider), isTrue);
      expect(container.read(devicePasscodeUnlockProvider), isFalse);
      expect(container.read(sessionLockEnabledProvider), isTrue);
    });

    testWidgets('the device passcode off, from the default on', (tester) async {
      await open(tester, {});
      final row = switchOf(t.security_device_passcode_title);
      expect(tester.widget<SwitchListTile>(row).value, isTrue);

      await tester.tap(row);
      await settle(tester);

      expect(pinChecks, isEmpty);
      expect(container.read(devicePasscodeUnlockProvider), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(DevicePasscodeUnlockNotifier.prefsKey), isFalse);
    });

    testWidgets('a shorter time before the lock', (tester) async {
      await open(tester, {
        SessionLockTimeout.prefsKey: SessionLockTimeout.minutes5.storageValue,
      });

      await tester.tap(find.text(t.security_timeout_15s));
      await settle(tester);

      expect(pinChecks, isEmpty);
      expect(
        container.read(sessionLockTimeoutProvider),
        SessionLockTimeout.seconds15,
      );
    });
  });

  testWidgets('the screen says that lowering the protection asks for the '
      'PIN', (tester) async {
    await open(tester, {});

    expect(find.text(t.security_weaken_needs_pin), findsOneWidget);
  });
}
