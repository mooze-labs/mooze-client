import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/cross_chain_error_text.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

/// The copy of a failed swap through SideShift, in the user's language.
///
/// The texts of the cross-chain send speak of USDT and of the Liquid
/// wallet; a swap may give BTC from the Bitcoin wallet, so those few have
/// their own words. The rest is shared.
String sideshiftSwapErrorText(AppLocalizations t, CrossChainFailure failure) {
  return switch (failure.code) {
    CrossChainErrorCode.insufficientFunds => t.swap_insufficient_balance,
    CrossChainErrorCode.feeLimitExceeded => t.swap_sideshift_error_fee_limit,
    CrossChainErrorCode.notConnected => t.swap_sideshift_error_not_connected,
    CrossChainErrorCode.outcomeUnknown => t.swap_sideshift_unknown_body,
    // The shared copy writes a limit in USDT; a swap may give BTC or DePix.
    CrossChainErrorCode.belowMinimum || CrossChainErrorCode.aboveMaximum =>
      crossChainErrorCodeText(t, failure.code),
    _ => crossChainErrorText(t, failure),
  };
}
