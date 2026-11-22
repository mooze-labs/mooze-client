import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/key_management/store/key_store.dart';

/// Secure storage, in memory. A new service over the same store sees what
/// the old one wrote, as after a restart.
class MemoryKeyStore implements KeyStore {
  MemoryKeyStore([Map<String, String>? initial]) : keys = {...?initial};

  final Map<String, String> keys;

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
