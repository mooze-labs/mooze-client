import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_withdrawal_record.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_send_providers.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_hub_tour.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_operation_list.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_primary_action_cards.dart';
import 'package:mooze_mobile/features/pix/receive_pix/data/models/pix_status_event.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/pix/shared/data/services/pix_onboarding_service.dart';
import 'package:mooze_mobile/features/pix/shared/di/providers/pix_onboarding_service_provider.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/first_time_pix_sheet.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_limits_info_sheet.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/swap_tour.dart';
import 'package:mooze_mobile/features/wallet/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';

import '../../../../shared/fake_core_sync_helpers.dart';
import '../../../../support/device_check_fakes.dart';
import '../../../../support/pump_app.dart';

/// The deposits of mooze-core, as the shell around the tabs follows them.
class _QuietDeposits extends Fake implements PixRepository {
  @override
  Stream<PixStatusEvent> get statusUpdates => const Stream.empty();
}

/// The first-access notices: seen before, or shown now and accepted.
class _Onboarding implements PixOnboardingService {
  _Onboarding({required this.seen});

  bool seen;

  @override
  Future<bool> hasSeenFirstTimeDialog() async => seen;

  @override
  Future<void> markFirstTimeDialogAsSeen() async => seen = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The guided tour of the Pix hub: it shows once, on the first visit, after
/// the first-access notices, when the tab stands still; it walks receive,
/// send, deposit, the camera, a Pix in progress when there is one, the
/// other ways to pay and the limits; "How it works" shows it again; leaving
/// the tab closes it unseen.
void main() {
  useCoreSyncHelpers();
  final t = lookupAppLocalizations(const Locale('pt'));

  final record = PixWithdrawalRecord(
    id: 'w-1',
    createdAt: DateTime.utc(2026, 10, 24, 12),
    payoutAmountInCents: 4590,
    depositAmountInCents: 4689,
    depositAmountSats: 4689000000,
    depositAddress: 'lq1qqdeposit',
    expiresAt: DateTime.utc(2026, 10, 24, 12, 30),
    maskedKey: 'a***@exemplo.com.br',
    fundingStatus: PixFundingStatus.uncertain,
  );

  /// The real tabs of the app at the Pix tab. [noticesSeen] false shows the
  /// first-access notices first; [pending] adds a Pix send in progress.
  Future<TestApp> open(
    WidgetTester tester, {
    bool seen = false,
    bool noticesSeen = true,
    bool pending = false,
  }) async {
    final app = await pumpApp(
      tester,
      routes: buildWalletRoutes(devRoutesEnabled: false),
      initialLocation: '/pix',
      // The test font is wider than the app's.
      size: const Size(600, 900),
      preferences: {
        if (seen) GuidedTourSeen.prefsKeyOf(PixHubTour.id): true,
        // The Swap tab has a tour of its own, seen here.
        GuidedTourSeen.prefsKeyOf(SwapTour.id): true,
      },
      overrides: [
        deviceCheckOverride(fakeDeviceCheck()),
        pixRepositoryProvider.overrideWithValue(_QuietDeposits()),
        v2.syncStateProvider.overrideWith((ref) => const Stream.empty()),
        pixOnboardingServiceProvider.overrideWithValue(
          _Onboarding(seen: noticesSeen),
        ),
        pixPendingWithdrawalSyncProvider.overrideWith((ref) async {}),
        pixPendingWithdrawalsProvider.overrideWith((ref) {
          ref.watch(pixPendingWithdrawalSyncProvider);
          return pending ? [record] : const [];
        }),
      ],
    );
    await app.settle(tester, frames: 20);
    return app;
  }

  bool seen(TestApp app) => app.read(guidedTourSeenProvider(PixHubTour.id));

  /// [text] on the card of the tour. The titles name the buttons they
  /// point at, so the page shows the same words.
  Finder inCard(String text) => find.descendant(
    of: find.byType(GuidedTourCard),
    matching: find.text(text),
  );

  /// Whether the card of the tour sits next to [widget], above or below it,
  /// as far from it as the light reaches.
  void expectCardBy(WidgetTester tester, Finder widget) {
    final target = tester.getRect(widget);
    final card = tester.getRect(find.byType(GuidedTourCard));
    final below = (card.top - (target.bottom + 22)).abs() < 2;
    final above = (card.bottom - (target.top - 22)).abs() < 2;
    expect(below || above, isTrue, reason: 'card $card by $target');
  }

  Finder listOf(String row) => find.ancestor(
    of: find.text(row),
    matching: find.byType(PixOperationList),
  );

  Future<void> next(WidgetTester tester, TestApp app) async {
    await tester.tap(find.text(t.common_next));
    await app.settle(tester, frames: 20);
  }

  testWidgets('on the first visit, once the tab stands still, the tour '
      'starts from Receive', (tester) async {
    final app = await open(tester);

    expect(inCard(t.pix_hub_tour_receive_title), findsOneWidget);
    expect(find.text(t.guided_tour_progress(1, 6)), findsOneWidget);
    expect(seen(app), isFalse);
    await app.close(tester);
  });

  testWidgets('a tour seen before does not start again', (tester) async {
    final app = await open(tester, seen: true);

    expect(inCard(t.pix_hub_tour_receive_title), findsNothing);
    await app.close(tester);
  });

  testWidgets('it walks the cards, the camera, the other ways to pay and the '
      'limits, each card by its widget; the last step ends it seen', (
    tester,
  ) async {
    final app = await open(tester);

    final steps = [
      (t.pix_hub_tour_receive_title, find.byType(PixHighlightActionCard)),
      (
        t.pix_hub_tour_send_title,
        find.widgetWithText(PixCompactActionCard, t.pix_hub_shortcut_send),
      ),
      (
        t.pix_hub_tour_deposit_title,
        find.widgetWithText(PixCompactActionCard, t.pix_hub_shortcut_deposit),
      ),
      (
        t.pix_hub_tour_scan_title,
        // The button with its touch area, around its circle.
        find.ancestor(
          of: find.byTooltip(t.pix_hub_action_pay_qr),
          matching: find.byType(IconButton),
        ),
      ),
      (t.pix_hub_tour_operations_title, listOf(t.pix_hub_action_pay_key)),
      (t.pix_hub_tour_preferences_title, listOf(t.pix_hub_preferences_limits)),
    ];
    for (final (i, (title, widget)) in steps.indexed) {
      if (i > 0) await next(tester, app);
      expect(inCard(title), findsOneWidget);
      expectCardBy(tester, widget);
    }
    expect(find.text(t.guided_tour_progress(6, 6)), findsOneWidget);
    // The limits sit low on the hub: the list scrolled them into view.
    final limits = tester.getRect(find.text(t.pix_hub_preferences_limits));
    expect(limits.bottom, lessThan(900));

    await tester.tap(find.text(t.common_understood));
    await app.settle(tester, frames: 20);
    expect(inCard(t.pix_hub_tour_preferences_title), findsNothing);
    expect(seen(app), isTrue);
    await app.close(tester);
  });

  testWidgets('a Pix in progress joins the tour, after the camera', (
    tester,
  ) async {
    final app = await open(tester, pending: true);
    for (var i = 0; i < 4; i++) {
      await next(tester, app);
    }

    expect(inCard(t.pix_hub_tour_pending_title), findsOneWidget);
    expect(find.text(t.guided_tour_progress(5, 7)), findsOneWidget);
    expectCardBy(
      tester,
      find.ancestor(
        of: find.textContaining('a***@exemplo.com.br'),
        matching: find.byType(PixOperationList),
      ),
    );
    await app.close(tester);
  });

  testWidgets('on the first access, the tour waits for the terms and the '
      'limits notice, and comes once they are gone', (tester) async {
    final app = await open(tester, noticesSeen: false);
    Future<void> read() => app.settle(tester, frames: 80);

    expect(find.byType(FirstTimePixSheet), findsOneWidget);
    expect(inCard(t.pix_hub_tour_receive_title), findsNothing);
    await read();
    await tester.tap(find.text('Compreendo e aceito'));
    await app.settle(tester, frames: 20);

    expect(find.byType(PixLimitsInfoSheet), findsOneWidget);
    expect(inCard(t.pix_hub_tour_receive_title), findsNothing);
    await read();
    await tester.tap(find.text(t.common_understood));
    await app.settle(tester, frames: 20);

    expect(find.byType(PixLimitsInfoSheet), findsNothing);
    expect(inCard(t.pix_hub_tour_receive_title), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('without the terms accepted, no tour shows', (tester) async {
    final app = await open(tester, noticesSeen: false);
    expect(find.byType(FirstTimePixSheet), findsOneWidget);

    // As the back button: the notice closes without an answer.
    Navigator.of(tester.element(find.byType(FirstTimePixSheet))).pop();
    await app.settle(tester, frames: 20);

    expect(find.byType(FirstTimePixSheet), findsNothing);
    expect(inCard(t.pix_hub_tour_receive_title), findsNothing);

    // Nor when the tab comes to rest again, after a short drag.
    await tester.drag(find.byType(PageView), const Offset(-60, 0));
    await app.settle(tester, frames: 20);
    expect(inCard(t.pix_hub_tour_receive_title), findsNothing);
    await app.close(tester);
  });

  testWidgets('"How it works" in the info sheet shows the tour again', (
    tester,
  ) async {
    final app = await open(tester, seen: true);

    await tester.tap(find.byTooltip(t.pix_hub_info_title));
    await app.settle(tester, frames: 20);
    await tester.tap(find.text(t.guided_tour_show_again));
    await app.settle(tester, frames: 20);

    expect(inCard(t.pix_hub_tour_receive_title), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a page over the hub, as a payment link, closes it unseen', (
    tester,
  ) async {
    final app = await open(tester);
    expect(inCard(t.pix_hub_tour_receive_title), findsOneWidget);

    app.router.push('/pix/fees');
    await app.settle(tester, frames: 20);

    expect(inCard(t.pix_hub_tour_receive_title), findsNothing);
    expect(find.text(t.guided_tour_skip), findsNothing);
    expect(seen(app), isFalse);
    await app.close(tester);
  });

  testWidgets('leaving the tab closes it unseen, and the next visit shows it '
      'again', (tester) async {
    final app = await open(tester);
    await next(tester, app);
    expect(inCard(t.pix_hub_tour_send_title), findsOneWidget);

    app.router.go('/swap');
    await app.settle(tester, frames: 20);
    expect(inCard(t.pix_hub_tour_send_title), findsNothing);
    expect(find.text(t.guided_tour_skip), findsNothing);
    expect(seen(app), isFalse);

    app.router.go('/pix');
    await app.settle(tester, frames: 20);
    expect(inCard(t.pix_hub_tour_receive_title), findsOneWidget);
    await app.close(tester);
  });
}
