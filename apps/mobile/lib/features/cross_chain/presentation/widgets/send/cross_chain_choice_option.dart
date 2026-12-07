import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// One choice of the send form, a coin or a network: a title, an optional
/// quiet line, and a check on the chosen one.
///
/// The chosen option has the brand border and a check icon, so the choice
/// never depends on color alone. Each option is a 56 pt target and reads as
/// a selected or unselected button.
class CrossChainChoiceOption extends StatelessWidget {
  const CrossChainChoiceOption({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.minWidth = 132,
    this.fill = false,
    this.leading,
  });

  final String title;
  final String? subtitle;
  final bool selected;

  /// Null when the option cannot be chosen now.
  final VoidCallback? onTap;
  final double minWidth;

  /// Takes the whole width it gets, with the check at the end: for options
  /// side by side in a row. Otherwise the option is as wide as its text.
  final bool fill;

  /// A coin or network mark before the title.
  final Widget? leading;

  void _tap() {
    HapticFeedback.selectionClick();
    onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final duration = Motion.of(context, Motion.durationFast);
    const radius = BorderRadius.all(Radius.circular(16));
    final border = selected
        ? context.colors.primaryColor
        : AppSurfaces.hairline(context);
    final subtitle = this.subtitle;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap == null ? null : _tap,
          borderRadius: radius,
          child: AnimatedContainer(
            duration: duration,
            curve: Motion.curveMove,
            constraints: BoxConstraints(minHeight: 56, minWidth: minWidth),
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
            decoration: BoxDecoration(
              borderRadius: radius,
              color: GlassStyle.of(context).lensFill,
              border: Border.all(color: border, width: selected ? 2 : 1),
            ),
            child: Row(
              mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
              children: [
                if (leading case final leading?) ...[
                  leading,
                  const SizedBox(width: 12),
                ],
                Flexible(
                  fit: fill ? FlexFit.tight : FlexFit.loose,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: context.textTheme.bodyLarge?.copyWith(
                          color: context.colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null && subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AnimatedSwitcher(
                  duration: duration,
                  child: selected
                      ? PixIcon(
                          key: const ValueKey('on'),
                          PixIcons.success,
                          size: 20,
                          color: context.colors.primaryColor,
                        )
                      : SizedBox.square(
                          key: const ValueKey('off'),
                          dimension: 20,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: context.colors.textTertiary,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
