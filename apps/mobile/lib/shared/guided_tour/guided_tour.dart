import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour_card.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';
import 'package:tutorial_coach_mark/tutorial_coach_mark.dart';

export 'guided_tour_card.dart';
export 'guided_tour_due.dart';
export 'guided_tour_seen.dart';

/// One step of a guided tour: the widget it points at and what the card
/// says about it.
class GuidedTourStep {
  const GuidedTourStep({
    this.target,
    required this.title,
    required this.body,
    this.radius = 20,
    this.enter,
    this.leave,
  });

  /// The key of the widget the light goes around. Without one, the card
  /// sits in the middle of the screen and nothing is lit.
  final GlobalKey? target;
  final String title;
  final String body;

  /// The corner radius of the light around the widget.
  final double radius;

  /// Runs before the light comes to the step, and the light waits for it:
  /// to open the sheet that holds [target], say (see [GuidedTour.untilShown]).
  final Future<void> Function()? enter;

  /// Runs when the step ends, however it ends: the next step, "Skip", the
  /// last step, or [GuidedTour.dismiss]. It undoes [enter] (see
  /// [GuidedTour.closeRouteOf]).
  final Future<void> Function()? leave;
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
/// The tour only shows, and only its buttons move it: each card has "Next"
/// ("Got it" on the last step), and "Skip" ends the tour at any step. A tap
/// on the widget in the light, or anywhere on the dark, does nothing, and
/// never reaches the page. While it runs, a screen reader reads the card and "Skip", not the
/// page behind.
///
/// Before its light, a step runs its [GuidedTourStep.enter] and brings its
/// widget into view when the page scrolls. While it shows, the light and
/// the card follow the widget if it moves. The card goes on the side of the
/// widget with more room, clear of "Skip".
///
/// It covers the whole app, the tab bar included. The light moves at
/// [Motion.durationSlow], at once with reduced motion, and never pulses.
class GuidedTour {
  GuidedTour._(this._coachMark, this._session);

  final TutorialCoachMark _coachMark;
  final _TourSession _session;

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
    final width = MediaQuery.sizeOf(context).width;
    final session = _TourSession(
      steps,
      // A point off the screen: what the light goes around when a step has
      // no widget, or its widget is not on screen.
      away: Offset(width * 1.5, 0) & Size(width * 0.9, 0),
      scroll: Motion.of(context, Motion.durationBase),
    );

    TargetFocus focusOf(int index, GuidedTourStep step) {
      final last = index == steps.length - 1;
      final place = session.places[index];
      return _Focus(
        identify: index,
        place: place,
        radius: step.radius,
        contents: [
          TargetContent(
            // The card places itself, next to where the widget is now.
            align: ContentAlign.custom,
            customPosition: CustomTargetContentPosition(
              top: 0,
              bottom: 0,
              left: 0,
              right: 0,
            ),
            padding: EdgeInsets.zero,
            builder: (context, controller) => BlockSemantics(
              child: _StepCard(
                place: place,
                card: GuidedTourCard(
                  center: step.target == null,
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
          ),
        ],
      );
    }

    var ended = false;
    void end(GuidedTourEnd how) {
      session.stop();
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
      paddingFocus: _Focus.padding,
      focusAnimationDuration: light,
      unFocusAnimationDuration: light,
      // A step waits for the user: a light that pulses all along would be
      // an endless loop over money data.
      pulseEnable: false,
      alignSkip: Alignment.topLeft,
      skipWidget: GuidedTourSkip(label: t.guided_tour_skip),
      beforeFocus: session.beforeFocus,
      onFinish: () => end(GuidedTourEnd.completed),
      onSkip: () {
        end(GuidedTourEnd.skipped);
        return true;
      },
    );
    session.coachMark = coachMark;
    coachMark.show(context: context, rootOverlay: true);
    session.watch();
    return GuidedTour._(coachMark, session);
  }

  /// Whether the tour is on screen.
  bool get isShowing => _coachMark.isShowing;

  /// Closes the tour without an end, as when its page goes away: the user
  /// did not see it through, so it may show again. The step on screen
  /// still runs its [GuidedTourStep.leave].
  void dismiss() {
    _session.stop();
    _coachMark.removeOverlayEntry();
    // The tour goes on screen after the frame that showed it. Dismissed
    // before then, it would come up anyway: that frame removes it again.
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => _coachMark.removeOverlayEntry(),
    );
  }

  /// Waits until the widget of [key] is on screen and the route that holds
  /// it, such as a sheet, has finished coming in. For a step whose
  /// [GuidedTourStep.enter] opens that route: the light measures the
  /// widget where it rests.
  static Future<void> untilShown(GlobalKey key) async {
    for (var frame = 0; frame < _maxWaitFrames; frame++) {
      final context = key.currentContext;
      if (context != null && context.mounted) {
        final animation = ModalRoute.of(context)?.animation;
        if (animation == null || animation.isCompleted) return;
      }
      await SchedulerBinding.instance.endOfFrame;
    }
  }

  /// Closes the route that holds the widget of [key], such as a sheet the
  /// tour opened, and waits until it is gone. Nothing happens when the
  /// widget is not on screen.
  static Future<void> closeRouteOf(GlobalKey key) async {
    final context = key.currentContext;
    if (context == null || !context.mounted) return;
    final route = ModalRoute.of(context);
    final navigator = route?.navigator;
    if (route == null || navigator == null || !route.isActive) return;
    if (!route.isCurrent) {
      navigator.removeRoute(route);
      return;
    }
    final animation = route.animation;
    navigator.pop();
    for (var frame = 0; frame < _maxWaitFrames; frame++) {
      if (animation == null || animation.isDismissed) return;
      await SchedulerBinding.instance.endOfFrame;
    }
  }

  /// About two seconds of frames: a route that takes longer is taken as
  /// it is.
  static const _maxWaitFrames = 120;
}

/// The life of one tour: the step on screen, the [GuidedTourStep.enter]
/// and [GuidedTourStep.leave] of each, and the watch that keeps the light
/// on a widget that moves.
class _TourSession {
  _TourSession(this.steps, {required Rect away, required this.scroll})
    : places = [for (final _ in steps) _Place(away)];

  final List<GuidedTourStep> steps;

  /// Where the widget of each step was when the tour last measured it.
  final List<_Place> places;

  /// How long a scroll to a widget takes.
  final Duration scroll;

  late final TutorialCoachMark coachMark;

  bool _running = true;

  /// The step entered and not yet left.
  int? _entered;

  /// The step whose light is on its widget.
  int? _lit;

  Future<void> beforeFocus(TargetFocus focus) async {
    final index = focus.identify as int;
    _lit = null;
    await _leave();
    if (!_running) return;
    final step = steps[index];
    await step.enter?.call();
    if (!_running) {
      // The tour ended while the step came in: undo what it did.
      await step.leave?.call();
      return;
    }
    _entered = index;
    final target = step.target;
    if (target != null) {
      await _bringIntoView(target);
      // The package measures the place as soon as this returns.
      places[index].rect = _rectOf(target);
    }
    _lit = index;
  }

  Future<void> _leave() async {
    final index = _entered;
    _entered = null;
    if (index != null) await steps[index].leave?.call();
  }

  /// Ends the session: the step on screen leaves, and the watch stops.
  void stop() {
    if (!_running) return;
    _running = false;
    _lit = null;
    unawaited(_leave());
  }

  /// After every frame, while the tour runs: a lit widget that moved, as
  /// when a banner comes in above it, takes the light and its card along;
  /// one that went away takes them off, and the card waits in the middle.
  void watch() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!_running) return;
      final index = _lit;
      final target = index == null ? null : steps[index].target;
      if (index != null && target != null) {
        final place = places[index];
        final rect = _rectOf(target);
        if (!_same(place.rect, rect)) {
          place.rect = rect;
          coachMark.widgetKey.currentState?.didChangeMetrics();
        }
      }
      watch();
    });
  }

  /// Scrolls the page until [target] sits where the light and a card fit:
  /// below the status bar and above the lower quarter of the screen, where
  /// the tab bar floats.
  ///
  /// Only a list that scrolls up and down moves. [Scrollable.ensureVisible]
  /// moves every list around the widget, the pages that slide sideways
  /// too, as the tabs of the app or of Merchant Mode: they would slide
  /// toward the next page, and spring back.
  Future<void> _bringIntoView(GlobalKey target) async {
    final context = target.currentContext;
    final rect = _rectOf(target);
    if (context == null || rect == null) return;
    final media = MediaQuery.of(context);
    final fits =
        rect.top >= media.padding.top &&
        rect.bottom <= media.size.height * 0.75;
    if (fits) return;
    // The nearest list that goes up and down brings the widget into view,
    // or the list that goes sideways around it, which stays as it is.
    var shown = context.findRenderObject();
    for (
      var list = Scrollable.maybeOf(context);
      list != null && shown != null;
      list = Scrollable.maybeOf(list.context)
    ) {
      if (axisDirectionToAxis(list.axisDirection) == Axis.vertical) {
        await list.position.ensureVisible(
          shown,
          alignment: 0.4,
          duration: scroll,
          curve: Motion.curveMove,
        );
        return;
      }
      shown = list.context.findRenderObject();
    }
  }
}

/// Where [key]'s widget is on the screen, or null when it is not laid out.
/// Only between frames: within one, a widget on its way out is still found
/// by its key, and asking it where it is fails.
Rect? _rectOf(GlobalKey key) {
  final box = key.currentContext?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Where the widget of a step was when the tour last measured it, between
/// frames: after each frame, and as the light comes to the step. The
/// package reads it on every build of the tour, in place of the widget:
/// the app builds the tour again whenever a route comes or goes, and the
/// package then measures its step, still the step before while the light
/// moves on. Given the key, it ended the whole tour when that widget was
/// not there, or on its way out, as the chart of a sheet the tour just
/// closed.
///
/// Without a widget on screen, the place is [away]: the light finds
/// nothing there, and the card waits in the middle of the screen.
class _Place extends TargetPosition {
  _Place(this.away) : super(away.size, away.topLeft);

  final Rect away;

  /// Where the widget was, or null when it was not on screen.
  Rect? rect;

  @override
  Size get size => (rect ?? away).size;

  @override
  Offset get offset => (rect ?? away).topLeft;
}

/// A step as the package takes it: the light around the [place] the tour
/// measured, never the key (see [_Place]), with rounded corners.
///
/// The corners keep within half the shortest side of the light: the
/// package draws each corner as an arc of twice the radius, and a larger
/// one, as 999 for a round widget, draws no light at all.
class _Focus extends TargetFocus {
  _Focus({
    required super.identify,
    required this.place,
    required double radius,
    required List<TargetContent> contents,
  }) : _radius = radius,
       super(
         targetPosition: place,
         shape: ShapeLightFocus.RRect,
         // Only the buttons of the card go on: a tap that lands next to
         // them, on the dark or on the lit widget, is not an answer.
         enableOverlayTab: false,
         enableTargetTab: false,
         contents: contents,
       );

  /// The room the light leaves around the widget, both sides together.
  static const double padding = 10;

  final _Place place;
  final double _radius;

  @override
  double get radius {
    final rect = place.rect;
    if (rect == null) return _radius;
    return math.min(_radius, (rect.shortestSide + padding) / 2);
  }
}

bool _same(Rect? a, Rect? b) => a == null || b == null
    ? a == b
    : (a.left - b.left).abs() < 0.5 &&
          (a.top - b.top).abs() < 0.5 &&
          (a.width - b.width).abs() < 0.5 &&
          (a.height - b.height).abs() < 0.5;

/// The card of a step, next to its widget, on the side with more room:
/// below it down to the bottom of the screen, or above it up to "Skip",
/// as far from it as the light reaches. It is laid out again whenever the
/// tour measures the widget again. Without a widget on screen, the card
/// waits in the middle.
class _StepCard extends StatelessWidget {
  const _StepCard({required this.place, required this.card});

  final _Place place;
  final Widget card;

  /// The room the light takes around the widget, and a little air.
  static const _gap = 22.0;

  /// The room of "Skip", at the top of the screen.
  static const _skipRoom = 56.0;

  @override
  Widget build(BuildContext context) {
    final rect = place.rect;
    if (rect == null) return Center(child: card);
    final media = MediaQuery.of(context);
    final height = media.size.height;
    // The card sits next to the light, not under the status bar: the safe
    // area keeps only its side margins.
    final placed = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      child: card,
    );
    final roomBelow = height - media.padding.bottom - rect.bottom - _gap;
    final roomAbove = rect.top - _gap - media.padding.top - _skipRoom;
    if (roomBelow >= roomAbove) {
      return Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: rect.bottom + _gap,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(0, roomBelow - 8),
              ),
              child: placed,
            ),
          ),
        ],
      );
    }
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: height - rect.top + _gap,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: math.max(0, roomAbove - 8)),
            child: placed,
          ),
        ),
      ],
    );
  }
}
