import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/swap/data/models.dart';
import 'package:mooze_mobile/features/swap/data/services/swap_onboarding_service.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/di/providers/swap_repository_provider.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_screen.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/swap_tour.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/fiat_price_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/routes.dart'
    show PageVisibilityProvider;
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
import 'package:mooze_mobile/shared/prices/models.dart' show Currency;
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../shared/fake_core_sync_helpers.dart';
import '../../../support/fake_peg_orchestrator.dart';
import '../../../support/fake_swap_repository.dart';
import 'fixed_fee_provider.dart';

/// Index of the Swap tab in the main pager.
const _swapPage = 3.0;

/// The guided tour of the swap screen: it starts by itself on the first
/// visit, once the Swap tab stands still; it only shows; it ends seen by
/// its last step or by "Skip"; leaving the tab closes it unseen; the help
/// button shows it again.
void main() {
  useCoreSyncHelpers();
  final t = lookupAppLocalizations(const Locale('pt'));

  late _Swaps swaps;
  late ValueNotifier<double> page;
  late ProviderContainer container;

  setUp(() {
    swaps = _Swaps();
    page = ValueNotifier(0);
  });

  /// The swap screen in the main pager at [at], or alone without the pager.
  /// [seen] marks the tour seen before.
  Future<void> open(
    WidgetTester tester, {
    double at = _swapPage,
    bool inPager = true,
    bool seen = false,
  }) async {
    SharedPreferences.setMockInitialValues({
      SwapOnboardingService.btcLbtcSwapWarningKey: true,
      if (seen) GuidedTourSeen.prefsKeyOf(SwapTour.id): true,
    });
    final prefs = await SharedPreferences.getInstance();
    // Wide: the test font draws each glyph as a full square.
    tester.view.physicalSize = const Size(900 * 3, 2868);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    page.value = at;
    const screen = SwapScreen();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          swapRepositoryProvider.overrideWith((ref) async => swaps),
          pegOrchestratorProvider.overrideWithValue(FakePegOrchestrator()),
          pegLimitsProvider.overrideWith((ref) async => testPegLimits),
          bitcoinFeeServiceProvider.overrideWithValue(
            FixedFeeProvider().service,
          ),
          balanceProvider.overrideWith(
            (ref, asset) async => Right(BigInt.from(1000000000)),
          ),
          fiatPriceProvider.overrideWith((ref, asset) async => const Right(1)),
          isUsingCacheProvider.overrideWith((ref) => ref.watch(_offline)),
          operationsRepositoryProvider.overrideWithValue(_NoOperations()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('pt'),
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: inPager
              ? PageVisibilityProvider(
                  currentPage: ValueNotifier(_swapPage.round()),
                  pageFloat: page,
                  child: screen,
                )
              : screen,
        ),
      ),
    );
    container = ProviderScope.containerOf(
      tester.element(find.byType(SwapScreen)),
    );
    await settle(tester);
  }

  /// The pager slides to [to].
  Future<void> slide(WidgetTester tester, double to) async {
    page.value = to;
    await settle(tester);
  }

  bool seen() => container.read(guidedTourSeenProvider(SwapTour.id));

  Finder showAgain() => find.byTooltip(t.guided_tour_show_again);

  /// The widget the tour step [name] points at, by the label of its key.
  Finder tourTarget(String name) => find.byWidgetPredicate(
    (widget) => '${widget.key}'.contains('swap_tour.$name]'),
  );

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text(t.common_next));
    await settle(tester);
  }

  testWidgets('on the first visit, once the Swap tab stands still, the '
      'tour points at what you send', (tester) async {
    await open(tester, at: 2);
    expect(find.text(t.swap_tour_send_title), findsNothing);

    // Halfway in: the tab is on its way, the tour waits.
    await slide(tester, 2.5);
    expect(find.text(t.swap_tour_send_title), findsNothing);

    await slide(tester, _swapPage);
    expect(find.text(t.swap_tour_send_title), findsOneWidget);
    expect(find.text(t.guided_tour_progress(1, 5)), findsOneWidget);
    expect(seen(), isFalse);
  });

  testWidgets('it goes through five steps, and the last one ends it: seen, '
      'and it does not start again', (tester) async {
    await open(tester);

    expect(find.text(t.swap_tour_send_title), findsOneWidget);
    await next(tester);
    expect(find.text(t.swap_tour_reverse_title), findsOneWidget);
    await next(tester);
    expect(find.text(t.swap_tour_receive_title), findsOneWidget);
    await next(tester);
    expect(find.text(t.swap_tour_fiat_title('brl')), findsOneWidget);
    await next(tester);
    expect(find.text(t.swap_tour_review_title), findsOneWidget);
    expect(find.text(t.guided_tour_progress(5, 5)), findsOneWidget);

    await tester.tap(find.text(t.common_understood));
    await settle(tester);
    expect(find.text(t.swap_tour_review_title), findsNothing);
    expect(seen(), isTrue);

    await slide(tester, 2);
    await slide(tester, _swapPage);
    expect(find.text(t.swap_tour_send_title), findsNothing);
  });

  testWidgets('"Skip" ends it seen too', (tester) async {
    await open(tester);
    await next(tester);

    await tester.tap(find.text(t.guided_tour_skip));
    await settle(tester);

    expect(find.text(t.swap_tour_reverse_title), findsNothing);
    expect(seen(), isTrue);
  });

  testWidgets('a tour seen before does not start', (tester) async {
    await open(tester, seen: true);

    expect(find.text(t.swap_tour_send_title), findsNothing);
  });

  testWidgets('leaving the tab closes it unseen, and the next visit shows it '
      'again', (tester) async {
    await open(tester);
    await next(tester);
    expect(find.text(t.swap_tour_reverse_title), findsOneWidget);

    await slide(tester, 2);
    expect(find.text(t.swap_tour_reverse_title), findsNothing);
    expect(seen(), isFalse);

    await slide(tester, _swapPage);
    expect(find.text(t.swap_tour_send_title), findsOneWidget);
  });

  testWidgets('a page pushed over the tab, as a payment link, closes it '
      'unseen', (tester) async {
    await open(tester);
    expect(find.text(t.swap_tour_send_title), findsOneWidget);

    unawaited(
      Navigator.of(tester.element(find.byType(SwapScreen))).push(
        MaterialPageRoute<void>(builder: (_) => const Text('payment link')),
      ),
    );
    await settle(tester);

    expect(find.text(t.swap_tour_send_title), findsNothing);
    expect(find.text(t.guided_tour_skip), findsNothing);
    expect(seen(), isFalse);
  });

  group('while it shows, no status moves the widgets it points at', () {
    testWidgets('going offline shows no pill next to the app currency '
        'switch until the tour ends', (tester) async {
      await open(tester);
      final switchAt = tester.getRect(tourTarget('fiat'));

      container.read(_offline.notifier).state = true;
      await settle(tester);

      expect(find.text('Offline'), findsNothing);
      expect(tester.getRect(tourTarget('fiat')), switchAt);
      for (var i = 0; i < 3; i++) {
        await next(tester);
      }
      expect(find.text(t.swap_tour_fiat_title('brl')), findsOneWidget);
      expect(tester.getRect(tourTarget('fiat')), switchAt);

      await tester.tap(find.text(t.guided_tour_skip));
      await settle(tester);
      expect(find.text('Offline'), findsOneWidget);
    });

    testWidgets('an offline pill already up goes away while it shows, and '
        'the switch is in its place before the light comes', (tester) async {
      await open(tester, seen: true);
      container.read(_offline.notifier).state = true;
      await settle(tester);
      expect(find.text('Offline'), findsOneWidget);

      await tester.tap(showAgain());
      await settle(tester);
      expect(find.text('Offline'), findsNothing);
      final switchAt = tester.getRect(tourTarget('fiat'));
      for (var i = 0; i < 3; i++) {
        await next(tester);
      }
      expect(tester.getRect(tourTarget('fiat')), switchAt);
    });

    testWidgets('a SideSwap error shows no banner over the Swap button until '
        'the tour ends', (tester) async {
      final markets = Completer<Either<String, List<SideswapMarket>>>();
      swaps.marketsLater = markets;
      await open(tester);
      final buttonAt = tester.getRect(tourTarget('review'));

      markets.complete(const Left('SideSwap is down'));
      await settle(tester);

      expect(find.byIcon(Icons.error_outline), findsNothing);
      expect(tester.getRect(tourTarget('review')), buttonAt);

      await tester.tap(find.text(t.guided_tour_skip));
      await settle(tester);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
    });
  });

  for (final (currency, words) in [
    (Currency.brl, 'Digitar em reais'),
    (Currency.usd, 'Digitar em dólares'),
  ]) {
    testWidgets('the switch step names the app currency in words: $words', (
      tester,
    ) async {
      await open(tester, seen: true);
      await container
          .read(currencyControllerProvider.notifier)
          .setCurrency(currency);
      await settle(tester);

      await tester.tap(showAgain());
      await settle(tester);
      for (var i = 0; i < 3; i++) {
        await next(tester);
      }

      expect(find.text(words), findsOneWidget);
    });
  }

  testWidgets('the help button shows it again once seen', (tester) async {
    await open(tester, seen: true);

    await tester.tap(showAgain());
    await settle(tester);

    expect(find.text(t.swap_tour_send_title), findsOneWidget);
  });

  testWidgets('it only shows: a tap on each widget in the light does '
      'nothing, and nothing is typed, reversed or quoted; only "Next" goes '
      'on', (tester) async {
    await open(tester);

    // MAX in the card of what you send, the reverse circle, the card of
    // what you receive, the switch of the app currency, the Swap button.
    final steps = [
      (t.swap_tour_send_title, find.text(t.common_max)),
      (t.swap_tour_reverse_title, tourTarget('reverse')),
      (t.swap_tour_receive_title, tourTarget('receive')),
      (t.swap_tour_fiat_title('brl'), find.byType(Switch)),
      (t.swap_tour_review_title, tourTarget('review')),
    ];
    for (final (i, (title, target)) in steps.indexed) {
      await tester.tapAt(tester.getCenter(target));
      await settle(tester);
      expect(find.text(title), findsOneWidget);
      await tester.tap(
        find.text(i == steps.length - 1 ? t.common_understood : t.common_next),
      );
      await settle(tester);
    }

    expect(find.text(t.swap_tour_review_title), findsNothing);
    expect(seen(), isTrue);
    expect(swaps.asked, isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    // Depix is still sent and L-BTC received: the reverse did not run.
    expect(
      tester.getTopLeft(find.text(Asset.depix.ticker).first).dy,
      lessThan(tester.getTopLeft(find.text(Asset.lbtc.ticker).first).dy),
    );
  });

  testWidgets('outside the main pager it never starts by itself', (
    tester,
  ) async {
    await open(tester, inPager: false);

    expect(find.text(t.swap_tour_send_title), findsNothing);
    expect(seen(), isFalse);
  });
}

/// Pumps frames for the debounce, the quote and the light of the tour. The
/// screen animates without end, so `pumpAndSettle` would not return.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Whether the app runs on cached prices, offline: the screen shows its
/// offline pill then.
final _offline = StateProvider<bool>((ref) => false);

/// SideSwap with the Depix and USDt markets of L-BTC, keeping the amount of
/// every quote asked.
class _Swaps extends FakeSwapRepository {
  _Swaps()
    : super([
        market(base: Asset.lbtc.id, quote: Asset.depix.id, feeAsset: 'Base'),
        market(base: Asset.lbtc.id, quote: Asset.usdt.id, feeAsset: 'Base'),
      ]);

  final asked = <BigInt>[];

  /// When set, the markets come when the test completes it, as from a
  /// slow or failing SideSwap.
  Completer<Either<String, List<SideswapMarket>>>? marketsLater;

  @override
  TaskEither<String, List<SideswapMarket>> getMarkets() {
    final later = marketsLater;
    if (later == null) return super.getMarkets();
    return TaskEither(() => later.future);
  }

  @override
  Future<Either<String, Stream<QuoteResponse>>> startQuote({
    required String sendAsset,
    required String receiveAsset,
    required BigInt amount,
  }) {
    asked.add(amount);
    return super.startQuote(
      sendAsset: sendAsset,
      receiveAsset: receiveAsset,
      amount: amount,
    );
  }
}

class _NoOperations implements OperationsRepository {
  @override
  Future<List<OutgoingOperation>> list() async => const [];

  @override
  Future<List<OutgoingOperation>> check(ChainId wallet) async => const [];

  @override
  Future<OutgoingOperation> rebroadcast(String localId) =>
      throw UnimplementedError();

  @override
  Future<int> unreadableCount() async => 0;
}
