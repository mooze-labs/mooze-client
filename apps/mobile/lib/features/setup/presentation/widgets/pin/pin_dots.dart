import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// The PIN digits as dots in a Liquid Glass capsule.
///
/// The PIN is never shown. An empty dot is a ring; a typed digit fills its
/// dot. Each change of [filled] grows the new dot in over
/// [Motion.durationFast].
///
/// A rise of [errorCount] shakes the capsule over
/// [Motion.durationEmphasis] with a heavy haptic, and [hasError] paints the
/// dots in the error color until the next digit. With reduced motion the
/// capsule does not shake; the haptic and the error color still tell the
/// error. The system haptic setting applies.
///
/// While [busy], the PIN is being checked: a wave runs across the dots,
/// each one rising and lighting up in the brand color in turn, so the wait
/// shows in the PIN itself. With reduced motion the dots dim instead. Once
/// [accepted], the dots turn to the positive color.
///
/// Screen readers read how many digits are typed, never the digits, and
/// that the PIN is being checked.
class PinDots extends StatefulWidget {
  const PinDots({
    super.key,
    required this.length,
    required this.filled,
    this.errorCount = 0,
    this.hasError = false,
    this.busy = false,
    this.accepted = false,
  });

  final int length;
  final int filled;

  /// Number of failed attempts so far. Each rise plays the shake and the
  /// haptic once.
  final int errorCount;

  /// Paints the dots in the error color.
  final bool hasError;

  /// The PIN is being checked.
  final bool busy;

  /// The PIN was accepted.
  final bool accepted;

  /// Size of one dot.
  static const double dotSize = 14;

  /// Space between two dots.
  static const double dotGap = 18;

  @override
  State<PinDots> createState() => _PinDotsState();
}

class _PinDotsState extends State<PinDots> with TickerProviderStateMixin {
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: Motion.durationEmphasis,
  );

  /// One pass of the wave across the dots while the PIN is checked.
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: Motion.durationShimmer,
  );

  /// Largest side offset of the shake.
  static const double _shakeDistance = 10;

  /// Number of back-and-forth moves in one shake.
  static const int _shakeCycles = 3;

  /// How high a dot rises at the crest of the wave.
  static const double _waveRise = 6;

  /// How much a dot grows at the crest of the wave.
  static const double _waveGrowth = 0.2;

  /// Half the width of the crest, in dots: about three dots move at once.
  static const double _waveSpread = 1.5;

  /// Opacity of the dots while the PIN is checked under reduced motion.
  static const double _reducedBusyOpacity = 0.5;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncWave();
  }

  @override
  void didUpdateWidget(PinDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.errorCount > oldWidget.errorCount) {
      // A wrong PIN is felt as well as seen, with or without motion.
      HapticFeedback.heavyImpact();
      if (!Motion.isReduced(context)) _shake.forward(from: 0);
    }
    if (widget.busy != oldWidget.busy) _syncWave();
  }

  /// Runs the wave while the PIN is checked, and stops it at rest after.
  /// The wave stops with the check, so it never loops for long.
  void _syncWave() {
    final run = widget.busy && !Motion.isReduced(context);
    if (run && !_wave.isAnimating) {
      _wave.repeat();
    } else if (!run && (_wave.isAnimating || _wave.value != 0)) {
      _wave.reset();
    }
  }

  @override
  void dispose() {
    _shake.dispose();
    _wave.dispose();
    super.dispose();
  }

  /// How far the crest of the wave lifts dot [index], from 0 to 1.
  ///
  /// The crest enters before the first dot and leaves after the last, so
  /// each pass starts and ends with the dots at rest.
  double _crest(int index) {
    if (!_wave.isAnimating) return 0;
    final travel = widget.length - 1 + 4 * _waveSpread;
    final center = _wave.value * travel - 2 * _waveSpread;
    final distance = (index - center) / _waveSpread;
    if (distance.abs() >= 1) return 0;
    return 0.5 * (1 + math.cos(math.pi * distance));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final tone = widget.hasError
        ? _DotTone.error
        : widget.accepted
        ? _DotTone.accepted
        : _DotTone.plain;

    final dots = AnimatedBuilder(
      animation: _wave,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < widget.length; i++) ...[
            if (i > 0) const SizedBox(width: PinDots.dotGap),
            _wavy(
              _crest(i),
              _Dot(filled: i < widget.filled, tone: tone, glow: _crest(i)),
            ),
          ],
        ],
      ),
    );

    final capsule = LiquidGlass(
      blurBackdrop: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 21),
        child: Motion.isReduced(context)
            ? AnimatedOpacity(
                opacity: widget.busy ? _reducedBusyOpacity : 1,
                duration: Motion.of(context, Motion.durationBase),
                curve: Motion.curveMove,
                child: dots,
              )
            : dots,
      ),
    );

    return Semantics(
      liveRegion: true,
      label: widget.busy
          ? t.pin_checking
          : t.pin_digits_entered(widget.filled, widget.length),
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _shake,
        child: capsule,
        builder: (context, child) {
          // A sine that fades out, so the capsule settles in place.
          final progress = _shake.value;
          final dx =
              math.sin(progress * math.pi * 2 * _shakeCycles) *
              _shakeDistance *
              (1 - progress);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
      ),
    );
  }

  /// Lifts and grows [dot] by [crest] of the wave.
  Widget _wavy(double crest, Widget dot) {
    if (crest == 0) return dot;
    return Transform.translate(
      offset: Offset(0, -_waveRise * crest),
      child: Transform.scale(scale: 1 + _waveGrowth * crest, child: dot),
    );
  }
}

enum _DotTone { plain, error, accepted }

class _Dot extends StatelessWidget {
  const _Dot({required this.filled, required this.tone, this.glow = 0});

  final bool filled;
  final _DotTone tone;

  /// How much of the brand color the crest of the wave lends the dot.
  final double glow;

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      _DotTone.plain => context.colors.textPrimary,
      _DotTone.error => context.colorScheme.error,
      _DotTone.accepted => context.colors.positiveColor,
    };
    final duration = Motion.of(context, Motion.durationFast);

    return SizedBox.square(
      dimension: PinDots.dotSize,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The ring of an empty dot.
          AnimatedContainer(
            duration: duration,
            curve: Motion.curveMove,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: tone == _DotTone.plain
                    ? context.colors.textSecondary.withValues(alpha: 0.5)
                    : color,
                width: 1.5,
              ),
            ),
          ),
          // The fill grows from the center when a digit is typed.
          AnimatedScale(
            scale: filled ? 1 : 0,
            duration: duration,
            curve: filled ? Motion.curveEnter : Motion.curveExit,
            child: AnimatedContainer(
              duration: duration,
              curve: Motion.curveMove,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
          ),
          // The light of the wave, over the fill. It follows the crest
          // frame by frame, so it does not ease.
          if (glow > 0 && filled)
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: context.colorScheme.primary.withValues(alpha: glow),
              ),
            ),
        ],
      ),
    );
  }
}
