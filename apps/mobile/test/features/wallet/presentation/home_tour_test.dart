import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' show Right;
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/features/pix/receive_pix/data/models/pix_status_event.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/swap_tour.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/wallet_total_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/asset_market/asset_market_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/holding_asset/portfolio_history_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/home_tour.dart';
import 'package:mooze_mobile/features/wallet/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../shared/fake_core_sync_helpers.dart';
import '../../../support/device_check_fakes.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';

/// The deposits of mooze-core, as the shell around the tabs follows them.
class _QuietDeposits extends Fake implements PixRepository {
  @override
  Stream<PixStatusEvent> get statusUpdates => const Stream.empty();
}

/// The guided tour of the home: it shows once after a new wallet, when the
/// home stands still; it walks the balance, receive and send, the assets
/// with the price of one, the transactions, the notices and the recovery
/// phrase; the sheets it opens close as it goes on; leaving the tab closes
/// it unseen.
void main() {
  useCoreSyncHelpers();
  final t = lookupAppLocalizations(const Locale('pt'));

  /// The real tabs of the app at the home, after a new wallet when [due],
  /// with the tour seen before when [seen].
  Future<TestApp> open(
    WidgetTester tester, {
    bool due = true,
    bool seen = false,
    bool rooted = false,
    double? change,
  }) async {
    PackageInfo.setMockInitialValues(
      appName: 'Mooze',
      packageName: 'app.mooze',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final wallet = await FakeWallet.connect();
    final app = await pumpApp(
      tester,
      routes: buildWalletRoutes(devRoutesEnabled: false),
      initialLocation: '/home',
      wallet: wallet,
      // The test font is wider than the app's.
      size: const Size(600, 900),
      preferences: {
        if (due) GuidedTourDue.prefsKeyOf(HomeTour.id): true,
        if (seen) GuidedTourSeen.prefsKeyOf(HomeTour.id): true,
        // The Swap tab has a tour of its own, seen here.
        GuidedTourSeen.prefsKeyOf(SwapTour.id): true,
      },
      overrides: [
        deviceCheckOverride(fakeDeviceCheck(rooted: rooted)),
        pixRepositoryProvider.overrideWithValue(_QuietDeposits()),
        v2.syncStateProvider.overrideWith((ref) => const Stream.empty()),
        if (change != null)
          totalWalletVariationProvider.overrideWithValue(
            AsyncData(Right(change)),
          ),
      ],
    );
    await app.settle(tester, frames: 20);
    return app;
  }

  bool seen(TestApp app) => app.read(guidedTourSeenProvider(HomeTour.id));
  bool due(TestApp app) => app.read(guidedTourDueProvider(HomeTour.id));

  Future<void> next(WidgetTester tester, TestApp app) async {
    await tester.tap(find.text(t.common_next));
    await app.settle(tester, frames: 20);
  }

  testWidgets('after a new wallet, the home shows its tour once it stands '
      'still, from the balance', (tester) async {
    final app = await open(tester);

    expect(find.text(t.home_tour_balance_title), findsOneWidget);
    expect(seen(app), isFalse);
    await app.close(tester);
  });

  testWidgets('without a new wallet, as after an update, no tour shows', (
    tester,
  ) async {
    final app = await open(tester, due: false);

    expect(find.text(t.home_tour_balance_title), findsNothing);
    await app.close(tester);
  });

  testWidgets('a tour seen before does not show again', (tester) async {
    final app = await open(tester, seen: true);

    expect(find.text(t.home_tour_balance_title), findsNothing);
    await app.close(tester);
  });

  testWidgets('it walks the home and the price of an asset, whose sheet '
      'opens and closes; the last step ends it seen and no longer due', (
    tester,
  ) async {
    final app = await open(tester);

    expect(find.text(t.home_tour_balance_title), findsOneWidget);
    // A new wallet has no change to tell: no chip, no history.
    await next(tester, app);
    expect(find.text(t.home_tour_actions_title), findsOneWidget);
    await next(tester, app);
    expect(find.text(t.home_tour_assets_title), findsOneWidget);
    expect(find.byType(AssetMarketSheet), findsNothing);

    await next(tester, app);
    expect(find.text(t.home_tour_market_title), findsOneWidget);
    expect(find.byType(AssetMarketSheet), findsOneWidget);

    await next(tester, app);
    expect(find.text(t.home_tour_transactions_title), findsOneWidget);
    expect(find.byType(AssetMarketSheet), findsNothing);
    await next(tester, app);
    expect(find.text(t.home_tour_status_title), findsOneWidget);
    await next(tester, app);
    expect(find.text(t.home_tour_phrase_title), findsOneWidget);
    expect(find.text(t.guided_tour_progress(7, 7)), findsOneWidget);

    await tester.tap(find.text(t.common_understood));
    await app.settle(tester, frames: 20);
    expect(find.text(t.home_tour_phrase_title), findsNothing);
    expect(seen(app), isTrue);
    expect(due(app), isFalse);
    await app.close(tester);
  });

  testWidgets('with a change to tell, the chip and its history join the '
      'tour, and the history sheet closes as it goes on', (tester) async {
    final app = await open(tester, change: 3.2);

    await next(tester, app);
    expect(find.text(t.home_tour_change_title), findsOneWidget);
    await next(tester, app);
    expect(find.text(t.home_tour_history_title), findsOneWidget);
    expect(find.byType(PortfolioHistorySheet), findsOneWidget);

    await next(tester, app);
    expect(find.text(t.home_tour_actions_title), findsOneWidget);
    expect(find.byType(PortfolioHistorySheet), findsNothing);
    expect(find.text(t.guided_tour_progress(4, 9)), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a route that comes and goes as the history sheet closes '
      'leaves the tour going, unseen', (tester) async {
    final app = await open(tester, change: 3.2);
    await next(tester, app);
    await next(tester, app);
    expect(find.byType(PortfolioHistorySheet), findsOneWidget);

    await tester.tap(find.text(t.common_next));
    // Frames of a phone, until the sheet is gone.
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(PortfolioHistorySheet).evaluate().isEmpty) break;
    }
    expect(find.byType(PortfolioHistorySheet), findsNothing);
    // As a notice of the app right then: the app builds the tour again.
    final root = app.router.routerDelegate.navigatorKey.currentState!;
    root.push(
      PageRouteBuilder<void>(
        opaque: false,
        pageBuilder: (_, _, _) => const SizedBox(),
      ),
    );
    root.pop();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(find.text(t.home_tour_actions_title), findsOneWidget);
    expect(seen(app), isFalse);
    await app.close(tester);
  });

  testWidgets('"Skip" on a sheet step closes the sheet and ends the tour '
      'seen', (tester) async {
    final app = await open(tester);
    for (var i = 0; i < 3; i++) {
      await next(tester, app);
    }
    expect(find.byType(AssetMarketSheet), findsOneWidget);

    await tester.tap(find.text(t.guided_tour_skip));
    await app.settle(tester, frames: 20);

    expect(find.byType(AssetMarketSheet), findsNothing);
    expect(find.text(t.home_tour_market_title), findsNothing);
    expect(seen(app), isTrue);
    await app.close(tester);
  });

  testWidgets('leaving the home closes it unseen, and the next visit shows '
      'it again', (tester) async {
    final app = await open(tester);
    await next(tester, app);
    expect(find.text(t.home_tour_actions_title), findsOneWidget);

    // The tab next to it: the pager keeps the home built, so only the
    // home itself can close its tour.
    app.router.go('/asset');
    await app.settle(tester, frames: 20);
    expect(find.text(t.home_tour_actions_title), findsNothing);
    expect(find.text(t.guided_tour_skip), findsNothing);
    expect(seen(app), isFalse);

    app.router.go('/home');
    await app.settle(tester, frames: 20);
    expect(find.text(t.home_tour_balance_title), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('leaving the home with the price sheet of the tour up closes '
      'both, unseen', (tester) async {
    final app = await open(tester);
    for (var i = 0; i < 3; i++) {
      await next(tester, app);
    }
    expect(find.byType(AssetMarketSheet), findsOneWidget);

    app.router.go('/menu');
    await app.settle(tester, frames: 20);

    expect(tester.takeException(), isNull);
    expect(find.byType(AssetMarketSheet), findsNothing);
    expect(find.text(t.home_tour_market_title), findsNothing);
    expect(seen(app), isFalse);
    await app.close(tester);
  });

  testWidgets('a warning banner stays hidden while it shows, and comes back '
      'when it ends', (tester) async {
    final app = await open(tester, rooted: true);
    expect(find.text(t.home_tour_balance_title), findsOneWidget);
    expect(find.text(t.device_integrity_title), findsNothing);

    await tester.tap(find.text(t.guided_tour_skip));
    await app.settle(tester, frames: 20);

    expect(find.text(t.device_integrity_title), findsOneWidget);
    await app.close(tester);
  });
}
