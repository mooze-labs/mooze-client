import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/app/session/auth_prompt_controller.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_authorization_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/settings_screen.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/label_settings.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../shared/authentication/fake_biometrics.dart';
import '../../../../support/fake_clock.dart';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late FakeBiometrics biometrics;
  late FakeClock clock;
  late ProviderContainer providers;
  late GoRouter router;
  late List<VerifyPinArgs> pinChecks;

  setUp(() {
    biometrics = FakeBiometrics(fingerprintDevice);
    clock = FakeClock();
    pinChecks = [];
  });

  Future<void> open(WidgetTester tester) async {
    // Wide, so the test font fits the rows.
    tester.view.physicalSize = const Size(900, 1400) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    providers = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        biometricServiceProvider.overrideWithValue(biometrics),
        clockProvider.overrideWithValue(clock),
      ],
    );
    addTearDown(providers.dispose);
    router = GoRouter(
      initialLocation: '/settings',
      routes: [
        GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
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
      UncontrolledProviderScope(
        container: providers,
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('pt'),
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// Pumps frames for the route changes.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Passes the PIN check that the switch opened, as the PIN screen does,
  /// and comes back to the settings.
  Future<void> passPin(WidgetTester tester) async {
    await pinChecks.last.onPinConfirmed!();
    await settle(tester);
  }

  /// The switch of the biometric row. With [offstage], also under the PIN
  /// check.
  Finder biometricSwitch({bool offstage = false}) => find.descendant(
    of: find.ancestor(
      of: find.text(t.settings_biometric_auth, skipOffstage: !offstage),
      matching: find.byType(LabelSettings, skipOffstage: !offstage),
    ),
    matching: find.byType(Switch, skipOffstage: !offstage),
    skipOffstage: !offstage,
  );

  /// Turns the switch on and passes the PIN check: the prompt opens.
  Future<void> turnOnPastPin(WidgetTester tester) async {
    await tester.tap(biometricSwitch());
    await settle(tester);
    await passPin(tester);
  }

  group('turning biometrics on asks for the app PIN first', () {
    testWidgets('a forced check, with no prompt and nothing saved before '
        'it', (tester) async {
      await open(tester);

      await tester.tap(biometricSwitch());
      await settle(tester);

      expect(pinChecks, hasLength(1));
      expect(pinChecks.single.forceAuth, isTrue);
      expect(find.text('pin check'), findsOneWidget);
      expect(biometrics.prompts, isEmpty);
      expect(biometrics.saved, isEmpty);

      await passPin(tester);
      expect(find.text('pin check'), findsNothing);
      expect(biometrics.prompts, hasLength(1));
      expect(biometrics.saved, isEmpty, reason: 'the prompt is still open');

      biometrics.prompts.single.complete(const Right(true));
      await settle(tester);

      expect(biometrics.saved, [true]);
      expect(await providers.read(isBiometricEnabledProvider.future), isTrue);
      expect(
        providers.read(securitySettingsAuthorizationProvider),
        isNull,
        reason: 'the authorization was spent',
      );
      expect(find.text(t.biometric_enabled_success), findsOneWidget);
    });

    testWidgets('leaving the PIN check changes nothing', (tester) async {
      await open(tester);

      await tester.tap(biometricSwitch());
      await settle(tester);
      expect(pinChecks, hasLength(1));

      router.pop();
      await settle(tester);

      expect(biometrics.prompts, isEmpty);
      expect(biometrics.saved, isEmpty);
      expect(providers.read(securitySettingsAuthorizationProvider), isNull);
      // The switch takes taps again, and asks for the PIN again.
      await tester.tap(biometricSwitch());
      await settle(tester);
      expect(pinChecks, hasLength(2));
    });

    testWidgets('a prompt that outlives the authorization saves nothing', (
      tester,
    ) async {
      await open(tester);
      await turnOnPastPin(tester);

      clock.advance(const Duration(seconds: 61));
      biometrics.prompts.single.complete(const Right(true));
      await settle(tester);

      expect(biometrics.saved, isEmpty);
      expect(find.text(t.biometric_setup_failed), findsOneWidget);
    });

    testWidgets('a dismissed prompt saves nothing', (tester) async {
      await open(tester);
      await turnOnPastPin(tester);

      biometrics.prompts.single.complete(const Right(false));
      await settle(tester);

      expect(biometrics.saved, isEmpty);
    });
  });

  testWidgets('turning biometrics off asks nothing', (tester) async {
    biometrics.enabled = true;
    await open(tester);

    await tester.tap(biometricSwitch());
    await settle(tester);

    expect(pinChecks, isEmpty);
    expect(biometrics.prompts, isEmpty);
    expect(biometrics.saved, [false]);
    expect(await providers.read(isBiometricEnabledProvider.future), isFalse);
  });

  testWidgets('quick taps on the switch open one PIN check and one prompt', (
    tester,
  ) async {
    await open(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(biometricSwitch(), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await settle(tester);
    expect(pinChecks, hasLength(1));

    await passPin(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(biometricSwitch());
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(biometrics.prompts, hasLength(1));
    expect(pinChecks, hasLength(1));
  });

  testWidgets('the auth prompt flag stays up while the prompt is open, '
      'whatever the taps', (tester) async {
    await open(tester);
    await turnOnPastPin(tester);
    expect(providers.read(authPromptActiveProvider), isTrue);

    // A tap while the prompt is open starts nothing.
    await tester.tap(biometricSwitch());
    await tester.pump(const Duration(milliseconds: 50));
    expect(biometrics.prompts, hasLength(1));
    expect(providers.read(authPromptActiveProvider), isTrue);

    biometrics.prompts.first.complete(const Right(true));
    await tester.pump();
    await tester.pump();
    expect(providers.read(authPromptActiveProvider), isFalse);
    expect(biometrics.saved, [true]);
  });

  testWidgets('two taps in one frame, before the switch turns off, open one '
      'PIN check', (tester) async {
    await open(tester);
    await tester.tap(biometricSwitch());
    await tester.tap(biometricSwitch());
    await settle(tester);
    expect(pinChecks, hasLength(1));
  });

  testWidgets('the switch takes no tap while the PIN check or the prompt is '
      'open, and takes taps again once they close, even dismissed or '
      'failed', (tester) async {
    bool enabled() =>
        tester.widget<Switch>(biometricSwitch(offstage: true)).onChanged !=
        null;
    await open(tester);
    expect(enabled(), isTrue);

    for (final answer in [
      const Right<AuthError, bool>(false),
      const Left<AuthError, bool>(AuthError(code: 'Failed', message: 'no')),
    ]) {
      await tester.tap(biometricSwitch());
      await settle(tester);
      expect(enabled(), isFalse, reason: 'the PIN check is open');
      await passPin(tester);
      expect(enabled(), isFalse, reason: 'the prompt is open');
      biometrics.prompts.last.complete(answer);
      await tester.pump();
      await tester.pump();
      expect(enabled(), isTrue);
    }
    expect(biometrics.prompts, hasLength(2));
    expect(biometrics.saved, isEmpty);
  });
}
