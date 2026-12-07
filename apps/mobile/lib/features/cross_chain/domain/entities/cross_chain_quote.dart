import 'cross_chain_network.dart';
import 'cross_chain_transfer.dart';

/// Limits and rate of a pair, in decimal units of the deposited coin.
class CrossChainPairLimits {
  const CrossChainPairLimits({
    required this.min,
    required this.max,
    required this.rate,
  });

  final String min;
  final String max;
  final String rate;
}

/// A fixed-rate quote for a send from Liquid to [network].
class CrossChainQuote {
  const CrossChainQuote({
    required this.quoteId,
    required this.network,
    required this.depositUnits,
    required this.settleAmount,
    required this.rate,
    required this.expiresAt,
    required this.feeEstimateSat,
    this.coin = CrossChainCoin.usdt,
    this.missingFeeSat,
  });

  final String quoteId;
  final CrossChainNetwork network;

  /// The coin that arrives on [network].
  final CrossChainCoin coin;

  /// USDT-Liquid base units the wallet pays (8 decimals).
  final int depositUnits;

  /// Decimal amount of [coin] that arrives on [network].
  final String settleAmount;
  final String rate;
  final DateTime expiresAt;

  /// Estimated L-BTC fee of the Liquid send, in sats. With
  /// [missingFeeSat], the L-BTC that is missing: a lower bound of the fee.
  final int feeEstimateSat;

  /// L-BTC the wallet lacks to pay the fee, in sats. The quote then shows
  /// what would arrive, but it cannot be sent.
  final int? missingFeeSat;

  /// The wallet cannot pay the Liquid fee of this quote.
  bool get lacksFee => missingFeeSat != null;
}

/// What the user confirmed for a send. The core signs nothing else.
class CrossChainSendRequest {
  const CrossChainSendRequest({
    required this.quoteId,
    required this.network,
    required this.destination,
    required this.depositUnits,
    required this.maxFeeSat,
    this.coin = CrossChainCoin.usdt,
    this.destinationMemo,
  });

  final String quoteId;
  final CrossChainNetwork network;

  /// The coin that arrives on [network].
  final CrossChainCoin coin;

  /// The destination address exactly as the user confirmed it.
  final String destination;
  final String? destinationMemo;
  final int depositUnits;

  /// Highest L-BTC fee the user accepted, in sats.
  final int maxFeeSat;
}

/// Result of a funded send.
class CrossChainSendResult {
  const CrossChainSendResult({
    required this.transfer,
    this.txid,
    this.outcomeUnknown = false,
  });

  final CrossChainTransfer transfer;

  /// Liquid transaction that funds the shift.
  final String? txid;

  /// The broadcast may or may not have reached the network. Never send the
  /// same transfer again: the operation journal settles it.
  final bool outcomeUnknown;
}
