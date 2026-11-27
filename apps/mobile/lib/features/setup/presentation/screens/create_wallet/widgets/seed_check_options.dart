import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/widgets/motion/press_scale.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// The words to choose from in a check step, three per row.
///
/// Once a word is picked, it shows whether it is right with a color and an
/// icon, a wrong word shakes, and no other word takes a tap until the next
/// step.
class SeedCheckOptions extends StatelessWidget {
  const SeedCheckOptions({
    super.key,
    required this.words,
    required this.onPick,
    this.picked,
    this.pickedRight = false,
  });

  final List<String> words;
  final ValueChanged<String> onPick;

  /// The picked word, while its answer shows.
  final String? picked;

  /// Whether [picked] is the right word.
  final bool pickedRight;

  static const int _columns = 3;
  static const double _gap = 8;

  @override
  Widget build(BuildContext context) {
    final rows = (words.length / _columns).ceil();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var row = 0; row < rows; row++) ...[
          if (row > 0) const SizedBox(height: _gap),
          Row(
            children: [
              for (var column = 0; column < _columns; column++) ...[
                if (column > 0) const SizedBox(width: _gap),
                Expanded(child: _option(row * _columns + column)),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _option(int index) {
    if (index >= words.length) return const SizedBox.shrink();
    final word = words[index];
    final state = picked == null
        ? _OptionStatus.open
        : word != picked
        ? _OptionStatus.closed
        : pickedRight
        ? _OptionStatus.right
        : _OptionStatus.wrong;
    return _Option(
      word: word,
      state: state,
      onTap: state == _OptionStatus.open ? () => onPick(word) : null,
    );
  }
}

enum _OptionStatus {
  /// The step waits for a word.
  open,

  /// Another word was picked.
  closed,
  right,
  wrong,
}

class _Option extends StatefulWidget {
  const _Option({required this.word, required this.state, this.onTap});

  final String word;
  final _OptionStatus state;
  final VoidCallback? onTap;

  @override
  State<_Option> createState() => _OptionState();
}

class _OptionState extends State<_Option> with SingleTickerProviderStateMixin {
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: Motion.durationEmphasis,
  );

  /// Largest side offset of the shake.
  static const double _shakeDistance = 6;

  /// Number of back-and-forth moves in one shake.
  static const int _shakeCycles = 3;

  /// A word keeps a 48 pt touch target at any width.
  static const double _height = 52;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(14));

  @override
  void didUpdateWidget(_Option oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state == _OptionStatus.wrong &&
        oldWidget.state != _OptionStatus.wrong &&
        !Motion.isReduced(context)) {
      _shake.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = Motion.of(context, Motion.durationFast);
    final accent = switch (widget.state) {
      _OptionStatus.right => context.colors.positiveColor,
      _OptionStatus.wrong => context.colors.negativeColor,
      _ => null,
    };
    final lens = GlassStyle.of(context).lensFill;
    final icon = switch (widget.state) {
      _OptionStatus.right => Icons.check_rounded,
      _OptionStatus.wrong => Icons.close_rounded,
      _ => null,
    };

    final chip = AnimatedOpacity(
      // The other words step back while the answer shows.
      opacity: widget.state == _OptionStatus.closed ? 0.4 : 1,
      duration: duration,
      curve: Motion.curveMove,
      child: AnimatedContainer(
        duration: duration,
        curve: Motion.curveMove,
        height: _height,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: accent == null
              ? lens
              : Color.alphaBlend(accent.withValues(alpha: 0.14), lens),
          borderRadius: _radius,
          border: Border.all(
            color: accent ?? AppSurfaces.hairline(context),
            width: accent == null ? 1 : 1.5,
          ),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.word,
                maxLines: 1,
                style: context.textTheme.bodyLarge?.copyWith(
                  color: context.colors.textPrimary,
                  fontWeight: accent == null
                      ? FontWeight.w500
                      : FontWeight.w600,
                ),
              ),
              if (icon != null) ...[
                const SizedBox(width: 6),
                Icon(icon, size: 18, color: accent),
              ],
            ],
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      selected: accent != null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: _radius,
          child: AnimatedBuilder(
            animation: _shake,
            child: PressScale(child: chip),
            builder: (context, child) {
              // A sine that fades out, so the word settles in place.
              final progress = _shake.value;
              final dx =
                  math.sin(progress * math.pi * 2 * _shakeCycles) *
                  _shakeDistance *
                  (1 - progress);
              return Transform.translate(offset: Offset(dx, 0), child: child);
            },
          ),
        ),
      ),
    );
  }
}
