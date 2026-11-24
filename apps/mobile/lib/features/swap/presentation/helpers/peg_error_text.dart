import 'package:intl/intl.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg_error.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

/// The copy of a failed peg, in the user's language.
///
/// It reads the variant only: the details of the core, SideSwap or the
/// wallet stay in the logs. A failure with no copy of its own, and a
/// problem with the connection to SideSwap, read as the generic text.
String pegErrorText(AppLocalizations t, PegError error) {
  return switch (error) {
    PegBelowMinimum(:final minimumSat) => t.swap_min_value_sats(
      NumberFormat('#,##0', t.localeName).format(minimumSat),
    ),
    PegInsufficientFunds() => t.swap_insufficient_balance,
    PegProviderRejected() => t.peg_error_provider_rejected,
    PegFeeUnavailable() => t.wallet_send_review_fee_unavailable,
    PegWalletBusy() => t.peg_error_wallet_busy,
    PegUnknownOutcome() => t.peg_unknown_body,
    PegInvalidPayoutAddress() => t.wallet_send_error_address_invalid,
    PegAddressMismatch() => t.peg_address_mismatch_body,
    PegOrderNotFound() ||
    PegTransportFailure() ||
    PegWalletFailure() ||
    PegCoreFailure() => t.peg_error_generic,
  };
}
