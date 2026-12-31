import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/support/domain/service_company.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/in_card_action_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/explorer/explorer_page.dart';
import 'package:mooze_mobile/shared/explorer/open_explorer_page.dart';

/// The explorer links of an operation through SideShift, for the links of
/// its details panel: what SideShift paid ([payout]), then what the wallet
/// paid ([deposit]).
///
/// While SideShift has not paid yet ([waiting]), the first link shows
/// dimmed and says when it will work, so the user knows where to follow the
/// money. A transaction without a page has no link.
List<Widget> crossChainExplorerLinks(
  BuildContext context, {
  required String payoutLabel,
  required ExplorerPage? payout,
  required bool waiting,
  required String depositLabel,
  required ExplorerPage? deposit,
}) {
  final t = AppLocalizations.of(context);
  Widget link(String label, ExplorerPage page) => InCardActionButton(
    label: label,
    subtitle: page.name,
    icon: Icons.travel_explore_rounded,
    onPressed: () => openExplorerPage(context, page),
  );
  return [
    if (payout != null)
      link(payoutLabel, payout)
    else if (waiting)
      InCardActionButton(
        label: payoutLabel,
        subtitle: t.explorer_follow_waiting(
          ServiceCompany.sideshift.displayName,
        ),
        icon: Icons.travel_explore_rounded,
        onPressed: null,
      ),
    if (deposit != null) link(depositLabel, deposit),
  ];
}
