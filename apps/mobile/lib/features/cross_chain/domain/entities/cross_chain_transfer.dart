import 'cross_chain_network.dart';

/// What the user sees of a transfer.
enum CrossChainPhase {
  /// "Aguardando depósito".
  awaitingDeposit,

  /// "Depósito detectado".
  depositDetected,

  /// "Processando conversão".
  processing,

  /// "Enviando para o destino": sent, not yet confirmed there.
  sending,

  /// "Concluído": confirmed on the destination network. Never earlier.
  completed,

  /// "Reembolso em andamento".
  refunding,

  /// "Reembolsado".
  refunded,

  /// "Expirado": ended without a deposit.
  expired,

  /// "Requer atenção": review, several deposits, a late deposit or a state
  /// the app does not know.
  needsAttention,

  /// Refused before SideShift created anything. No funds moved.
  failed;

  /// True when the user has nothing left to wait for.
  bool get isTerminal => switch (this) {
    completed || refunded || expired || failed => true,
    _ => false,
  };

  /// True while it still moves towards the payout.
  bool get isRunning => switch (this) {
    awaitingDeposit || depositDetected || processing || sending => true,
    _ => false,
  };
}

/// One send of USDT-Liquid to another network, as the core stores and
/// tracks it. The app sends only: USDT is received on Liquid.
///
/// Amounts in [amountUnits] are USDT-Liquid base units (8 decimals). The
/// decimal strings ([depositAmount], [settleAmount], [depositMin],
/// [depositMax], [networkFee]) come from SideShift and are shown as they are.
class CrossChainTransfer {
  const CrossChainTransfer({
    required this.id,
    required this.network,
    required this.phase,
    required this.status,
    required this.fixedRate,
    required this.createdAt,
    required this.updatedAt,
    required this.counterpartyAddress,
    this.coin = CrossChainCoin.usdt,
    this.expiresAt,
    this.depositAddress,
    this.depositMin,
    this.depositMax,
    this.depositAmount,
    this.settleAmount,
    this.rate,
    this.networkFee,
    this.amountUnits,
    this.refundAddress,
    this.fundingTxid,
    this.depositHash,
    this.settleHash,
    this.issue,
    this.isTerminal = false,
  });

  /// Mooze id of the shift. Never the SideShift id, which must not be shown.
  final String id;

  /// The destination network.
  final CrossChainNetwork network;

  /// The coin on [network]. The Liquid side is always USDT.
  final CrossChainCoin coin;
  final CrossChainPhase phase;

  /// Raw backend status, for support.
  final String status;
  final bool fixedRate;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? expiresAt;

  /// SideShift's Liquid deposit address, paid from the wallet.
  final String? depositAddress;

  final String? depositMin;
  final String? depositMax;
  final String? depositAmount;
  final String? settleAmount;
  final String? rate;
  final String? networkFee;

  /// USDT paid from the wallet.
  final int? amountUnits;

  /// The external destination.
  final String counterpartyAddress;

  /// The wallet's own Liquid address, where SideShift returns a refund.
  final String? refundAddress;

  /// Liquid transaction that funded a send.
  final String? fundingTxid;
  final String? depositHash;

  /// Settlement or refund transaction.
  final String? settleHash;

  /// Problem SideShift reports, for example "incorrect amount".
  final String? issue;
  final bool isTerminal;
}
