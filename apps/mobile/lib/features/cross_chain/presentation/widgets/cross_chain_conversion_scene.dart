import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/conversion_scene.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets/stage/stage_face.dart';
import 'package:mooze_mobile/shared/widgets/stage/stage_palette.dart';

import '../../domain/entities/cross_chain_network.dart';
import 'cross_chain_icons.dart';

/// The deposit address being made, as a conversion on the stage: the coin
/// of the other network, with that network's logo, trades places with the
/// wallet's USDT, with the Liquid logo. It is the swap scene of the app
/// ([ConversionScene]) with these two coins.
///
/// [animation] runs from 0 to 1; at 1 the scene rests. Under reduced motion
/// the caller sets it to 1.
class CrossChainReceiveScene extends StatelessWidget {
  const CrossChainReceiveScene({
    super.key,
    required this.coin,
    required this.network,
    required this.animation,
  });

  final CrossChainCoin coin;
  final CrossChainNetwork network;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) => _CrossChainConversion(
    from: (coin, network),
    to: (CrossChainCoin.usdt, CrossChainNetwork.liquid),
    animation: animation,
  );
}

/// A send to another network, as the same conversion the other way round:
/// the wallet's USDT, with the Liquid logo, trades places with [coin] of
/// [network], with that network's logo.
///
/// [animation] runs from 0 to 1; at 1 the scene rests. Under reduced motion
/// the caller sets it to 1.
class CrossChainSendScene extends StatelessWidget {
  const CrossChainSendScene({
    super.key,
    required this.coin,
    required this.network,
    required this.animation,
  });

  final CrossChainCoin coin;
  final CrossChainNetwork network;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) => _CrossChainConversion(
    from: (CrossChainCoin.usdt, CrossChainNetwork.liquid),
    to: (coin, network),
    animation: animation,
  );
}

/// [ConversionScene] from the coin of [from] to the coin of [to], each with
/// the logo of its network.
class _CrossChainConversion extends StatelessWidget {
  const _CrossChainConversion({
    required this.from,
    required this.to,
    required this.animation,
  });

  final (CrossChainCoin, CrossChainNetwork) from;
  final (CrossChainCoin, CrossChainNetwork) to;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    StageFaceBuilder face((CrossChainCoin, CrossChainNetwork) side) =>
        (size, tint, palette) => _BadgedFace(
          size: size,
          face: _coinFace(side.$1, size, tint, palette),
          badge: CrossChainNetworkIcon(network: side.$2, size: size * 0.34),
        );
    return ConversionScene.faces(
      animation: animation,
      fromFace: face(from),
      toFace: face(to),
    );
  }

  static Widget _coinFace(
    CrossChainCoin coin,
    double size,
    Color tint,
    StagePalette palette,
  ) => switch (coin) {
    CrossChainCoin.usdt => StageFace.asset(
      Asset.usdt,
      size: size,
      tint: tint,
      palette: palette,
    ),
    // The USDC icon draws its $ over a blue disc; on the coin the disc goes
    // clear and the $ takes the tint, like the wallet's own coins.
    CrossChainCoin.usdc => StageFace(
      size: size,
      tint: tint,
      palette: palette,
      glyph: (color) => SvgPicture.asset(
        crossChainCoinIconPath(CrossChainCoin.usdc),
        width: size * 0.86,
        height: size * 0.86,
        colorMapper: UsdcGlyphColors(color),
      ),
    ),
  };
}

/// Draws the USDC icon in one [tint], for the face of a coin: its blue disc
/// turns clear and the $ takes [tint].
@immutable
class UsdcGlyphColors extends ColorMapper {
  const UsdcGlyphColors(this.tint);

  final Color tint;

  /// The blue disc of `usdc.svg`.
  static const disc = 0xFF0B53BF;

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) => color.toARGB32() == disc ? Colors.transparent : tint;

  @override
  bool operator ==(Object other) =>
      other is UsdcGlyphColors && other.tint == tint;

  @override
  int get hashCode => tint.hashCode;
}

/// A coin face with a network logo on its lower right edge.
class _BadgedFace extends StatelessWidget {
  const _BadgedFace({
    required this.size,
    required this.face,
    required this.badge,
  });

  final double size;
  final Widget face;
  final Widget badge;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          face,
          Positioned(right: size * 0.02, bottom: size * 0.02, child: badge),
        ],
      ),
    );
  }
}
