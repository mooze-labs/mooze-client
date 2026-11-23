import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/features/splash/presentation/splash_screen.dart';
import 'package:mooze_mobile/shared/key_management/providers/has_pin_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/mnemonic_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/key_store.dart';

import '../../support/memory_key_store.dart';
import '../../support/pump_app.dart';

const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

/// A secure storage that cannot be read.
class _UnreadableKeyStore implements KeyStore {
  @override
  TaskEither<String, Option<String>> getKey(String key) =>
      TaskEither.left('locked');

  @override
  TaskEither<String, Unit> saveKey(String key, String value) =>
      TaskEither.left('locked');

  @override
  TaskEither<String, Unit> deleteKey(String key) => TaskEither.left('locked');
}

void main() {
  late AppAuthState auth;

  setUp(() => auth = AppAuthState());

  Future<TestApp> launch(
    WidgetTester tester, {
    required bool pending,
    String? mnemonic,
    KeyStore? keys,
  }) async {
    final app = await pumpApp(
      tester,
      routes: [
        GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      ],
      initialLocation: '/splash',
      stubs: const [
        '/setup/previous-wallet',
        '/setup/pin/verify',
        '/setup/onboarding',
        '/setup/first-access',
      ],
      preferences: {
        PreviousInstall.installIdKey: 'install-1',
        if (pending) PreviousInstall.walletPendingKey: true,
      },
      overrides: [
        mnemonicProvider.overrideWith(
          (_) async => Option.fromNullable(mnemonic),
        ),
        hasPinProvider.overrideWith((_) async => true),
        keyStoreProvider.overrideWithValue(
          keys ??
              MemoryKeyStore({
                if (mnemonic != null) 'mnemonic_mainWallet': mnemonic,
              }),
        ),
        appAuthStateProvider.overrideWithValue(auth),
      ],
    );
    await app.settle(tester, frames: 30);
    return app;
  }

  testWidgets('a wallet left by an earlier installation opens the question, '
      'not the PIN of the wallet', (tester) async {
    final app = await launch(tester, pending: true, mnemonic: _phrase);

    expect(app.stubs.locations, ['/setup/previous-wallet']);
    expect(auth.status, AuthStatus.locked);
    expect(app.read(previousInstallProvider).walletPending, isTrue);
    await app.close(tester);
  });

  testWidgets('a wallet of this installation asks for its PIN', (tester) async {
    final app = await launch(tester, pending: false, mnemonic: _phrase);

    expect(app.stubs.locations, ['/setup/pin/verify']);
    await app.close(tester);
  });

  testWidgets('no wallet stored: the next one is this installation\'s own', (
    tester,
  ) async {
    final app = await launch(tester, pending: true);

    expect(app.stubs.last, '/setup/onboarding');
    expect(app.read(previousInstallProvider).walletPending, isFalse);
    await app.close(tester);
  });

  testWidgets('a storage that cannot be read keeps the question', (
    tester,
  ) async {
    final app = await launch(
      tester,
      pending: true,
      keys: _UnreadableKeyStore(),
    );

    expect(app.read(previousInstallProvider).walletPending, isTrue);
    await app.close(tester);
  });
}
