import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart'
    show appLifecycleControllerProvider;
import 'package:mooze_mobile/app/lifecycle/app_lifecycle_controller.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/merchant/presentation/screens/merchant_mode_exit_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/delete_wallet_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/security_settings_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/settings_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/label_settings.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_switch_row.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/pin_check_purpose.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/delete_wallet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/widgets/buttons/slide_to_confirm_button.dart';

import '../../../shared/authentication/fake_biometrics.dart';
import '../../../support/fake_pin_kdf.dart';
import '../../../support/memory_key_store.dart';
import '../../../support/pump_app.dart';

class _MockLifecycle extends Mock implements AppLifecycleController {}

final _verifyRoute = setupRoutes.whereType<GoRoute>().singleWhere(
  (route) => route.path == '/setup/pin/verify',
);

/// Biometrics whose device passcode prompt the user confirms at once.
class _ConfirmedPasscode extends FakeBiometrics {
  _ConfirmedPasscode() : super(fingerprintDevice);

  int passcodePrompts = 0;

  @override
  TaskEither<AuthError, bool> unlockWithDeviceCredential({
    required String reason,
    String? title,
    String? subtitle,
  }) {
    passcodePrompts++;
    return TaskEither.right(true);
  }
}

/// The PIN checks of the sensitive actions, each opened by its own screen
/// through the app's own route: they offer the device passcode while the
/// setting allows it, at its default, and take the app PIN alone once the
/// owner turns it off.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late MemoryKeyStore storage;
  late FakePinKdf kdf;
  late VerifyPinArgs? lastCheck;

  setUp(() {
    storage = MemoryKeyStore();
    kdf = FakePinKdf();
    lastCheck = null;
  });

  /// [home] at `/`, after an unlock, with a PIN and [biometrics] (by
  /// default, biometrics that could be turned on). [passcodeAllowed] null
  /// leaves the setting of the device passcode unchosen.
  Future<TestApp> open(
    WidgetTester tester,
    Widget home, {
    required bool? passcodeAllowed,
    BiometricService? biometrics,
    List<Override> overrides = const [],
    List<String> stubs = const [],
  }) async {
    final setup = ProviderContainer(
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
      ],
    );
    addTearDown(setup.dispose);
    final created = await setup
        .read(pinSetupRepositoryProvider)
        .createPin('111111', authorization: const InitialPinSetup())
        .run();
    expect(created.isRight(), isTrue);
    final app = await pumpApp(
      tester,
      home: home,
      // Wide, so the test font fits the rows of the settings.
      size: const Size(900, 1400),
      stubs: stubs,
      preferences: {
        if (passcodeAllowed != null)
          DevicePasscodeUnlockNotifier.prefsKey: passcodeAllowed,
      },
      routes: [
        GoRoute(
          path: '/setup/pin/verify',
          pageBuilder: (context, state) {
            lastCheck = state.extra! as VerifyPinArgs;
            return _verifyRoute.pageBuilder!(context, state);
          },
        ),
      ],
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
        biometricServiceProvider.overrideWithValue(
          biometrics ?? FakeBiometrics(fingerprintDevice),
        ),
        appAuthStateProvider.overrideWithValue(AppAuthState()..authenticate()),
        ...overrides,
      ],
    );
    await app.settle(tester);
    return app;
  }

  Finder devicePasscode() =>
      find.textContaining(t.pin_use_device_password, findRichText: true);

  /// The PIN check of a sensitive action is up, on its keypad, and offers
  /// the device passcode exactly when [offered].
  Future<void> expectCheck(
    WidgetTester tester,
    TestApp app, {
    required bool offered,
  }) async {
    await app.settle(tester);
    expect(find.byType(VerifyPinScreen), findsOneWidget);
    expect(lastCheck!.forceAuth, isTrue);
    expect(lastCheck!.purpose, PinCheckPurpose.sensitiveAction);
    expect(find.text(t.pin_validate_body), findsOneWidget);
    expect(devicePasscode(), offered ? findsOneWidget : findsNothing);
    await app.close(tester);
  }

  Future<void> tapRow(WidgetTester tester, String title) async {
    final row = find.text(title);
    await tester.ensureVisible(row);
    await tester.tap(row);
  }

  for (final allowed in [null, false]) {
    final offered = allowed ?? true;
    group(
      allowed == null
          ? 'with the device passcode at its default, on'
          : 'with the device passcode turned off',
      () {
        testWidgets('the recovery phrase', (tester) async {
          final app = await open(
            tester,
            const SettingsScreen(),
            passcodeAllowed: allowed,
          );
          await tapRow(tester, t.settings_view_recovery_phrase);
          await expectCheck(tester, app, offered: offered);
        });

        testWidgets('a PIN change', (tester) async {
          final app = await open(
            tester,
            const SettingsScreen(),
            passcodeAllowed: allowed,
          );
          await tapRow(tester, t.settings_change_pin);
          await expectCheck(tester, app, offered: offered);
        });

        testWidgets('turning biometric unlock on', (tester) async {
          final app = await open(
            tester,
            const SettingsScreen(),
            passcodeAllowed: allowed,
          );
          final toggle = find.descendant(
            of: find.ancestor(
              of: find.text(t.settings_biometric_auth),
              matching: find.byType(LabelSettings),
            ),
            matching: find.byType(Switch),
          );
          await tester.ensureVisible(toggle);
          await tester.tap(toggle);
          await expectCheck(tester, app, offered: offered);
        });

        testWidgets('a weaker security setting', (tester) async {
          final app = await open(
            tester,
            const SecuritySettingsScreen(),
            passcodeAllowed: allowed,
          );
          await tester.tap(
            find.descendant(
              of: find.widgetWithText(
                SettingsSwitchRow,
                t.security_session_lock_title,
              ),
              matching: find.byType(SwitchListTile),
            ),
          );
          await expectCheck(tester, app, offered: offered);
        });

        testWidgets('the deletion of the wallet', (tester) async {
          final lifecycle = _MockLifecycle();
          when(
            () => lifecycle.deleteWalletAndReimport(),
          ).thenAnswer((_) async => const Right(DeleteWalletResult.complete()));
          final app = await open(
            tester,
            const DeleteWalletScreen(),
            passcodeAllowed: allowed,
            overrides: [
              appLifecycleControllerProvider.overrideWith(
                (_) async => lifecycle,
              ),
            ],
          );
          await tester.tap(find.text(t.delete_wallet_pix_limits_title));
          await tester.tap(find.text(t.delete_wallet_funds_loss_title));
          await tester.pump();
          await tester.drag(
            find.descendant(
              of: find.byType(SlideToConfirmButton),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is GestureDetector &&
                    widget.onHorizontalDragEnd != null,
              ),
            ),
            const Offset(1600, 0),
          );
          await expectCheck(tester, app, offered: offered);
        });

        testWidgets('the exit of merchant mode', (tester) async {
          final app = await open(
            tester,
            const MerchantModeExitScreen(),
            passcodeAllowed: allowed,
          );
          await tester.tap(find.text(t.merchant_exit_back_to_wallet));
          await expectCheck(tester, app, offered: offered);
        });
      },
    );
  }

  testWidgets('a PIN change through the device passcode takes its change '
      'token to the new PIN', (tester) async {
    final biometrics = _ConfirmedPasscode();
    final app = await open(
      tester,
      const SettingsScreen(),
      passcodeAllowed: null,
      stubs: const ['/setup/pin/new'],
      biometrics: biometrics,
    );
    await tapRow(tester, t.settings_change_pin);
    await app.settle(tester);

    await tester.tap(devicePasscode());
    await app.settle(tester);

    expect(biometrics.passcodePrompts, 1);
    expect(app.stubs.last, '/setup/pin/new');
    expect(app.stubs.extras.last, isA<PinChangeAuthorization>());
    await app.close(tester);
  });
}
