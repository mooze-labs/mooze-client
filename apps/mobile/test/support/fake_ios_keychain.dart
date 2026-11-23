import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mooze_mobile/shared/storage/secure_storage.dart';

/// One Keychain item: its value and its accessibility, as named by
/// [KeychainAccessibility].
class FakeKeychainItem {
  const FakeKeychainItem(this.value, this.accessibility);

  final String value;
  final String accessibility;

  @override
  String toString() => 'FakeKeychainItem($accessibility)';
}

/// The process stopped: every operation after [FakeIosKeychain.stopAfter]
/// throws this and changes nothing.
class FakeKeychainStopped implements Exception {
  const FakeKeychainStopped();
}

/// The iOS Keychain as `flutter_secure_storage` 9.2.4 drives it, in memory,
/// under the options of [SecureStorageProvider.platform].
///
/// An item is its key, a value and an accessibility. As in the plugin:
/// - a read and [containsKey] find the item under any accessibility;
/// - a write of an item stored under another accessibility deletes it,
///   then adds it: two operations;
/// - a delete and [readAll] match the accessibility of their options, any
///   when the options name none;
/// - a write with no accessibility stores `unlocked`, the Keychain default.
///
/// Each Keychain call is one operation, and [log] records them. After
/// [stopAfter] operations every call throws [FakeKeychainStopped] and
/// changes nothing, as in a process killed there. [failWhen] makes one call
/// fail before it changes anything, as a Keychain error.
class FakeIosKeychain extends FlutterSecureStorage {
  FakeIosKeychain([Map<String, FakeKeychainItem>? items])
    : items = items ?? {},
      super(
        aOptions: SecureStorageProvider.androidOptions,
        iOptions: SecureStorageProvider.iosOptions,
      );

  final Map<String, FakeKeychainItem> items;

  /// Every operation, as `op key accessibility`.
  final List<String> log = [];

  int get operations => log.length;

  /// Operations allowed before the process stops; null never stops.
  int? stopAfter;

  /// A Keychain error for the operation `op` of [key] under
  /// [accessibility] (null: any).
  bool Function(String op, String key, String? accessibility)? failWhen;

  /// Replaces what a read returns, as a copy that reads back wrong.
  String? Function(String key, String? value)? readBack;

  /// The value of [key], under any accessibility.
  String? valueOf(String key) => items[key]?.value;

  /// The accessibility of [key].
  String? accessibilityOf(String key) => items[key]?.accessibility;

  String? _accessibility(IOSOptions? options) =>
      (options ?? iOptions).params['accessibility'];

  void _step(String op, String key, String? accessibility) {
    final limit = stopAfter;
    if (limit != null && operations >= limit) throw const FakeKeychainStopped();
    if (failWhen?.call(op, key, accessibility) ?? false) {
      throw PlatformException(
        code: 'Unexpected security result code',
        message: 'Code: -25308, Message: User interaction is not allowed.',
      );
    }
    log.add('$op $key ${accessibility ?? 'any'}');
  }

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
    _step('read', key, null);
    final value = items[key]?.value;
    return readBack == null ? value : readBack!(key, value);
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
    _step('contains', key, null);
    return items.containsKey(key);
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
    if (value == null) return delete(key: key, iOptions: iOptions);
    final accessibility = _accessibility(iOptions) ?? 'unlocked';
    final existing = items[key];
    if (existing != null && existing.accessibility == accessibility) {
      _step('update', key, accessibility);
      items[key] = FakeKeychainItem(value, accessibility);
      return;
    }
    if (existing != null) {
      // The plugin cannot change the accessibility in place.
      _step('delete', key, null);
      items.remove(key);
    }
    _step('add', key, accessibility);
    items[key] = FakeKeychainItem(value, accessibility);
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
    final accessibility = _accessibility(iOptions);
    _step('delete', key, accessibility);
    final item = items[key];
    if (item == null) return;
    if (accessibility == null || item.accessibility == accessibility) {
      items.remove(key);
    }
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
    final accessibility = _accessibility(iOptions);
    _step('readAll', '*', accessibility);
    return {
      for (final MapEntry(:key, value: item) in items.entries)
        if (accessibility == null || item.accessibility == accessibility)
          key: item.value,
    };
  }
}
