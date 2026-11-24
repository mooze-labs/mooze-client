import 'package:mooze_mobile/features/wallet/domain/errors.dart';

/// The [WalletError] of a send whose build failed for lack of balance, or
/// null for any other failure.
///
/// The bridge passes no tag for a short balance, so its text is read here,
/// once, and the screens read the type. mooze-core words a short L-BTC
/// balance as `insufficient L-BTC for fees: missing N sats`
/// (`Error::InsufficientFeeAsset`, pinned by a test of the core); the
/// wallets say "insufficient", "not enough funds" or "cannot pay".
WalletError? insufficientBalanceError(String message) {
  final lower = message.toLowerCase();
  if (lower.contains('insufficient l-btc')) {
    return WalletError(WalletErrorType.insufficientFeeAsset, message);
  }
  if (lower.contains('insufficient') ||
      lower.contains('insuficient') ||
      lower.contains('not enough funds') ||
      lower.contains('cannot pay')) {
    return WalletError(WalletErrorType.insufficientFunds, message);
  }
  return null;
}
