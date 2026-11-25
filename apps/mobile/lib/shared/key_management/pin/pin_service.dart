import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/clock/clock.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/store/key_store.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store.dart';

import 'pin_kdf.dart';
import 'pin_lockout.dart';

/// The result of [PinService.verify].
sealed class PinCheck {
  const PinCheck();
}

/// The PIN is right. The lockout is cleared.
final class PinAccepted extends PinCheck {
  const PinAccepted();
}

/// The PIN is wrong. [status] is the lockout it caused.
final class PinRejected extends PinCheck {
  const PinRejected(this.status);
  final PinLockoutStatus status;
}

/// The PIN was not checked: the lockout holds.
final class PinLockedOut extends PinCheck {
  const PinLockedOut(this.status);
  final PinLockoutStatus status;
}

/// The PIN could not be checked: none is stored, or the storage failed.
final class PinUnavailable extends PinCheck {
  const PinUnavailable(this.reason);
  final String reason;
}

/// The result of [PinService.recoverWithPhrase].
sealed class PhraseCheck {
  const PhraseCheck();
}

/// The phrase is the wallet's. The lockout is cleared.
final class PhraseAccepted extends PhraseCheck {
  const PhraseAccepted();
}

/// The phrase is not the wallet's, or no phrase is stored. Nothing changed.
final class PhraseRejected extends PhraseCheck {
  const PhraseRejected();
}

/// The storage failed: reading the stored phrase, or clearing the lockout.
/// Nothing changed and nothing counts: the user tries again with the same
/// words. [reason] is the storage's error, for the log only.
final class PhraseUnavailable extends PhraseCheck {
  const PhraseUnavailable(this.reason);
  final String reason;
}

/// The one PIN implementation: create, verify, change, lockout and
/// recovery by the recovery phrase.
///
/// - The hash is [PinKdf] (scrypt, v2). A legacy SHA-256 hash (v1) still
///   verifies, and a right PIN rehashes it to v2.
/// - The lockout lives in secure storage. A check counts as a failure
///   before the hash runs, so killing the app mid-check spends the attempt.
/// - After [pinHardLockFailures] failures only [recoverWithPhrase] unlocks.
///   Nothing is ever wiped.
class PinService {
  PinService({
    required KeyStore keyStore,
    required PinKdf kdf,
    required Clock clock,
    bool Function(PinChangeAuthorization)? redeemChange,
  }) : _keys = keyStore,
       _kdf = kdf,
       _clock = clock,
       _redeemChange = redeemChange ?? _refuseChange;

  final KeyStore _keys;
  final PinKdf _kdf;
  final Clock _clock;
  final bool Function(PinChangeAuthorization) _redeemChange;

  /// The end of the last [create]. Each one waits for it, so no other
  /// write lands between a create's check of the store and its own write:
  /// two initial setups at once would both find no PIN, and both write.
  Future<void> _lastCreate = Future.value();

  static bool _refuseChange(PinChangeAuthorization _) => false;

  /// Failure of a write without a valid [PinWriteAuthorization].
  static const String unauthorized = 'pin_write_unauthorized';

  /// Secure-storage key of the hash (v2 text, or the legacy v1 hex).
  static const String hashKey = 'hashedPin';

  /// Secure-storage key of the legacy v1 salt.
  static const String legacySaltKey = 'pinSalt';

  /// Secure-storage key of the lockout.
  static const String lockoutKey = 'pin_lockout';

  static const int minLength = 6;

  int get _now => _clock.now().millisecondsSinceEpoch;

  /// Whether a PIN is stored. A read error counts as none.
  Future<bool> hasPin() async {
    final stored = await _pinExists().run();
    return stored.getOrElse((_) => false);
  }

  /// Whether a PIN is stored, or why the storage could not tell. For a
  /// check that must not be skipped: [hasPin] counts a read error as none.
  TaskEither<String, bool> pinStored() => _pinExists();

  TaskEither<String, bool> _pinExists() => _keys
      .getKey(hashKey)
      .flatMap(
        (hash) => hash.isSome()
            ? TaskEither.right(true)
            : _keys.getKey(legacySaltKey).map((salt) => salt.isSome()),
      );

  /// Writes [pin] when [authorization] allows it: an [InitialPinSetup] only
  /// while no PIN is stored, a [PinChangeAuthorization] only over an
  /// existing PIN and only once. Anything else fails with [unauthorized]
  /// and writes nothing. A new PIN clears the lockout.
  TaskEither<String, Unit> create(
    String pin, {
    required PinWriteAuthorization authorization,
  }) {
    if (pin.length < minLength) {
      return TaskEither.left('PIN deve ter pelo menos 6 caracteres');
    }
    return TaskEither(() {
      final result = _lastCreate.then(
        (_) => _checkAndWrite(pin, authorization).run(),
      );
      _lastCreate = result.then<void>((_) {}, onError: (_) {});
      return result;
    });
  }

  TaskEither<String, Unit> _checkAndWrite(
    String pin,
    PinWriteAuthorization authorization,
  ) {
    // A read error counts as "a PIN exists": an unreadable store must not
    // let an initial setup overwrite the current PIN.
    return _pinExists().orElse<String>((_) => TaskEither.right(true)).flatMap((
      exists,
    ) {
      final allowed = switch (authorization) {
        InitialPinSetup() => !exists,
        // Redeemed only when it can be used, so a refused write never
        // spends a valid token.
        final PinChangeAuthorization token => exists && _redeemChange(token),
      };
      if (!allowed) return TaskEither.left(unauthorized);
      return _writeHash(pin).andThen(() => _saveLockout(PinLockout.clear));
    });
  }

  TaskEither<String, Unit> _writeHash(String pin) =>
      TaskEither<String, String>.tryCatch(
            () => _kdf.hash(pin),
            (e, _) => 'PIN hash failed: $e',
          )
          .flatMap((hash) => _keys.saveKey(hashKey, hash))
          .andThen(() => _keys.deleteKey(legacySaltKey));

  /// The lockout now, without checking a PIN.
  Future<PinLockoutStatus> status() async {
    final loaded = await _loadLockout().run();
    final lockout = loaded.toNullable();
    // Unreadable storage: nothing can be checked anyway.
    if (lockout == null) return PinLockoutStatus.open;
    final now = _now;
    final seen = lockout.seenAt(now);
    if (seen.lastSeenWallClockMs != lockout.lastSeenWallClockMs) {
      await _saveLockout(seen).run();
    }
    return seen.statusAt(now);
  }

  /// Checks [pin] against the stored hash, under the lockout.
  Future<PinCheck> verify(String pin) async {
    final loaded = await _loadLockout().run();
    if (loaded.isLeft()) {
      return PinUnavailable(loaded.getLeft().toNullable()!);
    }
    final now = _now;
    final lockout = loaded.getRight().toNullable()!.seenAt(now);
    final before = lockout.statusAt(now);
    if (before.blocked) {
      await _saveLockout(lockout).run();
      return PinLockedOut(before);
    }

    final storedResult = await _readHash().run();
    if (storedResult.isLeft()) {
      return PinUnavailable(storedResult.getLeft().toNullable()!);
    }
    final stored = storedResult.getRight().toNullable()!;

    // Write-ahead: the attempt counts as a failure before the hash runs.
    final failed = lockout.afterFailure(now);
    final saved = await _saveLockout(failed).run();
    if (saved.isLeft()) {
      // A check that cannot be counted is not made.
      return PinUnavailable(saved.getLeft().toNullable()!);
    }

    final bool matches;
    try {
      matches = switch (stored) {
        _StoredV2(:final hash) => await _kdf.verify(pin, hash),
        _StoredV1(:final hash, :final salt) => _legacyMatches(pin, hash, salt),
      };
    } catch (e) {
      return PinUnavailable('PIN check failed: $e');
    }
    if (!matches) return PinRejected(failed.statusAt(now));

    await _saveLockout(PinLockout.clear.seenAt(now)).run();
    final needsRehash = switch (stored) {
      _StoredV1() => true,
      _StoredV2(:final hash) => _kdf.needsUpgrade(hash),
    };
    // Best effort: the old hash still verifies if this fails.
    if (needsRehash) await _writeHash(pin).run();
    return const PinAccepted();
  }

  /// A biometric or the device credential proved the owner: wrong PINs
  /// typed before no longer count. A hard lock stays; only the recovery
  /// phrase lifts it.
  Future<void> forgiveFailures() async {
    final loaded = await _loadLockout().run();
    final lockout = loaded.toNullable();
    if (lockout == null || lockout.hardLocked || lockout.failures == 0) return;
    await _saveLockout(PinLockout.clear.seenAt(_now)).run();
  }

  /// Lifts the lockout when [phrase] is the recovery phrase of the stored
  /// wallet. The words are compared after trimming and lower-casing, in
  /// constant time. A wrong phrase changes nothing.
  ///
  /// A storage failure is [PhraseUnavailable], never [PhraseRejected]: the
  /// right phrase must not read as a wrong one. Neither outcome counts
  /// against the lockout.
  Future<PhraseCheck> recoverWithPhrase(
    String phrase,
    MnemonicStore wallet,
  ) async {
    final stored = await wallet.getMnemonic().run();
    switch (stored) {
      // Unread, the words were not compared: the same answer whatever the
      // user typed.
      case Left(value: final reason):
        return PhraseUnavailable(reason);
      case Right(value: None()):
        return const PhraseRejected();
      case Right(value: Some(value: final mnemonic)):
        if (!_sameWords(phrase, mnemonic)) return const PhraseRejected();
    }
    final cleared = await _saveLockout(PinLockout.clear.seenAt(_now)).run();
    return cleared.match(PhraseUnavailable.new, (_) => const PhraseAccepted());
  }

  /// Deletes the PIN and its lockout, with the wallet.
  TaskEither<String, Unit> deletePin() => _keys
      .deleteKey(legacySaltKey)
      .andThen(() => _keys.deleteKey(hashKey))
      .andThen(() => _keys.deleteKey(lockoutKey));

  TaskEither<String, _StoredHash> _readHash() => _keys
      .getKey(hashKey)
      .flatMap(
        (hash) => hash.match(
          () => TaskEither.left('PIN não configurado.'),
          (h) => h.startsWith(pinHashV2Prefix)
              ? TaskEither.right(_StoredV2(h))
              : _keys
                    .getKey(legacySaltKey)
                    .flatMap(
                      (salt) => salt.match(
                        () => TaskEither.left('Salt não encontrado.'),
                        (s) => TaskEither.right(_StoredV1(h, s)),
                      ),
                    ),
        ),
      );

  TaskEither<String, PinLockout> _loadLockout() => _keys
      .getKey(lockoutKey)
      .map((text) => text.match(() => PinLockout.clear, PinLockout.decode));

  TaskEither<String, Unit> _saveLockout(PinLockout lockout) =>
      _keys.saveKey(lockoutKey, lockout.encode());

  static bool _legacyMatches(String pin, String hash, String salt) {
    final digest = sha256.convert(utf8.encode('$pin$salt')).toString();
    return _constantTimeEquals(digest, hash);
  }

  static bool _sameWords(String typed, String stored) {
    String normalize(String s) =>
        s.trim().toLowerCase().split(RegExp(r'\s+')).join(' ');
    return _constantTimeEquals(normalize(typed), normalize(stored));
  }

  static bool _constantTimeEquals(String a, String b) {
    final x = utf8.encode(a);
    final y = utf8.encode(b);
    if (x.length != y.length) return false;
    var diff = 0;
    for (var i = 0; i < x.length; i++) {
      diff |= x[i] ^ y[i];
    }
    return diff == 0;
  }
}

sealed class _StoredHash {
  const _StoredHash();
}

final class _StoredV2 extends _StoredHash {
  const _StoredV2(this.hash);
  final String hash;
}

final class _StoredV1 extends _StoredHash {
  const _StoredV1(this.hash, this.salt);
  final String hash;
  final String salt;
}
