import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';

/// Proof, issued right after a forced PIN check, that the user may perform
/// one destructive or security-weakening action in the current flow.
///
/// It lives in memory only, is valid for [ttl], and is redeemed once.
abstract class OneTimeAuthorization {
  const OneTimeAuthorization({required this.nonce, required this.issuedAt});

  /// How long a token stays valid after it was issued.
  static const Duration ttl = Duration(seconds: 60);

  /// 128 random bits, as hex.
  static String newNonce([Random? random]) {
    final source = random ?? Random.secure();
    return List.generate(
      16,
      (_) => source.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  final String nonce;
  final DateTime issuedAt;

  /// Whether the token is still within [ttl] at [now]. A token from the
  /// future (the clock moved back) is not fresh.
  bool isFreshAt(DateTime now) {
    final age = now.difference(issuedAt);
    return !age.isNegative && age < ttl;
  }
}

/// Holds the one outstanding token of type [T], in memory only.
///
/// Not auto-disposed: the token must survive the hand-over from the PIN
/// screen to the screen that acts on it.
abstract class OneTimeAuthorizationGate<T extends OneTimeAuthorization>
    extends Notifier<T?> {
  @override
  T? build() => null;

  /// Builds a token of type [T].
  T create(String nonce, DateTime issuedAt);

  /// Issues a new token and makes it the only valid one.
  T issue() {
    final token = create(
      OneTimeAuthorization.newNonce(),
      ref.read(clockProvider).now(),
    );
    state = token;
    return token;
  }

  /// Whether [presented] is the outstanding token and still fresh. Does not
  /// consume it.
  bool accepts(T? presented) {
    final outstanding = state;
    if (presented == null || outstanding == null) return false;
    if (presented.nonce != outstanding.nonce) return false;
    return outstanding.isFreshAt(ref.read(clockProvider).now());
  }

  /// Consumes [presented] when [accepts] holds. Returns whether it did.
  bool redeem(T? presented) {
    if (!accepts(presented)) return false;
    state = null;
    return true;
  }
}
