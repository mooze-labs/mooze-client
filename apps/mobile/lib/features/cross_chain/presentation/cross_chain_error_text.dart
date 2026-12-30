import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../domain/entities/cross_chain_failure.dart';
import 'widgets/send/cross_chain_send_format.dart';

/// The copy of a failed cross-chain operation, in the user's language.
///
/// It reads the code and the numbers that come with it. The text of the
/// core, the backend or SideShift stays in [CrossChainFailure.rawMessage],
/// for the logs: it can hold addresses and is never shown.
///
/// A limit is written in USDT, what every send pays with.
String crossChainErrorText(AppLocalizations t, CrossChainFailure failure) {
  final limit = failure.limitUnits;
  final maxOpen = failure.maxOpen;
  final wait = failure.retryAfter;
  return switch (failure.code) {
    CrossChainErrorCode.belowMinimum when limit != null =>
      t.cross_chain_send_amount_below_min(formatUsdtUnits(t, limit)),
    CrossChainErrorCode.aboveMaximum when limit != null =>
      t.cross_chain_send_amount_above_max(formatUsdtUnits(t, limit)),
    CrossChainErrorCode.tooManyOpenShifts
        when maxOpen != null && wait != null =>
      t.cross_chain_error_too_many_open_shifts_wait(
        '$maxOpen',
        // Whole minutes, never "0 min".
        '${(wait.inSeconds / 60).ceil().clamp(1, 60)}',
      ),
    final code => crossChainErrorCodeText(t, code),
  };
}

/// The copy of [code], without numbers.
///
/// [CrossChainErrorCode.outcomeUnknown] says that nothing was paid and that
/// the user should not try again right away.
String crossChainErrorCodeText(AppLocalizations t, CrossChainErrorCode code) {
  return switch (code) {
    CrossChainErrorCode.invalidAddress => t.cross_chain_error_invalid_address,
    CrossChainErrorCode.pairNotAllowed => t.cross_chain_error_pair_not_allowed,
    CrossChainErrorCode.invalidInput => t.cross_chain_error_invalid_input,
    CrossChainErrorCode.accountBlocked => t.cross_chain_error_account_blocked,
    CrossChainErrorCode.regionBlocked => t.cross_chain_error_region_blocked,
    CrossChainErrorCode.notFound => t.cross_chain_error_not_found,
    CrossChainErrorCode.belowMinimum => t.cross_chain_error_below_min,
    CrossChainErrorCode.aboveMaximum => t.cross_chain_error_above_max,
    CrossChainErrorCode.quoteUsed => t.cross_chain_error_quote_used,
    CrossChainErrorCode.creationInProgress =>
      t.cross_chain_error_creation_in_progress,
    CrossChainErrorCode.pairUnavailable => t.cross_chain_error_pair_unavailable,
    CrossChainErrorCode.temporarilyUnavailable =>
      t.cross_chain_error_temporarily_unavailable,
    CrossChainErrorCode.providerRejected =>
      t.cross_chain_error_provider_rejected,
    CrossChainErrorCode.tooManyOpenShifts =>
      t.cross_chain_error_too_many_open_shifts,
    CrossChainErrorCode.rateLimited => t.cross_chain_error_rate_limited,
    CrossChainErrorCode.notConfigured => t.cross_chain_error_not_configured,
    CrossChainErrorCode.unavailable => t.cross_chain_error_unavailable,
    CrossChainErrorCode.outcomeUnknown => t.cross_chain_error_outcome_unknown,
    CrossChainErrorCode.session => t.cross_chain_error_session,
    CrossChainErrorCode.network => t.cross_chain_error_network,
    CrossChainErrorCode.timeout => t.cross_chain_error_timeout,
    CrossChainErrorCode.shiftMismatch => t.cross_chain_error_shift_mismatch,
    CrossChainErrorCode.quoteExpired => t.cross_chain_error_quote_expired,
    CrossChainErrorCode.feeLimitExceeded =>
      t.cross_chain_error_fee_limit_exceeded,
    CrossChainErrorCode.insufficientFunds =>
      t.cross_chain_error_insufficient_funds,
    CrossChainErrorCode.operationPending =>
      t.cross_chain_error_operation_pending,
    CrossChainErrorCode.notAvailable => t.cross_chain_error_not_available,
    CrossChainErrorCode.notConnected => t.cross_chain_error_not_connected,
    CrossChainErrorCode.unexpected => t.cross_chain_error_unexpected,
  };
}
