import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/storage/keychain_migration.dart';
import 'package:mooze_mobile/shared/storage/mnemonic_prefetch.dart';
import 'package:mooze_mobile/shared/storage/secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_ios_keychain.dart';

const _legacy = 'first_unlock';
const _current = 'first_unlock_this_device';

const _seed =
    'abandon ability able about above absent absorb abstract absurd abuse '
    'access accident';

/// What a wallet of the current store version keeps in the Keychain.
const _values = {
  'mnemonic_mainWallet': _seed,
  'hashedPin': r'v2$scrypt$16384$8$1$c2FsdA==$aGFzaA==',
  'pinSalt': 'c2FsdHNhbHRzYWx0c2FsdA==',
  'pin_lockout': '{"failures":3,"until":0}',
  'wallet_id': '0b6f7a2e-4d1c-4f0e-9a51-6f2b8d0c1e77',
  'jwt': 'eyJhbGciOiJFUzI1NiJ9.eyJleHAiOjF9.c2ln',
  'refresh_token': 'rt-7f1c',
};

/// A device updating from the store version: every item under the legacy
/// options, the device id already this device only, and an item of no one.
FakeIosKeychain _storeVersionKeychain() => FakeIosKeychain({
  for (final MapEntry(:key, :value) in _values.entries)
    key: FakeKeychainItem(value, _legacy),
  'device_id': const FakeKeychainItem('device-1', _current),
  'other': const FakeKeychainItem('kept', _legacy),
});

Future<SharedPreferences> _preferences([
  Map<String, Object> values = const {},
]) {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

void main() {
  late List<String> warnings;

  setUp(() => warnings = []);
  tearDown(() => KeychainMigration.debugSettle(KeychainMigrationResult.done));

  KeychainMigration migration(
    FlutterSecureStorage keychain,
    SharedPreferences preferences,
  ) => KeychainMigration(
    storage: keychain,
    preferences: preferences,
    warn: warnings.add,
  );

  /// Reads every item as the app does once [result] settled.
  Future<Map<String, String?>> appReads(
    FakeIosKeychain keychain,
    KeychainMigrationResult result,
  ) async {
    KeychainMigration.debugSettle(result);
    final storage = AppSecureStorage(storage: keychain);
    return {for (final key in _values.keys) key: await storage.read(key: key)};
  }

  void expectAllMoved(FakeIosKeychain keychain) {
    for (final MapEntry(:key, :value) in _values.entries) {
      expect(keychain.valueOf(key), value, reason: key);
      expect(keychain.accessibilityOf(key), _current, reason: key);
      expect(
        keychain.items.containsKey(KeychainMigration.backupKey(key)),
        isFalse,
        reason: '$key backup',
      );
    }
  }

  group('options', () {
    test('every item is this device only and never synced on iOS', () {
      expect(SecureStorageProvider.iosOptions.params, {
        'accessibility': 'first_unlock_this_device',
        'accountName': 'flutter_secure_storage_service',
        'synchronizable': 'false',
      });
      final storage = SecureStorageProvider.instance;
      expect(storage, isA<AppSecureStorage>());
      expect(storage.iOptions.params, SecureStorageProvider.iosOptions.params);
      expect(
        SecureStorageProvider.platform.iOptions.params,
        SecureStorageProvider.iosOptions.params,
      );
    });

    test('the legacy options are the ones of the store version', () {
      expect(SecureStorageProvider.legacyIOSOptions.params, {
        'accessibility': 'first_unlock',
        'accountName': 'flutter_secure_storage_service',
        'synchronizable': 'false',
      });
    });

    test('a delete matches any accessibility', () {
      expect(
        SecureStorageProvider.anyAccessibilityIOSOptions.params.containsKey(
          'accessibility',
        ),
        isFalse,
      );
    });

    test('Android keeps its storage: same cipher, no re-encryption', () {
      const before = {
        'encryptedSharedPreferences': 'true',
        'resetOnError': 'false',
        'keyCipherAlgorithm': 'RSA_ECB_PKCS1Padding',
        'storageCipherAlgorithm': 'AES_CBC_PKCS7Padding',
        'sharedPreferencesName': '',
        'preferencesKeyPrefix': '',
      };
      expect(SecureStorageProvider.androidOptions.params, before);
      expect(SecureStorageProvider.instance.aOptions.params, before);
      expect(SecureStorageProvider.platform.aOptions.params, before);
    });

    test('the move runs on iOS only', () async {
      // The test host is not iOS: nothing runs, and nothing is left.
      KeychainMigration.start(_preferences(), logger: AppLoggerService());
      expect(await KeychainMigration.settled, KeychainMigrationResult.done);
    });
  });

  test('moves every item to this device only, with the same value', () async {
    final keychain = _storeVersionKeychain();
    final prefs = await _preferences();

    final result = await migration(keychain, prefs).run();

    expect(result.complete, isTrue);
    expectAllMoved(keychain);
    expect(await appReads(keychain, result), _values);
    // Neither the device id nor an item of no one is touched.
    expect(keychain.items['device_id']?.accessibility, _current);
    expect(keychain.items['other']?.accessibility, _legacy);
    expect(keychain.valueOf('other'), 'kept');
    expect(prefs.getBool(KeychainMigration.doneKey), isTrue);
    expect(warnings, isEmpty);
  });

  test('each item goes through its backup, which is read back before the '
      'legacy item is deleted', () async {
    final keychain = FakeIosKeychain({
      'jwt': FakeKeychainItem(_values['jwt']!, _legacy),
    });
    final prefs = await _preferences();

    await migration(keychain, prefs).run();

    expect(keychain.log, [
      'readAll * $_legacy',
      'readAll * $_current',
      'read jwt any',
      'add jwt.v2 $_current',
      'read jwt.v2 any',
      'delete jwt $_legacy',
      'add jwt $_current',
      'read jwt any',
      'delete jwt.v2 $_current',
    ]);
  });

  test('a move stopped after any operation loses nothing: every value stays '
      'readable, and the next launch finishes the move', () async {
    final full = _storeVersionKeychain();
    await migration(full, await _preferences()).run();
    final total = full.operations;
    expect(total, greaterThan(_values.length * 7));

    for (var stop = 0; stop <= total; stop++) {
      final keychain = _storeVersionKeychain()..stopAfter = stop;
      final prefs = await _preferences();
      await migration(keychain, prefs).run();

      // The value is in the item, in its backup, or in both.
      for (final MapEntry(:key, :value) in _values.entries) {
        final item = keychain.valueOf(key);
        final backup = keychain.valueOf(KeychainMigration.backupKey(key));
        expect(item ?? backup, value, reason: '$key, stopped at $stop');
        if (item != null && backup != null) {
          expect(item, value, reason: '$key, stopped at $stop');
        }
      }

      // The next launch: even if its move cannot write anything, the app
      // reads every value.
      keychain
        ..stopAfter = null
        ..failWhen = (op, key, _) => op == 'add' || op == 'update';
      final failed = await migration(keychain, prefs).run();
      expect(
        await appReads(keychain, failed),
        _values,
        reason: 'stopped at $stop, next move failed',
      );

      // The launch after it finishes the move.
      keychain.failWhen = null;
      final done = await migration(keychain, prefs).run();
      expect(done.complete, isTrue, reason: 'stopped at $stop');
      expectAllMoved(keychain);
      expect(await appReads(keychain, done), _values);
      expect(prefs.getBool(KeychainMigration.doneKey), isTrue);
    }
  });

  test('a write under the new options that fails keeps the app on the '
      'legacy items, logged without a value, and the next launch moves '
      'them', () async {
    final keychain = _storeVersionKeychain()
      ..failWhen = (op, key, accessibility) =>
          op == 'add' && accessibility == _current;
    final prefs = await _preferences();

    final failed = await migration(keychain, prefs).run();

    expect(failed.legacy, _values.keys.toSet());
    for (final key in _values.keys) {
      expect(keychain.accessibilityOf(key), _legacy, reason: key);
    }
    expect(await appReads(keychain, failed), _values);
    expect(prefs.getBool(KeychainMigration.doneKey), isNull);

    // A write meanwhile updates the legacy item in place: one operation,
    // no delete.
    keychain.log.clear();
    await AppSecureStorage(
      storage: keychain,
    ).write(key: 'pin_lockout', value: '{"failures":4,"until":0}');
    expect(keychain.log, ['update pin_lockout $_legacy']);

    expect(warnings, hasLength(_values.length));
    for (final warning in warnings) {
      for (final value in [..._values.values, '{"failures":4,"until":0}']) {
        expect(warning, isNot(contains(value)));
      }
      for (final word in _seed.split(' ')) {
        expect(warning, isNot(contains(word)));
      }
    }
    expect(warnings.first, contains('mnemonic_mainWallet'));

    keychain.failWhen = null;
    final done = await migration(keychain, prefs).run();
    expect(done.complete, isTrue);
    expect(keychain.valueOf('pin_lockout'), '{"failures":4,"until":0}');
    expect(keychain.accessibilityOf('pin_lockout'), _current);
  });

  test('a backup that reads back wrong stops the move before the legacy '
      'item is deleted', () async {
    final keychain = _storeVersionKeychain()
      ..readBack = (key, value) =>
          key == KeychainMigration.backupKey('mnemonic_mainWallet')
          ? 'abandon'
          : value;
    final prefs = await _preferences();

    final result = await migration(keychain, prefs).run();

    expect(result.complete, isFalse);
    expect(result.legacy, {'mnemonic_mainWallet'});
    expect(keychain.valueOf('mnemonic_mainWallet'), _seed);
    expect(keychain.accessibilityOf('mnemonic_mainWallet'), _legacy);
    expect(
      keychain.log,
      isNot(contains('delete mnemonic_mainWallet $_legacy')),
    );
    expect((await appReads(keychain, result))['mnemonic_mainWallet'], _seed);
  });

  test('a copy that reads back wrong keeps the backup for the reads', () async {
    final keychain = _storeVersionKeychain();
    var copied = false;
    keychain.readBack = (key, value) {
      if (key != 'mnemonic_mainWallet') return value;
      // The read of the move, after the copy was written.
      if (keychain.accessibilityOf(key) == _current && !copied) {
        copied = true;
        return 'abandon';
      }
      return value;
    };
    final prefs = await _preferences();

    final result = await migration(keychain, prefs).run();

    expect(result.backedUp, contains('mnemonic_mainWallet'));
    expect(
      keychain.valueOf(KeychainMigration.backupKey('mnemonic_mainWallet')),
      _seed,
    );
  });

  test('a wallet whose copy could not be written is read from its backup: '
      'the app never shows no wallet while the seed is stored', () async {
    final keychain = _storeVersionKeychain()
      ..failWhen = (op, key, accessibility) =>
          op == 'add' && key == 'mnemonic_mainWallet';
    final prefs = await _preferences();

    final result = await migration(keychain, prefs).run();

    expect(keychain.items.containsKey('mnemonic_mainWallet'), isFalse);
    expect(result.backedUp, contains('mnemonic_mainWallet'));
    expect(result.legacy, isNot(contains('mnemonic_mainWallet')));
    final reads = await appReads(keychain, result);
    expect(reads['mnemonic_mainWallet'], _seed);
    expect(
      await AppSecureStorage(
        storage: keychain,
      ).containsKey(key: 'mnemonic_mainWallet'),
      isTrue,
    );

    keychain.failWhen = null;
    final done = await migration(keychain, prefs).run();
    expect(done.complete, isTrue);
    expectAllMoved(keychain);
  });

  test('an item written after a failed move wins over its backup', () async {
    final keychain = FakeIosKeychain({
      'pin_lockout': const FakeKeychainItem('{"failures":5}', _current),
      'pin_lockout.v2': const FakeKeychainItem('{"failures":1}', _current),
    });
    final prefs = await _preferences();

    final result = await migration(keychain, prefs).run();

    expect(result.complete, isTrue);
    expect(keychain.valueOf('pin_lockout'), '{"failures":5}');
    expect(keychain.items.containsKey('pin_lockout.v2'), isFalse);
  });

  test('a list that fails moves nothing, and leaves any backup to the '
      'reads', () async {
    final keychain = _storeVersionKeychain()
      ..failWhen = (op, _, _) => op == 'readAll';
    final prefs = await _preferences();

    final result = await migration(keychain, prefs).run();

    expect(result.backedUp, KeychainMigration.keys.toSet());
    expect(result.legacy, isEmpty);
    expect(keychain.log, isEmpty);
    expect(await appReads(keychain, result), _values);
    expect(warnings.single, contains('list'));
  });

  test('a device with nothing to move is done at once', () async {
    final keychain = FakeIosKeychain();
    final prefs = await _preferences();

    final result = await migration(keychain, prefs).run();

    expect(result.complete, isTrue);
    expect(prefs.getBool(KeychainMigration.doneKey), isTrue);
  });

  test('once done, later launches skip the Keychain', () async {
    final keychain = _storeVersionKeychain();
    final prefs = await _preferences({KeychainMigration.doneKey: true});

    final result = await migration(keychain, prefs).run();

    expect(result.complete, isTrue);
    expect(keychain.log, isEmpty);
  });

  test('the keys are every item the app keeps in the secure storage', () {
    expect(KeychainMigration.keys, [
      MnemonicPrefetch.key,
      PinService.hashKey,
      PinService.legacySaltKey,
      PinService.lockoutKey,
      // WalletIdService, and the API session of the core.
      'wallet_id',
      'jwt',
      'refresh_token',
    ]);
    expect(_values.keys, KeychainMigration.keys);
  });
}
