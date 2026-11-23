import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The platform secure storage, in memory, under the app's own stores.
///
/// [install] hands it to `flutter_secure_storage`, whose test platform reads
/// and writes this map: the key store, the credential store and
/// `AppSecureStorage` run over it as on a device. A write can fail as a
/// Keychain error, and a read can give back other than what was written.
class FlakySecureStorage extends MapBase<String, String> {
  final Map<String, String> _items = {};

  /// The key of every write, in order, failed ones too.
  final List<String> writes = [];

  /// The error that a write of [key] throws before it stores anything; null
  /// lets the write through.
  Object? Function(String key, String value)? failWrite;

  /// Replaces what a read of [key] returns, as a copy that reads back wrong.
  String? Function(String key, String? stored)? readBack;

  /// Makes this map the platform storage of `flutter_secure_storage`.
  void install() => FlutterSecureStorage.setMockInitialValues(this);

  /// The writes of [key].
  int writesOf(String key) => writes.where((k) => k == key).length;

  /// What [key] holds, whatever [readBack] says.
  String? valueOf(String key) => _items[key];

  @override
  String? operator [](Object? key) {
    final stored = _items[key];
    final replace = readBack;
    return replace == null || key is! String ? stored : replace(key, stored);
  }

  @override
  void operator []=(String key, String value) {
    writes.add(key);
    final error = failWrite?.call(key, value);
    if (error != null) throw error;
    _items[key] = value;
  }

  @override
  void clear() => _items.clear();

  @override
  Iterable<String> get keys => _items.keys;

  @override
  String? remove(Object? key) => _items.remove(key);
}

/// A Keychain write refused while the device is locked.
PlatformException keychainError([
  String message = 'Code: -25308, Message: User interaction is not allowed.',
]) => PlatformException(
  code: 'Unexpected security result code',
  message: message,
);
