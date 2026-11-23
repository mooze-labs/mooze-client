import 'package:mooze_mobile/shared/authorization/one_time_authorization.dart';

/// Proof that the user confirmed the wallet deletion with the PIN in the
/// current flow.
///
/// The delete screen issues one after a forced PIN check and hands it to the
/// deleting screen, which redeems it once before it deletes. A route opened
/// any other way, such as a crafted deep link, carries no valid token and
/// deletes nothing.
///
/// The one other issuer is the question about a wallet left by an earlier
/// installation (`PreviousWalletScreen`): while it is pending, a typed
/// confirmation word stands for the PIN, which the user may no longer know.
final class DeleteAuthorization extends OneTimeAuthorization {
  const DeleteAuthorization({required super.nonce, required super.issuedAt});
}
