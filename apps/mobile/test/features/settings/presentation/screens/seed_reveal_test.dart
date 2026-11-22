import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/settings_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/wallet_epoch_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/key_store.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../shared/authentication/fake_biometrics.dart';

/// Secure storage, in memory.
class _MemoryKeyStore implements KeyStore {
  final keys = <String, String>{};

  @override
  TaskEither<String, Option<String>> getKey(String key) =>
      TaskEither.right(Option.fromNullable(keys[key]));

  @override
  TaskEither<String, Unit> saveKey(String key, String value) {
    keys[key] = value;
    return TaskEither.right(unit);
  }

  @override
  TaskEither<String, Unit> deleteKey(String key) {
    keys.remove(key);
    return TaskEither.right(unit);
  }
}

const _wallet1 =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';
const _wallet2 =
    'legal winner thank year wave sausage '
    'worth useful legal winner thank yellow';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late _MemoryKeyStore storage;
  late ProviderContainer providers;
  late GoRouter router;

  setUp(() => storage = _MemoryKeyStore());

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
        biometricServiceProvider.overrideWithValue(
          FakeBiometrics(fingerprintDevice),
        ),
        keyStoreProvider.overrideWithValue(storage),
      ],
    );
    addTearDown(providers.dispose);
    router = GoRouter(
      initialLocation: '/settings',
      routes: [
        GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
        // The PIN check, confirmed by a tap.
        GoRoute(
          path: '/setup/pin/verify',
          builder: (_, state) {
            final args = state.extra! as VerifyPinArgs;
            return Scaffold(
              body: TextButton(
                onPressed: () => args.onPinConfirmed!(),
                child: const Text('PIN ok'),
              ),
            );
          },
        ),
        GoRoute(
          path: '/settings/view-mnemonic',
          builder: (_, state) => Scaffold(body: Text('phrase: ${state.extra}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: providers,
        child: MaterialApp.router(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('pt'),
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> pumpRoute(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens the recovery phrase behind the PIN, as the settings row does.
  Future<void> reveal(WidgetTester tester) async {
    final row = find.text(t.settings_view_recovery_phrase);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await pumpRoute(tester);
    await tester.tap(find.text('PIN ok'));
    await pumpRoute(tester);
  }

  Future<void> saveWallet(String mnemonic) async {
    final saved = await MnemonicStoreImpl(
      keyStore: storage,
    ).saveMnemonic(mnemonic).run();
    expect(saved.isRight(), isTrue);
  }

  testWidgets('the reveal shows the phrase of the wallet stored now, after a '
      'delete and a new wallet', (tester) async {
    await saveWallet(_wallet1);
    await open(tester);

    await reveal(tester);
    expect(find.text('phrase: $_wallet1'), findsOneWidget);

    router.pop();
    await pumpRoute(tester);

    // The wallet is deleted and another one is created in this process.
    await storage.deleteKey(mnemonicKey).run();
    await saveWallet(_wallet2);
    providers.read(walletEpochProvider.notifier).bump();
    await tester.pump();

    await reveal(tester);
    expect(find.text('phrase: $_wallet1'), findsNothing);
    expect(find.text('phrase: $_wallet2'), findsOneWidget);
  });

  testWidgets('with no phrase stored, the reveal shows nothing', (
    tester,
  ) async {
    await open(tester);

    await reveal(tester);
    expect(find.textContaining('phrase:'), findsNothing);
    expect(find.text(t.seed_not_found), findsOneWidget);
  });
}
