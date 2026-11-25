import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/asset_market/asset_market_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/holding_asset/portfolio_history_sheet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';

/// The guided tour of the home, after a new wallet: the balance, its
/// change and history, receive and send, the assets and the price of one,
/// the transactions, the notices of the status island, and where the
/// recovery phrase is. The home puts each key on its widget.
///
/// The steps of the history and of the price open the sheet of the chip or
/// of the asset row, as a tap would, and close it when the user goes on.
class HomeTour {
  /// The name of the tour, for its due and seen marks.
  static const id = GuidedTourIds.home;

  /// The balance hero: the amount, the eye, and the change chip.
  final balance = GlobalKey(debugLabel: 'home_tour.balance');

  /// The change chip, which opens the history of the balance.
  final change = GlobalKey(debugLabel: 'home_tour.change');

  /// The chart of the history sheet.
  final history = GlobalKey(debugLabel: 'home_tour.history');

  /// The row of the actions: send, receive, swap, more.
  final actions = GlobalKey(debugLabel: 'home_tour.actions');

  /// The first asset row, which opens the market sheet of its asset.
  final asset = GlobalKey(debugLabel: 'home_tour.asset');

  /// The chart of the market sheet.
  final market = GlobalKey(debugLabel: 'home_tour.market');

  /// The header of the transactions.
  final transactions = GlobalKey(debugLabel: 'home_tour.transactions');

  /// The place of the status island, in the corner of the header. The
  /// island shows only while there is something to say.
  final status = GlobalKey(debugLabel: 'home_tour.status');

  /// Whether a sheet that the tour opened covers the home. The home then
  /// keeps the tour, where any other page on top closes it.
  bool get sheetOpen => _sheetOpen;
  bool _sheetOpen = false;

  /// The steps, from the top of the home to the bottom, then the notices
  /// at the top and the recovery phrase. The change chip shows only with a
  /// change to tell, and the asset rows only with a favorite asset: their
  /// steps come only when [change] and [asset] are on screen. [firstAsset]
  /// is the asset of the first row.
  List<GuidedTourStep> steps(AppLocalizations t, {required Asset? firstAsset}) {
    bool onScreen(GlobalKey key) => key.currentContext?.mounted ?? false;
    return [
      GuidedTourStep(
        target: balance,
        title: t.home_tour_balance_title,
        body: t.home_tour_balance_body,
      ),
      if (onScreen(change)) ...[
        GuidedTourStep(
          target: change,
          title: t.home_tour_change_title,
          body: t.home_tour_change_body,
          radius: 999,
        ),
        GuidedTourStep(
          target: history,
          title: t.home_tour_history_title,
          body: t.home_tour_history_body,
          radius: 12,
          enter: () => _openSheet(
            change,
            history,
            (origin) => showPortfolioHistorySheet(origin, chartKey: history),
          ),
          leave: () => _closeSheet(history),
        ),
      ],
      GuidedTourStep(
        target: actions,
        title: t.home_tour_actions_title,
        body: t.home_tour_actions_body,
      ),
      if (firstAsset != null && onScreen(asset)) ...[
        GuidedTourStep(
          target: asset,
          title: t.home_tour_assets_title,
          body: t.home_tour_assets_body,
          radius: 16,
        ),
        GuidedTourStep(
          target: market,
          title: t.home_tour_market_title,
          body: t.home_tour_market_body,
          radius: 12,
          enter: () => _openSheet(
            asset,
            market,
            (origin) => showAssetMarketSheet(
              origin,
              asset: firstAsset,
              chartKey: market,
            ),
          ),
          leave: () => _closeSheet(market),
        ),
      ],
      GuidedTourStep(
        target: transactions,
        title: t.home_tour_transactions_title,
        body: t.home_tour_transactions_body,
        radius: 12,
      ),
      GuidedTourStep(
        target: status,
        title: t.home_tour_status_title,
        body: t.home_tour_status_body,
      ),
      GuidedTourStep(
        title: t.home_tour_phrase_title,
        body: t.home_tour_phrase_body,
      ),
    ];
  }

  /// Opens the sheet of [origin], as a tap on it does, and waits until its
  /// [content] rests on screen.
  Future<void> _openSheet(
    GlobalKey origin,
    GlobalKey content,
    Future<void> Function(BuildContext origin) open,
  ) async {
    final context = origin.currentContext;
    if (context == null || !context.mounted) return;
    _sheetOpen = true;
    unawaited(open(context));
    await GuidedTour.untilShown(content);
  }

  Future<void> _closeSheet(GlobalKey content) async {
    await GuidedTour.closeRouteOf(content);
    _sheetOpen = false;
  }
}
