import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// The card of a guided tour step: an opaque glass panel with an optional
/// place in the tour, a title, a text, and optional actions.
///
/// The card never grows past the screen. On a short screen, or with very
/// large text, it scales down to fit. A screen reader reads it as one
/// live region, so each new card is said aloud.
class GuidedTourCard extends StatelessWidget {
  const GuidedTourCard({
    super.key,
    required this.title,
    required this.body,
    this.progress,
    this.actions,
    this.center = false,
  });

  final String title;
  final String body;

  /// Where the step sits in the tour, as "2 of 5".
  final String? progress;

  final Widget? actions;

  /// Centers the card on the screen, for a step that points at nothing.
  final bool center;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final maxHeight =
        media.size.height - media.padding.top - media.padding.bottom - 32;
    final card = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: media.size.width - 16,
          child: LiquidGlass(
            borderRadius: const BorderRadius.all(Radius.circular(24)),
            blurBackdrop: false,
            opaque: true,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Semantics(
                container: true,
                liveRegion: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (progress != null) ...[
                      Text(
                        progress!,
                        style: context.textTheme.labelMedium?.copyWith(
                          color: context.colors.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: context.textTheme.titleLarge?.copyWith(
                          color: context.colors.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      body,
                      style: context.textTheme.bodyMedium?.copyWith(
                        color: context.colors.textSecondary,
                        height: 1.45,
                      ),
                    ),
                    if (actions != null) ...[
                      const SizedBox(height: 20),
                      actions!,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return SafeArea(
      minimum: const EdgeInsets.symmetric(horizontal: 8),
      child: center ? Center(child: card) : card,
    );
  }
}

/// The skip control of a guided tour: a glass pill with a translated label.
///
/// It sits where the leading button of the app bar is: the bar has 8 pt
/// of side padding, and its 44 pt circle sits in the middle of a 48 pt
/// button on the 56 pt toolbar, 10 pt from the left and 6 pt from the top.
/// The 44 pt pill starts at the same point.
class GuidedTourSkip extends StatelessWidget {
  const GuidedTourSkip({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      child: Semantics(
        button: true,
        child: LiquidGlass(
          blurBackdrop: false,
          opaque: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text(
              label,
              style: context.textTheme.labelLarge?.copyWith(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
