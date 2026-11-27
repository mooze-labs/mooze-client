import 'package:flutter/material.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// How a [SeedWordCell] stands out from the other words.
enum SeedWordTone {
  plain,

  /// The word to look at: the blank of a check step, or the word that a
  /// check got wrong.
  focus,

  /// A word picked in a check step, and right.
  right,

  /// A word picked in a check step, and wrong.
  wrong,
}

/// One word of a recovery phrase on a glass lens: its number, muted, and
/// the word.
///
/// A right or a wrong word also shows a check or a cross, so the answer
/// never depends on color alone. A long word or large text scales the line
/// down instead of wrapping.
class SeedWordCell extends StatelessWidget {
  const SeedWordCell({
    super.key,
    required this.number,
    required this.word,
    this.tone = SeedWordTone.plain,
    this.large = false,
  });

  /// The position of the word in the phrase, from 1.
  final int number;

  /// The word, or null for the blank of a check step.
  final String? word;

  final SeedWordTone tone;

  /// A word on its own row, as in a check step: taller, with larger type,
  /// and the words aligned after their numbers, as on the written copy.
  final bool large;

  /// Height of a cell in a grid, which keeps the rows of a phrase even.
  static const double height = 44;

  /// Height of a cell on its own row.
  static const double largeHeight = 56;

  /// Width of the number of a cell on its own row: two digits and a dot.
  static const double _largeNumberWidth = 36;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(12));

  @override
  Widget build(BuildContext context) {
    final duration = Motion.of(context, Motion.durationFast);
    final accent = switch (tone) {
      SeedWordTone.plain => null,
      SeedWordTone.focus => context.colorScheme.primary,
      SeedWordTone.right => context.colors.positiveColor,
      SeedWordTone.wrong => context.colors.negativeColor,
    };
    final lens = GlassStyle.of(context).lensFill;
    final word = this.word;
    final alignment = large ? Alignment.centerLeft : Alignment.center;

    final cell = AnimatedContainer(
      duration: duration,
      curve: Motion.curveMove,
      height: large ? largeHeight : height,
      padding: EdgeInsets.symmetric(horizontal: large ? 16 : 8),
      decoration: BoxDecoration(
        color: accent == null
            ? lens
            : Color.alphaBlend(accent.withValues(alpha: 0.12), lens),
        borderRadius: _radius,
        border: Border.all(
          color: accent ?? AppSurfaces.hairline(context),
          width: accent == null ? 1 : 1.5,
        ),
      ),
      alignment: alignment,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Motion.curveEnter,
        switchOutCurve: Motion.curveExit,
        layoutBuilder: (current, previous) => Stack(
          alignment: alignment,
          children: [...previous, if (current != null) current],
        ),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            alignment: alignment,
            scale: Tween(begin: 0.92, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: FittedBox(
          key: ValueKey((word, tone)),
          fit: BoxFit.scaleDown,
          alignment: alignment,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ..._label(context, word),
              if (tone == SeedWordTone.right || tone == SeedWordTone.wrong) ...[
                SizedBox(width: large ? 8 : 6),
                Icon(
                  tone == SeedWordTone.right
                      ? Icons.check_rounded
                      : Icons.close_rounded,
                  size: large ? 20 : 16,
                  color: accent,
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (word != null && !large) return cell;
    // A row reads as one: its number and its word, or the blank.
    return Semantics(
      label: word == null
          ? AppLocalizations.of(context).setup_confirm_seed_blank(number)
          : '$number. $word',
      excludeSemantics: true,
      child: cell,
    );
  }

  List<Widget> _label(BuildContext context, String? word) {
    final style = large
        ? context.textTheme.titleMedium
        : context.textTheme.labelLarge;
    final numberStyle = style?.copyWith(
      color: context.colors.textSecondary,
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final wordStyle = style?.copyWith(
      color: context.colors.textPrimary,
      fontWeight: FontWeight.w600,
    );

    if (word != null && !large) {
      return [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(text: '$number. ', style: numberStyle),
              TextSpan(text: word, style: wordStyle),
            ],
          ),
          maxLines: 1,
        ),
      ];
    }

    final numberText = large
        ? SizedBox(
            width: _largeNumberWidth,
            child: Text('$number.', maxLines: 1, style: numberStyle),
          )
        : Text('$number. ', maxLines: 1, style: numberStyle);
    if (word == null) {
      return [
        numberText,
        // The line where the word goes, as on a form.
        Container(
          width: large ? 72 : 44,
          height: 2,
          margin: EdgeInsets.only(top: large ? 14 : 10),
          decoration: BoxDecoration(
            color: context.colorScheme.primary,
            borderRadius: const BorderRadius.all(Radius.circular(1)),
          ),
        ),
      ];
    }
    return [numberText, Text(word, maxLines: 1, style: wordStyle)];
  }
}
