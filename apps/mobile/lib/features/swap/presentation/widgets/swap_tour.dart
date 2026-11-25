import 'package:flutter/widgets.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';

/// The guided tour of the swap screen: the widgets it points at, and what
/// it says about each. The screen puts each key on its widget.
class SwapTour {
  /// The name of the tour, for its seen mark.
  static const id = 'swap';

  /// The card of what you send, MAX included.
  final send = GlobalKey(debugLabel: 'swap_tour.send');

  /// The circle that reverses the pair.
  final reverse = GlobalKey(debugLabel: 'swap_tour.reverse');

  /// The card of what you receive.
  final receive = GlobalKey(debugLabel: 'swap_tour.receive');

  /// The switch that types the amount in the app currency.
  final fiat = GlobalKey(debugLabel: 'swap_tour.fiat');

  /// The Swap button, which opens the summary to confirm.
  final review = GlobalKey(debugLabel: 'swap_tour.review');

  /// The steps, in the order of the screen from top to bottom, the switch
  /// of the app bar after the cards it changes. [currency] is the code of
  /// the app currency (`brl`, `usd`), which the switch types in.
  List<GuidedTourStep> steps(AppLocalizations t, {required String currency}) =>
      [
        GuidedTourStep(
          target: send,
          title: t.swap_tour_send_title,
          body: t.swap_tour_send_body,
          radius: 18,
        ),
        GuidedTourStep(
          target: reverse,
          title: t.swap_tour_reverse_title,
          body: t.swap_tour_reverse_body,
        ),
        GuidedTourStep(
          target: receive,
          title: t.swap_tour_receive_title,
          body: t.swap_tour_receive_body,
          radius: 18,
        ),
        GuidedTourStep(
          target: fiat,
          title: t.swap_tour_fiat_title(currency),
          body: t.swap_tour_fiat_body(currency),
          radius: 14,
        ),
        GuidedTourStep(
          target: review,
          title: t.swap_tour_review_title,
          body: t.swap_tour_review_body,
          radius: 8,
        ),
      ];
}
