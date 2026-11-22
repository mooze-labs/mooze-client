import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/security_settings_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_switch_row.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../setup/presentation/setup_test_app.dart';

void main() {
  late List<Object?> pinChecks;
  late ProviderContainer container;

  Future<void> open(WidgetTester tester, {required bool allowed}) async {
    SharedPreferences.setMockInitialValues({
      DevicePasscodeUnlockNotifier.prefsKey: allowed,
    });
    final prefs = await SharedPreferences.getInstance();
    pinChecks = [];
    usePhoneSize(tester);
    final router = GoRouter(
      initialLocation: '/settings/security',
      routes: [
        GoRoute(
          path: '/settings/security',
          builder: (_, _) => const SecuritySettingsScreen(),
        ),
        GoRoute(
          path: '/setup/pin/verify',
          builder: (_, state) {
            pinChecks.add(state.extra);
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

  Finder toggle() => find.descendant(
    of: find.widgetWithText(SettingsSwitchRow, 'Abrir com a senha do aparelho'),
    matching: find.byType(SwitchListTile),
  );

  testWidgets('turning it on takes the app PIN first', (tester) async {
    await open(tester, allowed: false);

    await tester.tap(toggle());
    await settle(tester);

    expect(container.read(devicePasscodeUnlockProvider), isFalse);
    final args = pinChecks.single! as VerifyPinArgs;
    expect(args.forceAuth, isTrue);

    await args.onPinConfirmed!();
    await settle(tester);
    expect(container.read(devicePasscodeUnlockProvider), isTrue);
  });

  testWidgets('turning it off needs nothing', (tester) async {
    await open(tester, allowed: true);

    await tester.tap(toggle());
    await settle(tester);

    expect(pinChecks, isEmpty);
    expect(container.read(devicePasscodeUnlockProvider), isFalse);
  });
}
