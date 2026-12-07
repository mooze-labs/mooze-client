import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';

import '../../domain/entities/cross_chain_network.dart';

// The network logos and the USDC coin come from Web3 Icons (MIT); the
// notice ships with them in assets/icons/asset/LICENSE-web3icons.txt.

const _assets = 'assets/icons/asset';

/// The logo of [network], a full-bleed square meant to be shown in a circle.
String crossChainNetworkIconPath(CrossChainNetwork network) =>
    switch (network) {
      CrossChainNetwork.liquid => Asset.lbtc.iconPath,
      CrossChainNetwork.ethereum => '$_assets/network_ethereum.svg',
      CrossChainNetwork.tron => '$_assets/network_tron.svg',
      CrossChainNetwork.bsc => '$_assets/network_bsc.svg',
      CrossChainNetwork.solana => '$_assets/network_solana.svg',
      CrossChainNetwork.polygon => '$_assets/network_polygon.svg',
      CrossChainNetwork.arbitrum => '$_assets/network_arbitrum.svg',
      CrossChainNetwork.optimism => '$_assets/network_optimism.svg',
      CrossChainNetwork.avalanche => '$_assets/network_avalanche.svg',
      CrossChainNetwork.ton => '$_assets/network_ton.svg',
      CrossChainNetwork.base => '$_assets/network_base.svg',
      CrossChainNetwork.stellar => '$_assets/network_stellar.svg',
    };

/// The coin artwork of [coin]: the wallet's own USDT, or the USDC coin.
String crossChainCoinIconPath(CrossChainCoin coin) => switch (coin) {
  CrossChainCoin.usdt => Asset.usdt.iconPath,
  CrossChainCoin.usdc => '$_assets/usdc.svg',
};

/// The logo of [network] in a circle, at [size]. A hairline ring keeps the
/// edge of the dark logos (Ethereum, Stellar) on a dark screen. Decorative:
/// the name of the network always stands next to it.
class CrossChainNetworkIcon extends StatelessWidget {
  const CrossChainNetworkIcon({
    super.key,
    required this.network,
    this.size = 32,
  });

  final CrossChainNetwork network;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        foregroundDecoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: AppSurfaces.hairline(context)),
        ),
        child: ClipOval(
          child: SvgPicture.asset(
            crossChainNetworkIconPath(network),
            width: size,
            height: size,
            fit: BoxFit.cover,
          ),
        ),
      ),
    );
  }
}
