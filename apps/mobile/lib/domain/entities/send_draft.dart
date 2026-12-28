import 'chain.dart';

/// A send built for review. The core keeps the unsigned transaction, and
/// confirming [draftId] signs that transaction and no other.
class SendDraft {
  const SendDraft({
    required this.draftId,
    required this.chain,
    required this.destination,
    required this.assetId,
    required this.amountSat,
    required this.feeSat,
    required this.drain,
    required this.inputs,
    required this.expiresAt,
    this.feeAssetId,
    this.assetFeeSat,
  });

  final String draftId;
  final ChainId chain;
  final String destination;

  /// The Liquid asset sent; `null` on Bitcoin.
  final String? assetId;

  /// What reaches the destination, read from the built transaction. For a
  /// drain it is fixed at review: a later deposit is not swept.
  final BigInt amountSat;

  /// Network fee, in L-BTC on Liquid. For a PayJoin, SideSwap's L-BTC pays
  /// it, not the wallet: see [assetFeeSat].
  final BigInt feeSat;

  final bool drain;

  /// The coins it spends, as `txid:vout`.
  final List<String> inputs;

  /// After this the draft can no longer be confirmed.
  final DateTime expiresAt;

  /// The asset a PayJoin fee is paid in (the sent asset); `null` when the
  /// wallet pays [feeSat] in L-BTC.
  final String? feeAssetId;

  /// SideSwap's fee for a PayJoin, in base units of [feeAssetId].
  final BigInt? assetFeeSat;

  /// True for a send whose network fee SideSwap pays, for [assetFeeSat] in
  /// the sent asset.
  bool get isPayjoin => assetFeeSat != null;
}
