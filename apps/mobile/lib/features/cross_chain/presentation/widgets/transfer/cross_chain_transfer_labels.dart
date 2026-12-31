import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../domain/entities/cross_chain_network.dart';
import '../../../domain/entities/cross_chain_transfer.dart';

/// Name of [network] as cards and exchanges print it. Names of networks are
/// proper nouns: no language translates them.
String crossChainNetworkName(CrossChainNetwork network) => switch (network) {
  CrossChainNetwork.liquid => 'Liquid',
  CrossChainNetwork.ethereum => 'Ethereum',
  CrossChainNetwork.tron => 'TRON',
  CrossChainNetwork.bsc => 'BNB',
  CrossChainNetwork.solana => 'Solana',
  CrossChainNetwork.polygon => 'Polygon',
  CrossChainNetwork.arbitrum => 'Arbitrum',
  CrossChainNetwork.optimism => 'Optimism',
  CrossChainNetwork.avalanche => 'Avalanche',
  CrossChainNetwork.base => 'Base',
};

/// The coin on the other network and the network, as the lists name a
/// route: "USDC · Base".
String crossChainAssetName(CrossChainCoin coin, CrossChainNetwork network) =>
    '${coin.ticker} · ${crossChainNetworkName(network)}';

/// What the user sees of [phase].
String crossChainPhaseLabel(AppLocalizations t, CrossChainPhase phase) =>
    switch (phase) {
      CrossChainPhase.awaitingDeposit => t.cross_chain_phase_awaiting_deposit,
      CrossChainPhase.depositDetected => t.cross_chain_phase_deposit_detected,
      CrossChainPhase.processing => t.cross_chain_phase_processing,
      CrossChainPhase.sending => t.cross_chain_phase_sending,
      CrossChainPhase.completed => t.cross_chain_phase_completed,
      CrossChainPhase.refunding => t.cross_chain_phase_refunding,
      CrossChainPhase.refunded => t.cross_chain_phase_refunded,
      CrossChainPhase.expired => t.cross_chain_phase_expired,
      CrossChainPhase.needsAttention => t.cross_chain_phase_needs_attention,
      CrossChainPhase.failed => t.cross_chain_phase_failed,
    };

/// "Envio para Base (USDC)": the destination network and the coin on it.
String crossChainTransferLabel(
  AppLocalizations t,
  CrossChainTransfer transfer,
) => t.cross_chain_transfer_direction_send(
  crossChainNetworkName(transfer.network),
  transfer.coin.ticker,
);

/// The problem SideShift reports for [transfer], in the user's words.
String crossChainIssueText(AppLocalizations t, CrossChainTransfer transfer) =>
    sideshiftIssueText(
      t,
      transfer.issue,
      review: t.cross_chain_transfer_issue_review,
    );

/// The problem SideShift reports as [issue], in the user's words, for a
/// send or a swap.
///
/// SideShift's `issue` is free text in English, for example "amount over
/// max". It is never shown as it is: each known problem has its own text,
/// and any other one reads as [review].
String sideshiftIssueText(
  AppLocalizations t,
  String? issue, {
  required String review,
}) => switch (_issueOf(issue)) {
  _Issue.overMax => t.cross_chain_transfer_issue_over_max,
  _Issue.underMin => t.cross_chain_transfer_issue_under_min,
  _Issue.incorrectAmount => t.cross_chain_transfer_issue_incorrect_amount,
  _Issue.lateDeposit => t.cross_chain_transfer_issue_late_deposit,
  _Issue.multipleDeposits => t.cross_chain_transfer_issue_multiple_deposits,
  _Issue.coinUnavailable => t.cross_chain_transfer_issue_coin_unavailable,
  _Issue.rateDrift => t.cross_chain_transfer_issue_rate_drift,
  _Issue.refundRequired => t.cross_chain_transfer_issue_refund_required,
  _Issue.other => review,
};

/// Why SideShift returned a deposit, from the [issue] of its review, in the
/// user's words. Null when it gave none: a refund has a reason on the
/// screen only when the app knows it.
String? sideshiftRefundReason(AppLocalizations t, String? issue) {
  if (issue == null || issue.trim().isEmpty) return null;
  return switch (_issueOf(issue)) {
    _Issue.overMax => t.sideshift_refund_reason_over_max,
    _Issue.underMin => t.sideshift_refund_reason_under_min,
    _Issue.incorrectAmount => t.sideshift_refund_reason_incorrect_amount,
    _Issue.lateDeposit => t.sideshift_refund_reason_late_deposit,
    _Issue.multipleDeposits => t.sideshift_refund_reason_multiple_deposits,
    _Issue.coinUnavailable => t.sideshift_refund_reason_coin_unavailable,
    _Issue.rateDrift => t.sideshift_refund_reason_rate_drift,
    _Issue.refundRequired || _Issue.other => t.sideshift_refund_reason_review,
  };
}

/// [note] about a refund, followed by its reason when SideShift gave one.
String sideshiftRefundNote(AppLocalizations t, String note, String? issue) =>
    [note, ?sideshiftRefundReason(t, issue)].join(' ');

/// The problems of SideShift the app has words for.
enum _Issue {
  overMax,
  underMin,
  incorrectAmount,
  lateDeposit,
  multipleDeposits,
  coinUnavailable,
  rateDrift,
  refundRequired,
  other,
}

_Issue _issueOf(String? issue) {
  final words = (issue ?? '').toLowerCase().replaceAll(RegExp('[^a-z]+'), ' ');
  bool has(String phrase) => words.contains(phrase);
  if (has('over max') || has('above max')) return _Issue.overMax;
  if (has('under min') || has('below min')) return _Issue.underMin;
  if (has('incorrect amount')) return _Issue.incorrectAmount;
  if (has('expired')) return _Issue.lateDeposit;
  if (has('too many deposits') || has('multiple')) {
    return _Issue.multipleDeposits;
  }
  if (has('unavailable')) return _Issue.coinUnavailable;
  if (has('drift')) return _Issue.rateDrift;
  if (has('refund')) return _Issue.refundRequired;
  return _Issue.other;
}

/// The time left until an expiry, at the precision that matters: days and
/// hours, hours and minutes, or minutes and seconds.
String crossChainTimeLeft(AppLocalizations t, Duration left) {
  final clamped = left.isNegative ? Duration.zero : left;
  if (clamped.inDays > 0) {
    return t.cross_chain_countdown_days(clamped.inDays, clamped.inHours % 24);
  }
  if (clamped.inHours > 0) {
    return t.cross_chain_countdown_hours(
      clamped.inHours,
      clamped.inMinutes % 60,
    );
  }
  return t.cross_chain_countdown_minutes(
    clamped.inMinutes,
    clamped.inSeconds % 60,
  );
}
