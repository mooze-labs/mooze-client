import 'package:flutter/widgets.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';

/// The guided tour of the Pix hub: the widgets it points at, and what it
/// says about each. The hub puts each key on its widget.
class PixHubTour {
  /// The name of the tour, for its seen mark.
  static const id = 'pix_hub';

  /// The Receive card: a payment link or a QR Code for someone else.
  final receive = GlobalKey(debugLabel: 'pix_hub_tour.receive');

  /// The Send card.
  final send = GlobalKey(debugLabel: 'pix_hub_tour.send');

  /// The Deposit card: a Pix from the user's own bank account.
  final deposit = GlobalKey(debugLabel: 'pix_hub_tour.deposit');

  /// The camera button of the header, which reads a QR Code to pay.
  final scan = GlobalKey(debugLabel: 'pix_hub_tour.scan');

  /// The list of the Pix sends that wait for a final status. It shows only
  /// while there is one.
  final pending = GlobalKey(debugLabel: 'pix_hub_tour.pending');

  /// The list of the other ways to pay, the links and the history.
  final operations = GlobalKey(debugLabel: 'pix_hub_tour.operations');

  /// The list of the limits and the level.
  final preferences = GlobalKey(debugLabel: 'pix_hub_tour.preferences');

  /// The steps: the three cards, the camera above them, then the lists
  /// from the top of the hub to the bottom. The Pix sends in progress come
  /// only when their list is on screen.
  List<GuidedTourStep> steps(AppLocalizations t) {
    bool onScreen(GlobalKey key) => key.currentContext?.mounted ?? false;
    return [
      GuidedTourStep(
        target: receive,
        title: t.pix_hub_tour_receive_title,
        body: t.pix_hub_tour_receive_body,
        radius: 16,
      ),
      GuidedTourStep(
        target: send,
        title: t.pix_hub_tour_send_title,
        body: t.pix_hub_tour_send_body,
        radius: 16,
      ),
      GuidedTourStep(
        target: deposit,
        title: t.pix_hub_tour_deposit_title,
        body: t.pix_hub_tour_deposit_body,
        radius: 16,
      ),
      GuidedTourStep(
        target: scan,
        title: t.pix_hub_tour_scan_title,
        body: t.pix_hub_tour_scan_body,
        radius: 999,
      ),
      if (onScreen(pending))
        GuidedTourStep(
          target: pending,
          title: t.pix_hub_tour_pending_title,
          body: t.pix_hub_tour_pending_body,
        ),
      GuidedTourStep(
        target: operations,
        title: t.pix_hub_tour_operations_title,
        body: t.pix_hub_tour_operations_body,
      ),
      GuidedTourStep(
        target: preferences,
        title: t.pix_hub_tour_preferences_title,
        body: t.pix_hub_tour_preferences_body,
      ),
    ];
  }
}
