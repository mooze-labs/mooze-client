import 'dart:math';

/// Proof that the user confirmed the wallet deletion with the PIN in the
/// current flow.
///
/// The delete screen issues one after a forced PIN check and hands it to the
/// deleting screen, which redeems it once before it deletes. A route opened
/// any other way, such as a crafted deep link, carries no valid token and
/// deletes nothing.
final class DeleteAuthorization {
  const DeleteAuthorization({required this.nonce, required this.issuedAt});

  /// A token with a 128-bit random nonce.
  factory DeleteAuthorization.issue(DateTime now, {Random? random}) {
    final source = random ?? Random.secure();
    final nonce = List.generate(
      16,
      (_) => source.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return DeleteAuthorization(nonce: nonce, issuedAt: now);
  }

  /// How long a token stays valid after it was issued.
  static const Duration ttl = Duration(seconds: 60);

  final String nonce;
  final DateTime issuedAt;

  /// Whether the token is still within [ttl] at [now]. A token from the
  /// future (the clock moved back) is not fresh.
  bool isFreshAt(DateTime now) {
    final age = now.difference(issuedAt);
    return !age.isNegative && age < ttl;
  }
}
