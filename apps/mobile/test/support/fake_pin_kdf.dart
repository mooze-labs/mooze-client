import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_kdf.dart';

/// [PinKdf] without the native library: `v2$fake$<salt>$<sha256>`.
///
/// It keeps the v2 shape the service dispatches on and counts its calls,
/// so a test sees whether a check reached the hash at all.
class FakePinKdf implements PinKdf {
  int hashes = 0;
  int verifies = 0;

  /// What [needsUpgrade] answers.
  bool upgrade = false;

  /// When set, [verify] throws it, as a malformed hash or a dead bridge.
  Object? verifyError;

  int _salt = 0;

  static String _digest(String pin, String salt) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  @override
  Future<String> hash(String pin) async {
    hashes++;
    final salt = '${_salt++}';
    return 'v2\$fake\$$salt\$${_digest(pin, salt)}';
  }

  @override
  Future<bool> verify(String pin, String stored) async {
    verifies++;
    final error = verifyError;
    if (error != null) throw error;
    final parts = stored.split('\$');
    if (parts.length != 4 || parts[0] != 'v2' || parts[1] != 'fake') {
      throw FormatException('malformed PIN hash', stored);
    }
    return _digest(pin, parts[2]) == parts[3];
  }

  @override
  bool needsUpgrade(String stored) => upgrade;
}

/// A [FakePinKdf] whose hash, after [hold], waits for [release]: the slow
/// scrypt of a debug build, where a hash takes seconds and the user taps
/// again.
class HeldPinKdf extends FakePinKdf {
  Completer<void>? _held;

  /// Hashes asked for since [hold], including the ones still held.
  int started = 0;

  void hold() {
    _held = Completer<void>();
    started = 0;
  }

  void release() => _held?.complete();

  @override
  Future<String> hash(String pin) async {
    started++;
    final held = _held;
    if (held != null) await held.future;
    return super.hash(pin);
  }
}

/// The secure-storage values of a legacy v1 PIN: SHA-256 of `pin + salt`,
/// as builds before the KDF wrote it.
Map<String, String> legacyPinValues(
  String pin, {
  String salt = 'c2FsdHNhbHRzYWx0c2FsdA==',
}) => {
  'pinSalt': salt,
  'hashedPin': sha256.convert(utf8.encode('$pin$salt')).toString(),
};
