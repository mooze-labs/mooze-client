import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/mnemonic_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/wallet_epoch_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/key_store.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/storage/mnemonic_prefetch.dart';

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
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MemoryKeyStore storage;
  late ProviderContainer providers;

  setUp(() {
    storage = _MemoryKeyStore();
    providers = ProviderContainer(
      overrides: [keyStoreProvider.overrideWithValue(storage)],
    );
    addTearDown(providers.dispose);
  });

  tearDown(MnemonicPrefetch.clear);

  test('the mnemonic held in memory follows the wallet once the epoch moves '
      'on', () async {
    storage.keys[mnemonicKey] = _wallet1;
    expect(await providers.read(mnemonicProvider.future), some(_wallet1));

    // Delete, then another wallet in the same process.
    storage.keys.remove(mnemonicKey);
    storage.keys[mnemonicKey] = _wallet2;
    providers.read(walletEpochProvider.notifier).bump();

    expect(await providers.read(mnemonicProvider.future), some(_wallet2));
  });

  test('after a delete with no new wallet, no mnemonic is held', () async {
    storage.keys[mnemonicKey] = _wallet1;
    expect(await providers.read(mnemonicProvider.future), some(_wallet1));

    storage.keys.remove(mnemonicKey);
    providers.read(walletEpochProvider.notifier).bump();

    expect(await providers.read(mnemonicProvider.future), none<String>());
  });

  test('each bump moves the epoch on', () {
    expect(providers.read(walletEpochProvider), 0);
    providers.read(walletEpochProvider.notifier).bump();
    providers.read(walletEpochProvider.notifier).bump();
    expect(providers.read(walletEpochProvider), 2);
  });

  test('a bump drops the boot prefetch, so the next read reaches secure '
      'storage', () async {
    FlutterSecureStorage.setMockInitialValues({MnemonicPrefetch.key: _wallet1});
    expect(await MnemonicPrefetch.start(), _wallet1);

    // Another wallet lands in secure storage.
    FlutterSecureStorage.setMockInitialValues({MnemonicPrefetch.key: _wallet2});
    expect(await MnemonicPrefetch.get(), _wallet1, reason: 'still cached');

    providers.read(walletEpochProvider.notifier).bump();
    expect(await MnemonicPrefetch.get(), _wallet2);
  });
}
