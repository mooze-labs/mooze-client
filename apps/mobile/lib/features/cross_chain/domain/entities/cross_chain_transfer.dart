import 'cross_chain_network.dart';

/// Direction of a transfer, seen from the wallet.
enum CrossChainDirection {
  /// USDT leaves the wallet on Liquid and arrives on another network.
  send,

  /// USDT comes from another network and arrives in the wallet on Liquid.
  receive,
}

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

  /// "Requer atenção": review, several deposits, a refund without an
  /// address, a late deposit or a state the app does not know.
  needsAttention,

  /// Refused before SideShift created anything. No funds moved.
  failed;

  /// True when the user has nothing left to wait for.
  bool get isTerminal => switch (this) {
    completed || refunded || expired || failed => true,
    _ => false,
  };
}

/// One cross-chain transfer, as the core stores and tracks it.
///
/// Amounts in [amountUnits] are USDT-Liquid base units (8 decimals). The
/// decimal strings ([depositAmount], [settleAmount], [depositMin],
/// [depositMax], [networkFee]) come from SideShift and are shown as they are.
class CrossChainTransfer {
  const CrossChainTransfer({
    required this.id,
    required this.direction,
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
    this.depositMemo,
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
    this.needsRefundAddress = false,
    this.isTerminal = false,
  });

  /// Mooze id of the shift. Never the SideShift id, which must not be shown.
  final String id;
  final CrossChainDirection direction;

  /// The other network: destination of a send, origin of a receive.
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

  /// Send: SideShift's Liquid deposit address. Receive: the address on
  /// [network] the sender pays.
  final String? depositAddress;

  /// Memo the deposit must carry, when present.
  final String? depositMemo;
  final String? depositMin;
  final String? depositMax;
  final String? depositAmount;
  final String? settleAmount;
  final String? rate;
  final String? networkFee;

  /// Send: USDT paid from the wallet. Receive: USDT settled, once known.
  final int? amountUnits;

  /// Send: the external destination. Receive: the wallet's own Liquid
  /// address.
  final String counterpartyAddress;
  final String? refundAddress;

  /// Liquid transaction that funded a send.
  final String? fundingTxid;
  final String? depositHash;

  /// Settlement or refund transaction.
  final String? settleHash;

  /// Problem SideShift reports, for example "incorrect amount".
  final String? issue;

  /// SideShift waits for a refund address before it can refund.
  final bool needsRefundAddress;
  final bool isTerminal;
}
