import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../domain/entities/cross_chain_address_issue.dart';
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
  CrossChainNetwork.ton => 'TON',
  CrossChainNetwork.base => 'Base',
  CrossChainNetwork.stellar => 'Stellar',
};

/// The coin on the other network and the network, as the lists name a
/// route: "USDC · Base".
String crossChainAssetName(CrossChainCoin coin, CrossChainNetwork network) =>
    '${coin.ticker} · ${crossChainNetworkName(network)}';

/// True on the networks where a deposit or a refund to a shared address
/// (an exchange) needs a memo: TON and Stellar. Without it the funds may
/// be lost.
bool crossChainNetworkUsesMemo(CrossChainNetwork network) =>
    network == CrossChainNetwork.ton || network == CrossChainNetwork.stellar;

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

/// "Envio para Base (USDC)" or "Recebimento de Solana (USDT)": the other
/// network and the coin on it.
String crossChainDirectionLabel(
  AppLocalizations t,
  CrossChainTransfer transfer,
) {
  final network = crossChainNetworkName(transfer.network);
  final coin = transfer.coin.ticker;
  return switch (transfer.direction) {
    CrossChainDirection.send => t.cross_chain_transfer_direction_send(
      network,
      coin,
    ),
    CrossChainDirection.receive => t.cross_chain_transfer_direction_receive(
      network,
      coin,
    ),
  };
}

/// Why a refund address cannot be used on [network], in the user's words.
String crossChainRefundIssueText(
  AppLocalizations t,
  CrossChainAddressIssue issue,
  CrossChainNetwork network,
) {
  final name = crossChainNetworkName(network);
  return switch (issue) {
    CrossChainAddressIssue.empty => t.cross_chain_transfer_refund_issue_empty,
    CrossChainAddressIssue.whitespace =>
      t.cross_chain_transfer_refund_issue_whitespace,
    CrossChainAddressIssue.otherNetwork =>
      t.cross_chain_transfer_refund_issue_other_network(name),
    CrossChainAddressIssue.malformed =>
      t.cross_chain_transfer_refund_issue_malformed(name),
    CrossChainAddressIssue.liquid => t.cross_chain_transfer_refund_issue_liquid(
      name,
    ),
  };
}

/// The problem SideShift reports for [transfer], in the user's words.
///
/// SideShift's `issue` is free text in English, for example "amount over
/// max". It is never shown as it is: each known problem has its own text,
/// and any other one reads as a review.
String crossChainIssueText(AppLocalizations t, CrossChainTransfer transfer) {
  if (transfer.needsRefundAddress) {
    return t.cross_chain_transfer_issue_refund_required;
  }
  final words = (transfer.issue ?? '').toLowerCase().replaceAll(
    RegExp('[^a-z]+'),
    ' ',
  );
  bool has(String phrase) => words.contains(phrase);
  if (has('over max') || has('above max')) {
    return t.cross_chain_transfer_issue_over_max;
  }
  if (has('under min') || has('below min')) {
    return t.cross_chain_transfer_issue_under_min;
  }
  if (has('incorrect amount')) {
    return t.cross_chain_transfer_issue_incorrect_amount;
  }
  if (has('expired')) return t.cross_chain_transfer_issue_late_deposit;
  if (has('too many deposits') || has('multiple')) {
    return t.cross_chain_transfer_issue_multiple_deposits;
  }
  if (has('unavailable')) return t.cross_chain_transfer_issue_coin_unavailable;
  if (has('drift')) return t.cross_chain_transfer_issue_rate_drift;
  if (has('refund')) return t.cross_chain_transfer_issue_refund_required;
  return t.cross_chain_transfer_issue_review;
}

/// The time left until an expiry, at the precision that matters: days and
/// hours, hours and minutes, or minutes and seconds.
String crossChainTimeLeft(AppLocalizations t, Duration left) {
  final clamped = left.isNegative ? Duration.zero : left;
  if (clamped.inDays > 0) {
    return t.cross_chain_receive_countdown_days(
      clamped.inDays,
      clamped.inHours % 24,
    );
  }
  if (clamped.inHours > 0) {
    return t.cross_chain_receive_countdown_hours(
      clamped.inHours,
      clamped.inMinutes % 60,
    );
  }
  return t.cross_chain_receive_countdown_minutes(
    clamped.inMinutes,
    clamped.inSeconds % 60,
  );
}
