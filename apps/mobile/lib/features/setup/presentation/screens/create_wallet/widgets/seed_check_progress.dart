import 'package:flutter/material.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Where the user is in the check of the recovery phrase: one segment per
/// step, and the step in words.
///
/// The steps already answered and the step on screen take the brand color,
/// so the bar fills as the user goes.
class SeedCheckProgress extends StatelessWidget {
  const SeedCheckProgress({super.key, required this.step, required this.total});

  /// The step on screen, from 0. [total] once every step is answered.
  final int step;

  final int total;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final duration = Motion.of(context, Motion.durationEmphasis);
    final shown = step < total ? step + 1 : total;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              for (var i = 0; i < total; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: AnimatedContainer(
                    duration: duration,
                    curve: Motion.curveMove,
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= step
                          ? context.colorScheme.primary
                          : AppSurfaces.hairline(context),
                      borderRadius: const BorderRadius.all(Radius.circular(2)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          t.setup_confirm_seed_step(shown, total),
          style: context.textTheme.labelMedium?.copyWith(
            color: context.colors.textSecondary,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
