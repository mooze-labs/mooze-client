import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/widgets/stage/stage_coins.dart';
import 'package:mooze_mobile/shared/widgets/stage/stage_effects.dart';
import 'package:mooze_mobile/shared/widgets/stage/stage_palette.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Where the art of a found wallet is in its motion.
@immutable
class FoundWalletMotion {
  const FoundWalletMotion({this.entrance = 1, this.drift = 0});

  /// The art at rest: after its motion, or under reduced motion.
  static const rest = FoundWalletMotion();

  /// The entrance, from 0 to 1: two waves leave the center, as a search
  /// that finds something, the light comes up, and the Mooze coin turns
  /// in on its ring.
  final double entrance;

  /// A slow sway after the entrance, from 0 to 1 and back to 0.
  final double drift;

  @override
  bool operator ==(Object other) =>
      other is FoundWalletMotion &&
      other.entrance == entrance &&
      other.drift == drift;

  @override
  int get hashCode => Object.hash(entrance, drift);

  @override
  String toString() => 'FoundWalletMotion($entrance, $drift)';
}

/// The art of the screen that found the wallet of an earlier installation:
/// the Mooze coin, the wallet, on a stage with its light, its ring and its
/// floor, in the brand pink and the colors of the [StagePalette], as the
/// other scenes of the onboarding.
///
/// It is decorative: screen readers skip it, and the title tells what was
/// found.
class FoundWalletScene extends StatelessWidget {
  const FoundWalletScene({super.key, required this.motion});

  final FoundWalletMotion motion;

  /// Height of the art. Fixed, so the page can measure it.
  static const double height = 248;

  /// Width of the Mooze coin.
  static const double coinSize = 124;

  /// Yaw of the coin at rest: turned a little, so its depth shows.
  static const double restYaw = 0.3;

  static const _moozeGlyph = 'assets/images/onboarding/mooze_m.svg';

  @override
  Widget build(BuildContext context) {
    final brand = context.colors.primaryColor;
    final palette = StagePalette.of(context);
    final ring = stageRings[0];
    final e = motion.entrance;
    final drift = Curves.easeInOut.transform(motion.drift);

    // The timeline of the entrance, as windows of it.
    final waves = (
      first: stageProgress(e, 0, 0.7),
      second: stageProgress(e, 0.2, 0.9),
    );
    final light = Motion.curveEnter.transform(stageProgress(e, 0.1, 0.6));
    final coinIn = Motion.curveEnter.transform(stageProgress(e, 0.25, 0.8));
    final ringIn = Motion.curveEnter.transform(stageProgress(e, 0.45, 1));

    StageEffects effects(Canvas canvas) => StageEffects(
      canvas,
      tint: brand,
      light: palette.highlight(brand),
      radius: coinSize / 2,
    );

    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            StagePaintLayer((canvas, area) {
              final center = area.center(Offset.zero);
              final reach = area.longestSide * 0.75;
              effects(canvas)
                ..shockwave(center, reach, waves.first, 0.55)
                ..shockwave(center, reach, waves.second, 0.35)
                ..glow(center, light * (0.55 + 0.1 * drift))
                ..dots(area, 0.5 * light)
                ..floor(center, 0.6 * light)
                ..ring(
                  center,
                  ring,
                  StageLayer.back,
                  appear: ringIn,
                  orbit: 0.4 + 0.2 * drift,
                );
            }),
            Transform.translate(
              // The coin floats up a little as it sways.
              offset: Offset(0, -4 * drift),
              child: Opacity(
                opacity: stageProgress(e, 0.25, 0.5),
                child: Transform.scale(
                  scale: lerpDouble(0.6, 1, coinIn)!,
                  child: GlyphToken(
                    glyphPath: _moozeGlyph,
                    size: coinSize,
                    // It turns in to show its face, then sways.
                    yaw: lerpDouble(-1.1, restYaw, coinIn)! + 0.16 * drift,
                    tint: brand,
                    palette: palette,
                    glyphScale: 0.5,
                  ),
                ),
              ),
            ),
            StagePaintLayer((canvas, area) {
              effects(canvas).ring(
                area.center(Offset.zero),
                ring,
                StageLayer.front,
                appear: ringIn,
                orbit: 0.4 + 0.2 * drift,
              );
            }),
          ],
        ),
      ),
    );
  }
}

/// Plays the [FoundWalletScene]: its entrance over
/// [Motion.durationOnboardingScene], then one slow sway forward and back
/// over [Motion.durationAmbient], and it rests, about 6 s in all.
///
/// It plays once per app session: back from the removal of the wallet,
/// the art is already at rest. With reduced motion it rests from the
/// start.
class FoundWalletStage extends StatefulWidget {
  const FoundWalletStage({super.key});

  static bool _played = false;

  /// Lets the next stage play again.
  @visibleForTesting
  static void debugReset() => _played = false;

  @override
  State<FoundWalletStage> createState() => _FoundWalletStageState();
}

class _FoundWalletStageState extends State<FoundWalletStage>
    with TickerProviderStateMixin {
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: Motion.durationOnboardingScene,
  );
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: Motion.durationAmbient,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (FoundWalletStage._played || Motion.isReduced(context)) {
      _entrance.value = 1;
      return;
    }
    FoundWalletStage._played = true;
    _play();
  }

  Future<void> _play() async {
    try {
      await _entrance.forward().orCancel;
      await _drift.forward().orCancel;
      await _drift.reverse().orCancel;
    } on TickerCanceled {
      // The page left during the motion.
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_entrance, _drift]),
      builder: (context, _) => FoundWalletScene(
        motion: FoundWalletMotion(
          entrance: _entrance.value,
          drift: _drift.value,
        ),
      ),
    );
  }
}
