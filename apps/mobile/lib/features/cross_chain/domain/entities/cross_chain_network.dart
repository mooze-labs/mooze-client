/// A stablecoin on the other side of a transfer. The wallet itself always
/// holds USDT on Liquid: sending USDC converts USDT-Liquid into USDC on the
/// chosen network, and USDC received from another network arrives as
/// USDT-Liquid.
enum CrossChainCoin {
  usdt,
  usdc;

  /// Ticker shown to the user.
  String get ticker => switch (this) {
    usdt => 'USDT',
    usdc => 'USDC',
  };
}

/// A network on which SideShift moves a stablecoin to or from the Liquid
/// wallet.
///
/// The wallet itself stays on Liquid: the other networks exist only as the
/// destination of a send or the origin of a receive.
enum CrossChainNetwork {
  liquid,
  ethereum,
  tron,
  bsc,
  solana,
  polygon,
  arbitrum,
  optimism,
  avalanche,
  ton,
  base,
  stellar,
}

/// A route the app offers: a stablecoin on a network, with what the screens
/// show about it.
class CrossChainNetworkInfo {
  const CrossChainNetworkInfo({
    required this.network,
    required this.displayName,
    this.coin = CrossChainCoin.usdt,
    this.tokenStandard,
    this.needsMemo = false,
  });

  final CrossChainNetwork network;

  /// The coin on [network]: USDT or USDC.
  final CrossChainCoin coin;

  /// Name of the network, for example "TRON".
  final String displayName;

  /// Token standard that cards and exchanges print, for example "TRC-20".
  final String? tokenStandard;

  /// True when a transfer on this network needs a memo (TON, Stellar).
  final bool needsMemo;

  @override
  bool operator ==(Object other) =>
      other is CrossChainNetworkInfo &&
      other.network == network &&
      other.coin == coin &&
      other.displayName == displayName &&
      other.tokenStandard == tokenStandard &&
      other.needsMemo == needsMemo;

  @override
  int get hashCode =>
      Object.hash(network, coin, displayName, tokenStandard, needsMemo);
}
