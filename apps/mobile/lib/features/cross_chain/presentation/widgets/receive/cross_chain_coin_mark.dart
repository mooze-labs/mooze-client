import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_network.dart';
import '../cross_chain_icons.dart';

/// The coin of a stablecoin on the other network, at [size]: the wallet's
/// own USDT artwork, or the USDC coin. Decorative: the ticker always stands
/// next to it.
class CrossChainCoinMark extends StatelessWidget {
  const CrossChainCoinMark({super.key, required this.coin, this.size = 32});

  final CrossChainCoin coin;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SvgPicture.asset(
        crossChainCoinIconPath(coin),
        width: size,
        height: size,
      ),
    );
  }
}

/// [coin] with the logo of [network] as a badge on its corner: "USDC on
/// Base". The badge sits on a ring of the screen colour, so it reads apart
/// from the coin.
class CrossChainRouteMark extends StatelessWidget {
  const CrossChainRouteMark({
    super.key,
    required this.coin,
    required this.network,
    this.size = 32,
  });

  final CrossChainCoin coin;
  final CrossChainNetwork network;
  final double size;

  @override
  Widget build(BuildContext context) {
    final badge = size * 0.5;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          CrossChainCoinMark(coin: coin, size: size),
          Positioned(
            right: -badge * 0.3,
            bottom: -badge * 0.3,
            child: Container(
              padding: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: context.colors.backgroundColor,
              ),
              child: CrossChainNetworkIcon(network: network, size: badge),
            ),
          ),
        ],
      ),
    );
  }
}
