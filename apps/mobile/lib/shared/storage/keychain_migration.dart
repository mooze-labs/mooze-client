import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/app_logger_service.dart';
import '../../services/log_redaction.dart';
import 'secure_storage.dart';

/// What a run of [KeychainMigration] left, for [AppSecureStorage].
@immutable
final class KeychainMigrationResult {
  const KeychainMigrationResult({
    this.backedUp = const {},
    this.legacy = const {},
  });

  /// Every item is under the current options, and no backup is left.
  static const done = KeychainMigrationResult();

  /// The items whose backup copy may still be stored: it holds the value
  /// while the item is missing.
  final Set<String> backedUp;

  /// The items that may still be under the legacy options.
  final Set<String> legacy;

  bool get complete => backedUp.isEmpty && legacy.isEmpty;
}

/// Moves the app's secure items to [SecureStorageProvider.iosOptions]
/// (this device only, never synced), once. iOS only: the accessibility is a
/// Keychain attribute, and Android keeps its storage as it is.
///
/// The plugin cannot change the accessibility of an item in place: a write
/// under other options deletes the item and adds it again. So each item
/// moves through a backup copy, `<key>.v2`:
/// 1. write the backup under the current options and read it back;
/// 2. delete the item under the legacy options;
/// 3. write the item under the current options and read it back;
/// 4. delete the backup.
///
/// At every point the value is in the item, in the backup, or in both. A
/// run stopped anywhere goes on at the next launch: a legacy item starts
/// over at 1; a backup without its item is copied back (3 and 4); a backup
/// next to a current item only goes (4), since that item is the copy, or a
/// later write.
///
/// A failed step leaves the item as it is and is logged, with no value;
/// the next launch tries again. [AppSecureStorage] works from what is left
/// meanwhile. Once every item moved, a flag in the preferences skips the
/// move on later launches.
class KeychainMigration {
  KeychainMigration({
    required FlutterSecureStorage storage,
    required SharedPreferences preferences,
    required void Function(String message) warn,
  }) : _storage = storage,
       _preferences = preferences,
       _log = warn;

  final FlutterSecureStorage _storage;
  final SharedPreferences _preferences;

  /// Receives a warning, redacted, with no value in it.
  final void Function(String message) _log;

  /// The items the app keeps under [SecureStorageProvider]: the recovery
  /// phrase, the PIN hash, the legacy PIN salt, the PIN lockout, the wallet
  /// id and the API session. The device id keeps its own storage, already
  /// this device only.
  static const List<String> keys = [
    'mnemonic_mainWallet',
    'hashedPin',
    'pinSalt',
    'pin_lockout',
    'wallet_id',
    'jwt',
    'refresh_token',
  ];

  /// Preference set once every item moved.
  static const String doneKey = 'keychain_this_device_only';

  /// Tag of the log entries.
  static const String logTag = 'SecureItems';

  static const String _backupSuffix = '.v2';

  static String backupKey(String key) => '$key$_backupSuffix';

  static bool isBackupKey(String key) => key.endsWith(_backupSuffix);

  /// What the move of this launch left, once it settled. Kept as a value,
  /// not as a completed future: a future keeps the zone it was made in.
  static KeychainMigrationResult? _result = KeychainMigrationResult.done;

  /// The move while it runs.
  static Future<KeychainMigrationResult>? _running;

  /// The move of this launch. [AppSecureStorage] waits for it before any
  /// call. It never fails.
  static FutureOr<KeychainMigrationResult> get settled => _result ?? _running!;

  /// Starts the move, before any read of a secure item.
  static void start(
    Future<SharedPreferences> preferences, {
    required AppLoggerService logger,
  }) {
    if (!Platform.isIOS) return;
    _wait(_runOnce(preferences, logger));
  }

  static void _wait(Future<KeychainMigrationResult> move) {
    _result = null;
    _running = move.then((result) => _result = result);
  }

  static Future<KeychainMigrationResult> _runOnce(
    Future<SharedPreferences> preferences,
    AppLoggerService logger,
  ) async {
    try {
      return await KeychainMigration(
        storage: SecureStorageProvider.platform,
        preferences: await preferences,
        warn: (message) => logger.warning(logTag, message),
      ).run();
    } catch (e) {
      logger.warning(logTag, 'move not run: ${redactUntrustedText('$e')}');
      return KeychainMigrationResult(backedUp: keys.toSet());
    }
  }

  /// Sets what [settled] tells, as a launch whose move left [result].
  @visibleForTesting
  static void debugSettle(FutureOr<KeychainMigrationResult> result) {
    if (result is Future<KeychainMigrationResult>) return _wait(result);
    _result = result;
    _running = null;
  }

  /// Runs the move once. Each item moves on its own: one that fails does
  /// not keep the others where they are.
  Future<KeychainMigrationResult> run() async {
    if (_preferences.getBool(doneKey) ?? false) {
      return KeychainMigrationResult.done;
    }
    final Map<String, String> legacyItems;
    final Map<String, String> currentItems;
    try {
      legacyItems = await _storage.readAll(
        iOptions: SecureStorageProvider.legacyIOSOptions,
      );
      currentItems = await _storage.readAll(
        iOptions: SecureStorageProvider.iosOptions,
      );
    } catch (e) {
      _warn('list', null, e);
      // A run stopped before may have left any backup.
      return KeychainMigrationResult(backedUp: keys.toSet());
    }

    final backedUp = <String>{};
    final legacy = <String>{};
    for (final key in keys) {
      final progress = _Progress();
      try {
        await _move(key, legacyItems, currentItems, progress);
      } catch (e) {
        _warn(progress.step, key, e);
        backedUp.add(key);
        if (legacyItems.containsKey(key) && !progress.legacyDeleted) {
          legacy.add(key);
        }
      }
    }

    final result = KeychainMigrationResult(backedUp: backedUp, legacy: legacy);
    if (result.complete) {
      try {
        await _preferences.setBool(doneKey, true);
      } catch (e) {
        // The next launch finds nothing to move, and sets it.
        _warn('done', null, e);
      }
    }
    return result;
  }

  Future<void> _move(
    String key,
    Map<String, String> legacyItems,
    Map<String, String> currentItems,
    _Progress progress,
  ) async {
    final backup = backupKey(key);
    final listed = legacyItems[key];
    if (listed != null) {
      progress.step = 'read';
      final value = await _storage.read(key: key);
      if (value != listed) throw const _Unverified('item');
      progress.step = 'backup';
      await _storage.write(
        key: backup,
        value: value!,
        iOptions: SecureStorageProvider.iosOptions,
      );
      await _expect(backup, value);
      progress.step = 'delete';
      await _storage.delete(
        key: key,
        iOptions: SecureStorageProvider.legacyIOSOptions,
      );
      progress.legacyDeleted = true;
      progress.step = 'copy';
      await _storage.write(
        key: key,
        value: value,
        iOptions: SecureStorageProvider.iosOptions,
      );
      await _expect(key, value);
    } else if (currentItems.containsKey(backup)) {
      progress.step = 'restore';
      final saved = await _storage.read(key: backup);
      if (saved == null) throw const _Unverified('backup');
      if (await _storage.read(key: key) == null) {
        await _storage.write(
          key: key,
          value: saved,
          iOptions: SecureStorageProvider.iosOptions,
        );
        await _expect(key, saved);
      }
    } else {
      return;
    }
    progress.step = 'cleanup';
    await _storage.delete(
      key: backup,
      iOptions: SecureStorageProvider.iosOptions,
    );
  }

  /// Reads [key] back. A copy that differs from [value] is not trusted,
  /// and nothing after it runs.
  Future<void> _expect(String key, String value) async {
    if (await _storage.read(key: key) != value) {
      throw _Unverified(isBackupKey(key) ? 'backup' : 'copy');
    }
  }

  /// Logs the failure with the item's name, never its value.
  void _warn(String step, String? key, Object error) {
    final item = key == null ? '' : ' $key';
    _log('move$item stopped at $step: ${redactUntrustedText('$error')}');
  }
}

/// How far the move of one item went.
class _Progress {
  String step = 'start';

  /// The legacy item is gone: the item is current or missing.
  bool legacyDeleted = false;
}

/// A read that did not give back what was written. It names what was read,
/// never the value.
class _Unverified implements Exception {
  const _Unverified(this.what);

  final String what;

  @override
  String toString() => 'the $what read back differs';
}
