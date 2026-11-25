import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour_card.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';
import 'package:tutorial_coach_mark/tutorial_coach_mark.dart';

export 'guided_tour_card.dart';
export 'guided_tour_seen.dart';

/// One step of a guided tour: the widget it points at and what the card
/// says about it.
class GuidedTourStep {
  const GuidedTourStep({
    required this.target,
    required this.title,
    required this.body,
    this.radius = 20,
  });

  /// The key of the widget the light goes around. It must be on screen when
  /// the step shows.
  final GlobalKey target;
  final String title;
  final String body;

  /// The corner radius of the light around the widget.
  final double radius;
}

/// How a guided tour ended.
enum GuidedTourEnd {
  /// The user went through every step.
  completed,

  /// The user tapped "Skip".
  skipped,
}

/// A guided tour over the current page: the page darkens, a light goes
/// around one widget at a time, and a card next to it explains it.
///
/// The tour only shows: a tap on the widget in the light, or anywhere on
/// the dark, goes to the next step and never reaches the page. Each card
/// has "Next" ("Got it" on the last step), and "Skip" ends the tour at any
/// step. While it runs, a screen reader reads the card and "Skip", not the
/// page behind.
///
/// It covers the whole app, the tab bar included. The light moves at
/// [Motion.durationSlow], at once with reduced motion, and never pulses.
class GuidedTour {
  GuidedTour._(this._coachMark);

  final TutorialCoachMark _coachMark;

  /// Shows [steps] in order over the page of [context]. [onEnd] runs once,
  /// when the user ends the tour; [dismiss] ends it without [onEnd].
  static GuidedTour show(
    BuildContext context, {
    required List<GuidedTourStep> steps,
    required ValueChanged<GuidedTourEnd> onEnd,
  }) {
    assert(steps.isNotEmpty, 'a guided tour has at least one step');
    final t = AppLocalizations.of(context);
    final light = Motion.of(context, Motion.durationSlow);
    final height = MediaQuery.sizeOf(context).height;

    TargetFocus focusOf(int index, GuidedTourStep step) {
      final last = index == steps.length - 1;
      return TargetFocus(
        identify: index,
        keyTarget: step.target,
        shape: ShapeLightFocus.RRect,
        radius: step.radius,
        enableOverlayTab: true,
        contents: [
          TargetContent(
            align: _cardSide(step.target, height),
            padding: EdgeInsets.zero,
            builder: (context, controller) => BlockSemantics(
              child: GuidedTourCard(
                progress: t.guided_tour_progress(index + 1, steps.length),
                title: step.title,
                body: step.body,
                actions: PrimaryButton(
                  text: last ? t.common_understood : t.common_next,
                  onPressed: controller.next,
                ),
              ),
            ),
          ),
        ],
      );
    }

    var ended = false;
    void end(GuidedTourEnd how) {
      if (ended) return;
      ended = true;
      onEnd(how);
    }

    final coachMark = TutorialCoachMark(
      targets: [for (final (i, step) in steps.indexed) focusOf(i, step)],
      // A neutral scrim, so the glass cards and the brand button read as
      // on the rest of the app.
      colorShadow: context.colorScheme.scrim,
      opacityShadow: 0.8,
      paddingFocus: 10,
      focusAnimationDuration: light,
      unFocusAnimationDuration: light,
      // A step waits for the user: a light that pulses all along would be
      // an endless loop over money data.
      pulseEnable: false,
      alignSkip: Alignment.topLeft,
      skipWidget: GuidedTourSkip(label: t.guided_tour_skip),
      onFinish: () => end(GuidedTourEnd.completed),
      onSkip: () {
        end(GuidedTourEnd.skipped);
        return true;
      },
    );
    coachMark.show(context: context, rootOverlay: true);
    return GuidedTour._(coachMark);
  }

  /// Whether the tour is on screen.
  bool get isShowing => _coachMark.isShowing;

  /// Closes the tour without an end, as when its page goes away: the user
  /// did not see it through, so it may show again.
  void dismiss() {
    _coachMark.removeOverlayEntry();
    // The tour goes on screen after the frame that showed it. Dismissed
    // before then, it would come up anyway: that frame removes it again.
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => _coachMark.removeOverlayEntry(),
    );
  }

  /// The card goes below a widget in the top half of the screen, and above
  /// one in the bottom half, where there is more room.
  static ContentAlign _cardSide(GlobalKey target, double screenHeight) {
    final box = target.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return ContentAlign.bottom;
    final center = box.localToGlobal(box.size.center(Offset.zero));
    return center.dy < screenHeight / 2
        ? ContentAlign.bottom
        : ContentAlign.top;
  }
}
