import 'dart:math' as math;

import 'package:mooze_mobile/shared/entities/asset.dart';

import 'cross_chain_transfer.dart';

/// What a SideShift swap gives and gets: BTC on Bitcoin against USDt or
/// DePix on Liquid, both ways. Both sides are wallets of the user: the core
/// settles to and refunds to the wallet's own addresses.
///
/// BTC against L-BTC stays on the SideSwap peg; the Liquid assets among
/// themselves stay on the SideSwap market.
class SideshiftSwapPair {
  const SideshiftSwapPair._(this.from, this.to);

  final Asset from;
  final Asset to;

  /// The pairs the app offers.
  static const all = [
    SideshiftSwapPair._(Asset.btc, Asset.usdt),
    SideshiftSwapPair._(Asset.btc, Asset.depix),
    SideshiftSwapPair._(Asset.usdt, Asset.btc),
    SideshiftSwapPair._(Asset.depix, Asset.btc),
  ];

  /// The pair of [from] and [to], if the app offers it through SideShift.
  static SideshiftSwapPair? of(Asset from, Asset to) {
    for (final pair in all) {
      if (pair.from == from && pair.to == to) return pair;
    }
    return null;
  }

  /// The deposit leaves the Bitcoin wallet.
  bool get depositsBitcoin => from == Asset.btc;

  @override
  bool operator ==(Object other) =>
      other is SideshiftSwapPair && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  String toString() => 'SideshiftSwapPair(${from.name} -> ${to.name})';
}

/// Limits of a pair, in base units of the asset given (8 decimals).
class SideshiftSwapLimits {
  const SideshiftSwapLimits({
    required this.minUnits,
    required this.maxUnits,
    required this.rate,
  });

  final int minUnits;
  final int maxUnits;

  /// Units received per unit given, as SideShift prints it.
  final String rate;
}

/// A fixed-rate quote of a swap, valid until [expiresAt]. Base units of 8
/// decimals for both assets.
class SideshiftSwapQuote {
  const SideshiftSwapQuote({
    required this.quoteId,
    required this.pair,
    required this.depositUnits,
    required this.settleUnits,
    required this.rate,
    required this.expiresAt,
    required this.networkFeeSat,
    this.assetFeeUnits,
    this.feeRateSatPerVByte,
  });

  final String quoteId;
  final SideshiftSwapPair pair;

  /// What the wallet gives.
  final int depositUnits;

  /// What arrives, every SideShift fee taken.
  final int settleUnits;
  final String rate;
  final DateTime expiresAt;

  /// Network fee of the deposit: sats of BTC for a Bitcoin deposit, of
  /// L-BTC for a Liquid one. 0 when SideSwap pays it ([assetFeeUnits]).
  final int networkFeeSat;

  /// Fee of a PayJoin deposit in the asset given, for a Liquid wallet
  /// without L-BTC. Null otherwise.
  final int? assetFeeUnits;

  /// Rate of a Bitcoin deposit, sat/vB. It goes back with the order.
  final int? feeRateSatPerVByte;

  /// The deposit's fee is paid in the asset given, through a PayJoin.
  bool get paysFeeInAsset => assetFeeUnits != null;

  /// What leaves the wallet in the asset given: the deposit, and the
  /// PayJoin fee when there is one.
  int get debitUnits => depositUnits + (assetFeeUnits ?? 0);
}

/// What the user confirmed: the quote, and the highest fees accepted.
class SideshiftSwapOrder {
  const SideshiftSwapOrder({
    required this.quote,
    required this.maxNetworkFeeSat,
    required this.maxAssetFeeUnits,
  });

  /// The order of [quote], with the fee margins of [feeMarginPercent].
  factory SideshiftSwapOrder.of(SideshiftSwapQuote quote) => SideshiftSwapOrder(
    quote: quote,
    maxNetworkFeeSat: maxFeeFor(quote.networkFeeSat),
    maxAssetFeeUnits: switch (quote.assetFeeUnits) {
      final fee? => maxFeeFor(fee),
      null => 0,
    },
  );

  /// Extra fee, as a share of the estimate, that the deposit still
  /// accepts. The estimate pays the wallet's own address at quote time; the
  /// deposit pays SideShift's address and may use other coins.
  static const int feeMarginPercent = 50;

  /// Smallest extra fee accepted, in base units, for a small estimate.
  static const int minFeeMargin = 50;

  /// Highest fee a deposit estimated at [estimate] may pay. The core signs
  /// nothing above it (`fee_limit_exceeded`).
  static int maxFeeFor(int estimate) =>
      estimate + math.max(estimate * feeMarginPercent ~/ 100, minFeeMargin);

  final SideshiftSwapQuote quote;
  final int maxNetworkFeeSat;

  /// 0 when the quote had no PayJoin fee: the core then refuses one.
  final int maxAssetFeeUnits;
}

/// One swap, as the core stores and tracks it.
///
/// [depositAmount] and [settleAmount] are decimal strings of SideShift,
/// shown as they come; [depositUnits] is what the wallet paid, 8 decimals.
class SideshiftSwapTransfer {
  const SideshiftSwapTransfer({
    required this.id,
    required this.pair,
    required this.phase,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.settleAddress,
    this.expiresAt,
    this.depositAddress,
    this.depositAmount,
    this.settleAmount,
    this.rate,
    this.depositUnits,
    this.refundAddress,
    this.fundingTxid,
    this.depositHash,
    this.settleHash,
    this.issue,
    this.isTerminal = false,
  });

  /// Mooze id of the shift. Never the SideShift id, which must not be shown.
  final String id;
  final SideshiftSwapPair pair;
  final CrossChainPhase phase;

  /// Raw backend status, for support.
  final String status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? expiresAt;

  /// SideShift's deposit address, paid from the wallet of departure.
  final String? depositAddress;
  final String? depositAmount;
  final String? settleAmount;
  final String? rate;

  /// What the wallet paid, base units of the asset given.
  final int? depositUnits;

  /// The wallet's own address on the chain of arrival.
  final String settleAddress;

  /// The wallet's own address where SideShift returns a refund.
  final String? refundAddress;

  /// Transaction that paid the deposit.
  final String? fundingTxid;
  final String? depositHash;

  /// Settlement or refund transaction.
  final String? settleHash;

  /// Problem SideShift reports, for example "incorrect amount".
  final String? issue;
  final bool isTerminal;
}

/// What a confirmed swap did.
class SideshiftSwapResult {
  const SideshiftSwapResult({
    required this.transfer,
    required this.txid,
    required this.outcomeUnknown,
    required this.networkFeeSat,
    this.assetFeeUnits,
  });

  final SideshiftSwapTransfer transfer;

  /// The deposit transaction.
  final String? txid;

  /// The deposit broadcast got no answer that settles it: it may be on the
  /// network. It is followed as paid and must never be sent again.
  final bool outcomeUnknown;
  final int networkFeeSat;
  final int? assetFeeUnits;
}
