import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show moozeCoreProvider;
import 'package:mooze_mobile/shared/authentication/providers/ensure_auth_session_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/mnemonic_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/wallet_epoch_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/storage/mnemonic_prefetch.dart';

import '../../support/fake_mooze_core.dart';
import '../../support/memory_key_store.dart';

const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

/// Secure storage in memory that counts the reads of the phrase.
class _CountingKeyStore extends MemoryKeyStore {
  int reads = 0;

  @override
  TaskEither<String, Option<String>> getKey(String key) {
    if (key == mnemonicKey) reads++;
    return super.getKey(key);
  }
}

void main() {
  late _CountingKeyStore storage;
  late FakeMoozeCore core;
  late ProviderContainer providers;

  setUp(() {
    storage = _CountingKeyStore()..keys[mnemonicKey] = _phrase;
    core = FakeMoozeCore()
      ..returns(
        #authEnsureSession,
        const AuthEnsureDto(kind: AuthEnsureKind.ready),
      );
    providers = ProviderContainer(
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        moozeCoreProvider.overrideWith((_) async => core),
      ],
    );
    addTearDown(providers.dispose);
  });

  tearDown(MnemonicPrefetch.reset);

  test('the phrase is dropped once nothing listens to it', () async {
    final listener = providers.listen(mnemonicProvider, (_, _) {});
    expect((await providers.read(mnemonicProvider.future)).isSome(), isTrue);
    expect(providers.exists(mnemonicProvider), isTrue);

    listener.close();
    await pumpEventQueue();

    expect(providers.exists(mnemonicProvider), isFalse);
    // The next reader reads the storage again.
    expect((await providers.read(mnemonicProvider.future)).isSome(), isTrue);
    expect(storage.reads, 2);
  });

  test('the session check, which lives for the whole session, does not '
      'keep the phrase', () async {
    expect(await providers.read(ensureAuthSessionProvider.future), isTrue);
    await pumpEventQueue();

    expect(providers.exists(ensureAuthSessionProvider), isTrue);
    expect(providers.exists(mnemonicProvider), isFalse);
    expect(core.count(#authEnsureSession), 1);
  });

  test('another wallet still runs the session check again', () async {
    final listener = providers.listen(ensureAuthSessionProvider, (_, _) {});
    addTearDown(listener.close);
    expect(await providers.read(ensureAuthSessionProvider.future), isTrue);

    providers.read(walletEpochProvider.notifier).bump();

    expect(await providers.read(ensureAuthSessionProvider.future), isTrue);
    expect(core.count(#authEnsureSession), 2);
    expect(storage.reads, 2);
  });

  test('without a phrase the session check stops before the core', () async {
    storage.keys.remove(mnemonicKey);

    expect(await providers.read(ensureAuthSessionProvider.future), isFalse);
    expect(core.count(#authEnsureSession), 0);
  });
}
