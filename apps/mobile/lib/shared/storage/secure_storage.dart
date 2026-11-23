import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'keychain_migration.dart';

/// Centralized secure storage configuration
class SecureStorageProvider {
  SecureStorageProvider._();

  /// Android keeps the options of the first release: another cipher or
  /// storage would have to re-encrypt every item, or lose it.
  static const AndroidOptions androidOptions = AndroidOptions(
    encryptedSharedPreferences: true,
  );

  /// Readable after the first unlock, on this device only, and never synced
  /// to iCloud: neither an encrypted backup restored to another device nor
  /// a Keychain sync carries the recovery phrase or the PIN.
  static const IOSOptions iosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    synchronizable: false,
  );

  /// The iOS options of every item before: a backup restored to another
  /// device took the items along. Only [KeychainMigration] uses them.
  static const IOSOptions legacyIOSOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock,
  );

  /// Matches an item whatever its accessibility. A delete takes it, so it
  /// also removes an item that [KeychainMigration] left under
  /// [legacyIOSOptions].
  static const IOSOptions anyAccessibilityIOSOptions = IOSOptions(
    accessibility: null,
  );

  /// The plugin under these options, without [AppSecureStorage].
  static const FlutterSecureStorage platform = FlutterSecureStorage(
    aOptions: androidOptions,
    iOptions: iosOptions,
  );

  static FlutterSecureStorage get instance => const AppSecureStorage();
}

/// A secure item that did not read back as it was written. It names what
/// was read, never the value.
class ReadBackMismatch implements Exception {
  const ReadBackMismatch(this.what);

  final String what;

  @override
  String toString() => 'the $what read back differs';
}

/// Writes that count only once the storage gives them back: the move of
/// [KeychainMigration] and the saves of the recovery phrase.
extension ReadBack on FlutterSecureStorage {
  /// Reads [key] back. A copy that differs from [value] is not trusted:
  /// throws [ReadBackMismatch] naming [what], the key by default.
  Future<void> expectStored(String key, String value, {String? what}) async {
    if (await read(key: key) != value) throw ReadBackMismatch(what ?? key);
  }
}

/// The storage of the app's secure items: [SecureStorageProvider.platform]
/// once [KeychainMigration] has settled.
///
/// Every call waits for the move of this launch, and then follows what it
/// left (see [KeychainMigrationResult]):
/// - a read that finds no item takes its backup copy, when one may be left;
/// - a write keeps an item that is still legacy under the legacy options,
///   so it is updated in place: the plugin replaces an item whose
///   accessibility changes by a delete and an add;
/// - a delete removes the item under any accessibility, and its backup
///   copy first;
/// - [readAll] lists the items under any accessibility, without backups.
class AppSecureStorage extends FlutterSecureStorage {
  const AppSecureStorage({
    FlutterSecureStorage storage = SecureStorageProvider.platform,
  }) : _storage = storage,
       super(
         aOptions: SecureStorageProvider.androidOptions,
         iOptions: SecureStorageProvider.iosOptions,
       );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final moved = await KeychainMigration.settled;
    final value = await _storage.read(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    if (value != null || !moved.backedUp.contains(key)) return value;
    // The move stopped after the item was deleted and before its copy was
    // written: the backup holds the value until a later launch puts it
    // back.
    return _storage.read(
      key: KeychainMigration.backupKey(key),
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      return delete(
        key: key,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
    }
    final moved = await KeychainMigration.settled;
    final legacy = moved.legacy.contains(key);
    await _storage.write(
      key: key,
      value: value,
      iOptions:
          iOptions ??
          (legacy
              ? SecureStorageProvider.legacyIOSOptions
              : SecureStorageProvider.iosOptions),
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final moved = await KeychainMigration.settled;
    if (moved.backedUp.contains(key)) {
      // The backup first: a stop between the two leaves the item, never a
      // lone backup that the next launch would put back.
      await _storage.delete(
        key: KeychainMigration.backupKey(key),
        iOptions: SecureStorageProvider.anyAccessibilityIOSOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
    }
    await _storage.delete(
      key: key,
      iOptions: iOptions ?? SecureStorageProvider.anyAccessibilityIOSOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<Map<String, String>> readAll({
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await KeychainMigration.settled;
    final all = await _storage.readAll(
      iOptions: iOptions ?? SecureStorageProvider.anyAccessibilityIOSOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    return {
      for (final MapEntry(:key, :value) in all.entries)
        if (!KeychainMigration.isBackupKey(key)) key: value,
    };
  }

  @override
  Future<bool> containsKey({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final moved = await KeychainMigration.settled;
    Future<bool> has(String k) => _storage.containsKey(
      key: k,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    if (await has(key)) return true;
    return moved.backedUp.contains(key) &&
        await has(KeychainMigration.backupKey(key));
  }
}
