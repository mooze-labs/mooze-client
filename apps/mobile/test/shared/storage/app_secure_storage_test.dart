import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/storage/keychain_migration.dart';
import 'package:mooze_mobile/shared/storage/secure_storage.dart';

import '../../support/fake_ios_keychain.dart';

const _legacy = 'first_unlock';
const _current = 'first_unlock_this_device';

void main() {
  tearDown(() => KeychainMigration.debugSettle(KeychainMigrationResult.done));

  group('after a complete move', () {
    test('a write stores the item this device only', () async {
      final keychain = FakeIosKeychain();
      await AppSecureStorage(
        storage: keychain,
      ).write(key: 'hashedPin', value: 'h');

      expect(keychain.accessibilityOf('hashedPin'), _current);
    });

    test('a delete removes the item whatever its accessibility', () async {
      for (final accessibility in [_legacy, _current, 'unlocked']) {
        final keychain = FakeIosKeychain({
          'wallet_id': FakeKeychainItem('id', accessibility),
        });
        await AppSecureStorage(storage: keychain).delete(key: 'wallet_id');
        expect(keychain.items, isEmpty, reason: accessibility);
      }
    });

    test('a write of null deletes whatever the accessibility', () async {
      final keychain = FakeIosKeychain({
        'jwt': const FakeKeychainItem('j', _legacy),
      });
      await AppSecureStorage(storage: keychain).write(key: 'jwt', value: null);
      expect(keychain.items, isEmpty);
    });

    test('a read that finds nothing does not look for a backup', () async {
      final keychain = FakeIosKeychain({
        'pin_lockout.v2': const FakeKeychainItem('stale', _current),
      });
      final storage = AppSecureStorage(storage: keychain);

      expect(await storage.read(key: 'pin_lockout'), isNull);
      expect(keychain.log, ['read pin_lockout any']);
    });

    test('readAll lists the items under any accessibility, without the '
        'backups', () async {
      final keychain = FakeIosKeychain({
        'jwt': const FakeKeychainItem('j', _current),
        'refresh_token': const FakeKeychainItem('r', _legacy),
        'jwt.v2': const FakeKeychainItem('j', _current),
      });

      expect(await AppSecureStorage(storage: keychain).readAll(), {
        'jwt': 'j',
        'refresh_token': 'r',
      });
    });
  });

  group('after a move that left work', () {
    test('a missing item is read from its backup', () async {
      KeychainMigration.debugSettle(
        const KeychainMigrationResult(backedUp: {'mnemonic_mainWallet'}),
      );
      final keychain = FakeIosKeychain({
        'mnemonic_mainWallet.v2': const FakeKeychainItem('seed', _current),
      });
      final storage = AppSecureStorage(storage: keychain);

      expect(await storage.read(key: 'mnemonic_mainWallet'), 'seed');
      expect(await storage.containsKey(key: 'mnemonic_mainWallet'), isTrue);
    });

    test('a stored item wins over its backup', () async {
      KeychainMigration.debugSettle(
        const KeychainMigrationResult(backedUp: {'pin_lockout'}),
      );
      final keychain = FakeIosKeychain({
        'pin_lockout': const FakeKeychainItem('new', _legacy),
        'pin_lockout.v2': const FakeKeychainItem('old', _current),
      });

      expect(
        await AppSecureStorage(storage: keychain).read(key: 'pin_lockout'),
        'new',
      );
    });

    test('a write keeps a legacy item where it is, updated in place', () async {
      KeychainMigration.debugSettle(
        const KeychainMigrationResult(legacy: {'hashedPin'}),
      );
      final keychain = FakeIosKeychain({
        'hashedPin': const FakeKeychainItem('v1', _legacy),
      });

      await AppSecureStorage(
        storage: keychain,
      ).write(key: 'hashedPin', value: 'v2');

      expect(keychain.items['hashedPin']?.value, 'v2');
      expect(keychain.log, ['update hashedPin $_legacy']);
    });

    test('a delete removes the backup first, then the item', () async {
      KeychainMigration.debugSettle(
        const KeychainMigrationResult(
          backedUp: {'mnemonic_mainWallet'},
          legacy: {'mnemonic_mainWallet'},
        ),
      );
      final keychain = FakeIosKeychain({
        'mnemonic_mainWallet': const FakeKeychainItem('seed', _legacy),
        'mnemonic_mainWallet.v2': const FakeKeychainItem('seed', _current),
      });

      await AppSecureStorage(
        storage: keychain,
      ).delete(key: 'mnemonic_mainWallet');

      expect(keychain.items, isEmpty);
      expect(keychain.log, [
        'delete mnemonic_mainWallet.v2 any',
        'delete mnemonic_mainWallet any',
      ]);
    });

    test('a delete stopped between the two leaves the wallet, never a lone '
        'backup', () async {
      KeychainMigration.debugSettle(
        const KeychainMigrationResult(backedUp: {'mnemonic_mainWallet'}),
      );
      final keychain = FakeIosKeychain({
        'mnemonic_mainWallet': const FakeKeychainItem('seed', _current),
        'mnemonic_mainWallet.v2': const FakeKeychainItem('seed', _current),
      })..stopAfter = 1;

      await expectLater(
        AppSecureStorage(storage: keychain).delete(key: 'mnemonic_mainWallet'),
        throwsA(isA<FakeKeychainStopped>()),
      );

      expect(keychain.items.keys, ['mnemonic_mainWallet']);
    });

    test('a failed backup delete keeps the item', () async {
      KeychainMigration.debugSettle(
        const KeychainMigrationResult(backedUp: {'mnemonic_mainWallet'}),
      );
      final keychain = FakeIosKeychain({
        'mnemonic_mainWallet.v2': const FakeKeychainItem('seed', _current),
        'mnemonic_mainWallet': const FakeKeychainItem('seed', _legacy),
      })..failWhen = (op, key, _) => op == 'delete' && key.endsWith('.v2');

      await expectLater(
        AppSecureStorage(storage: keychain).delete(key: 'mnemonic_mainWallet'),
        throwsA(anything),
      );

      expect(keychain.valueOf('mnemonic_mainWallet'), 'seed');
    });

    test('every call waits for the move of the launch', () async {
      final keychain = FakeIosKeychain({
        'jwt': const FakeKeychainItem('j', _current),
      });
      final storage = AppSecureStorage(storage: keychain);
      final moved = Completer<KeychainMigrationResult>();
      KeychainMigration.debugSettle(moved.future);

      final read = storage.read(key: 'jwt');
      await Future<void>.delayed(Duration.zero);
      expect(keychain.log, isEmpty);

      moved.complete(KeychainMigrationResult.done);
      expect(await read, 'j');
    });
  });
}
