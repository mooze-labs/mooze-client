import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart';
import 'package:fpdart/fpdart.dart';

import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';

import 'key_store.dart';
import 'pin_store.dart';

class PinStoreImpl implements PinStore {
  final KeyStore _keyStore;
  final bool Function(PinChangeAuthorization) _redeemChange;

  /// [redeemChange] consumes a change token and says whether it was valid.
  /// Without it, every change is refused.
  PinStoreImpl({
    required KeyStore keyStore,
    bool Function(PinChangeAuthorization)? redeemChange,
  }) : _keyStore = keyStore,
       _redeemChange = redeemChange ?? _refuseChange;

  static bool _refuseChange(PinChangeAuthorization _) => false;

  @override
  TaskEither<String, Unit> save(
    String pin, {
    required PinWriteAuthorization authorization,
  }) {
    if (pin.length < 6) {
      return TaskEither.left("PIN deve ter pelo menos 6 caracteres");
    }

    // A read error counts as "a PIN exists": an unreadable store must not
    // let an initial setup overwrite the current PIN.
    return _keyStore.getKey("pinSalt").map((salt) => salt.isSome()).flatMap((
      exists,
    ) {
      final allowed = switch (authorization) {
        InitialPinSetup() => !exists,
        // Redeemed only when it can be used, so a refused write never
        // spends a valid token.
        final PinChangeAuthorization token => exists && _redeemChange(token),
      };
      if (!allowed) return TaskEither.left(PinStore.unauthorized);
      return _write(pin);
    });
  }

  TaskEither<String, Unit> _write(String pin) {
    final salt = _generateSalt();
    final bytes = utf8.encode("$pin$salt");
    final digest = sha256.convert(bytes);

    return _keyStore
        .saveKey("pinSalt", salt)
        .andThen(() => _keyStore.saveKey("hashedPin", digest.toString()));
  }

  @override
  TaskEither<String, bool> validate(String pin) {
    return _keyStore
        .getKey("pinSalt")
        .flatMap(
          (saltOption) => saltOption.fold(
            () => TaskEither.left("Salt não encontrado."),
            (salt) => _keyStore
                .getKey("hashedPin")
                .flatMap(
                  (hashedPinOption) => hashedPinOption.fold(
                    () => TaskEither.left("PIN não configurado."),
                    (hashedPin) {
                      final bytes = utf8.encode("$pin$salt");
                      final digest = sha256.convert(bytes);
                      return TaskEither.right(digest.toString() == hashedPin);
                    },
                  ),
                ),
          ),
        );
  }

  @override
  Task<bool> hasPin() {
    return _keyStore
        .getKey("pinSalt")
        .map((saltOption) => saltOption.isSome())
        .getOrElse((l) => false);
  }

  @override
  TaskEither<String, Unit> deletePin() {
    return _keyStore
        .deleteKey("pinSalt")
        .andThen(() => _keyStore.deleteKey("hashedPin"));
  }

  String _generateSalt() {
    final secureRandom = SecureRandom(16);
    return base64Encode(secureRandom.bytes);
  }
}
