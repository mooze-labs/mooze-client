/// Why the core refused a PayJoin, the send of USDT or DePix whose network
/// fee SideSwap pays for a fee in the asset. Nothing was signed.
enum PayjoinRefusal {
  /// The asset balance does not cover the amount and SideSwap's fee.
  insufficientAsset,

  /// SideSwap takes no fee in this asset, or not on this network.
  assetNotOffered,

  /// SideSwap's fee is above the most the wallet pays for one send.
  feeAboveCap,

  /// SideSwap's order expired before the send was built.
  orderExpired,

  /// Any other reason: an order or a signature that fails the wallet's
  /// checks.
  other;

  /// The refusal of the core's reason [code], as it ends the message:
  /// `payjoin refused: <code>`.
  static PayjoinRefusal fromCode(String code) => switch (code) {
    'insufficient_asset' => insufficientAsset,
    'asset_not_offered' => assetNotOffered,
    'fee_above_cap' => feeAboveCap,
    'order_expired' => orderExpired,
    _ => other,
  };
}
