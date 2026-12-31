import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/features/swap/data/services/swap_onboarding_service.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/di/providers/swap_repository_provider.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_screen.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_success_screen.dart';
import 'package:mooze_mobile/features/swap/presentation/utils/post_swap_refresh.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/sideshift_swap_confirm_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/fiat_price_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/analytics/analytics.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shimmer/shimmer.dart';

import '../../../shared/fake_core_sync_helpers.dart';
import '../../../support/fake_peg_orchestrator.dart';
import '../../../support/fake_swap_repository.dart';
import '../../../support/pump_app.dart' show slideToConfirm;
import '../../cross_chain/support/fake_cross_chain.dart';
import 'fixed_fee_provider.dart';
import 'peg_rule_core_sync_helpers.dart';

/// The balances of the wallet: 0.01 BTC, 100 USDt and 1 000 DePix.
const _balances = {
  Asset.btc: 1000000,
  Asset.lbtc: 50000,
  Asset.usdt: 10000000000,
  Asset.depix: 100000000000,
};

void main() {
  useCoreSyncHelpers(const PegRuleCoreSyncHelpers());

  final t = lookupAppLocalizations(const Locale('pt'));
  final btcToUsdt = SideshiftSwapPair.of(Asset.btc, Asset.usdt)!;
  final btcToDepix = SideshiftSwapPair.of(Asset.btc, Asset.depix)!;
  final usdtToBtc = SideshiftSwapPair.of(Asset.usdt, Asset.btc)!;
  final depixToBtc = SideshiftSwapPair.of(Asset.depix, Asset.btc)!;

  late FakeSideshiftSwapRepository sideshift;
  late FakeCrossChainTracker tracker;
  late FakePegOrchestrator peg;
  late _Effects effects;

  setUp(() {
    sideshift = FakeSideshiftSwapRepository();
    tracker = FakeCrossChainTracker();
    peg = FakePegOrchestrator();
    effects = _Effects();
    SharedPreferences.setMockInitialValues({
      // The BTC / L-BTC warning was already seen.
      SwapOnboardingService.btcLbtcSwapWarningKey: true,
    });
  });

  /// The swap screen, wide enough for the confirm sheet: the test font
  /// draws each glyph as a full square.
  Future<void> open(
    WidgetTester tester, {
    List<OutgoingOperation> journal = const [],
    List<Override> overrides = const [],
    Map<Asset, int> balances = _balances,
  }) async {
    tester.view.physicalSize = const Size(600 * 3, 2868);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          swapRepositoryProvider.overrideWith(
            (ref) async => FakeSwapRepository(const []),
          ),
          pegOrchestratorProvider.overrideWithValue(peg),
          pegLimitsProvider.overrideWith((ref) async => testPegLimits),
          bitcoinFeeServiceProvider.overrideWithValue(
            FixedFeeProvider().service,
          ),
          balanceProvider.overrideWith(
            (ref, asset) async => Right(BigInt.from(balances[asset]!)),
          ),
          fiatPriceProvider.overrideWith(
            (ref, asset) async => const Right(1.0),
          ),
          isUsingCacheProvider.overrideWithValue(false),
          operationsRepositoryProvider.overrideWithValue(_Journal(journal)),
          sideshiftSwapRepositoryProvider.overrideWithValue(sideshift),
          crossChainTrackerProvider.overrideWith((ref) async => tracker),
          postSwapEffectsProvider.overrideWithValue(effects),
          ...overrides,
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('pt'),
          builder: (context, child) =>
              Theme(data: AppTheme.lightTheme(context), child: child!),
          home: const SwapScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  /// Opens the dropdown that shows [current] and picks [asset].
  Future<void> pick(WidgetTester tester, String current, String asset) async {
    await tester.tap(find.text(current).first);
    await settle(tester);
    await tester.tap(find.text(asset).last);
    await settle(tester);
  }

  Future<void> flip(WidgetTester tester) async {
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_SwapDirectionChip',
      ),
    );
    await settle(tester);
  }

  /// BTC → USDt, from the screen's Depix → L-BTC.
  Future<void> btcUsdt(WidgetTester tester) async {
    await pick(tester, 'Depix', 'BTC');
    await pick(tester, 'L-BTC', 'USDT');
  }

  Future<void> type(WidgetTester tester, String amount) async {
    await tester.enterText(find.byType(TextField).first, amount);
    await settle(tester);
  }

  final swapButton = find.ancestor(
    of: find.text('Swap'),
    matching: find.byType(PrimaryButton),
  );

  bool swapEnabled(WidgetTester tester) =>
      tester.widget<PrimaryButton>(swapButton).isEnabled;

  /// A call as the fake records it.
  String call(String operation, SideshiftSwapPair pair, [int? units]) => [
    operation,
    '${pair.from.name}->${pair.to.name}',
    ?units?.toString(),
  ].join(' ');

  Iterable<String> quotes() =>
      sideshift.calls.where((c) => c.startsWith('quote'));

  group('the new pairs', () {
    testWidgets('BTC → USDt asks SideShift for the amount typed and shows '
        'what arrives and the Bitcoin fee', (tester) async {
      await open(tester);
      await btcUsdt(tester);

      await type(tester, '100000');

      expect(quotes(), [call('quote', btcToUsdt, 100000)]);
      // 0.001 BTC at 95 120 USDt, every SideShift fee taken.
      expect(find.text('95,12'), findsOneWidget);
      expect(find.text('Taxa da rede: 1.410 sats'), findsOneWidget);
      expect(find.text('Powered by SideShift'), findsOneWidget);
      expect(find.text('Powered by sideswap.io'), findsNothing);
      expect(swapEnabled(tester), isTrue);
      expect(peg.quotes, isEmpty);
    });

    testWidgets('choosing a pair asks SideShift its permission and limits '
        'before any amount, and the quote asks them no more', (tester) async {
      await open(tester);
      await btcUsdt(tester);

      expect(sideshift.calls, ['canSwap', call('limits', btcToUsdt)]);

      await type(tester, '100000');

      expect(sideshift.calls, [
        'canSwap',
        call('limits', btcToUsdt),
        call('quote', btcToUsdt, 100000),
      ]);
    });

    testWidgets('BTC → DePix asks SideShift', (tester) async {
      await open(tester);
      await pick(tester, 'Depix', 'BTC');
      await pick(tester, 'L-BTC', 'Depix');

      await type(tester, '100000');

      expect(quotes(), [call('quote', btcToDepix, 100000)]);
      expect(find.text('500,00'), findsOneWidget);
      expect(swapEnabled(tester), isTrue);
    });

    testWidgets('USDt → BTC asks SideShift in base units of USDt', (
      tester,
    ) async {
      await open(tester);
      await btcUsdt(tester);
      await flip(tester);

      await type(tester, '10');

      expect(quotes(), [call('quote', usdtToBtc, 1000000000)]);
      // 10 USDt at 95 120 USDt the bitcoin.
      expect(find.text('10.513'), findsOneWidget);
      expect(find.text('Taxa da rede: 46 sats'), findsOneWidget);
      expect(swapEnabled(tester), isTrue);
    });

    testWidgets('DePix → BTC asks SideShift', (tester) async {
      await open(tester);
      await pick(tester, 'L-BTC', 'BTC');

      await type(tester, '100');

      expect(quotes(), [call('quote', depixToBtc, 10000000000)]);
      expect(find.text('20.000'), findsOneWidget);
      expect(swapEnabled(tester), isTrue);
    });

    testWidgets('BTC → L-BTC still goes through the peg', (tester) async {
      await open(tester);
      await pick(tester, 'Depix', 'BTC');

      await type(tester, '30000');

      expect(peg.quotes.last.amountSat, BigInt.from(30000));
      expect(sideshift.calls, isEmpty);
      expect(find.text('Powered by sideswap.io'), findsOneWidget);
      expect(find.text('Powered by SideShift'), findsNothing);
    });

    testWidgets('the info button names the company of the pair on screen', (
      tester,
    ) async {
      await open(tester);
      Future<void> expectCompany(String name, String step) async {
        await tester.tap(find.byTooltip(t.company_info_tooltip));
        await settle(tester);
        expect(find.text(t.company_info_title(name)), findsOneWidget);
        expect(find.text(step), findsOneWidget);
        await tester.tap(find.byTooltip(t.common_close));
        await settle(tester);
      }

      // Depix → L-BTC, on the market of SideSwap.
      await expectCompany('SideSwap', t.company_info_atomic_title);
      // BTC → L-BTC, the peg of SideSwap.
      await pick(tester, 'Depix', 'BTC');
      await expectCompany('SideSwap', t.company_info_convert_title('SideSwap'));
      await pick(tester, 'L-BTC', 'USDT');
      await expectCompany(
        'SideShift',
        t.company_info_convert_title('SideShift'),
      );
    });

    testWidgets('a PayJoin quote shows its fee in the asset given', (
      tester,
    ) async {
      sideshift.quoteResult = Right(
        sideshiftSwapQuote(usdtToBtc, 1000000000, assetFeeUnits: 3120000),
      );
      await open(tester);
      await btcUsdt(tester);
      await flip(tester);

      await type(tester, '10');

      expect(find.text('Taxa da rede: 0,0312 USDT'), findsOneWidget);
    });
  });

  group('on a test network', () {
    for (final network in [AppNetwork.testnet, AppNetwork.regtest]) {
      testWidgets('${network.name}: the pairs say they are closed there and '
          'ask SideShift nothing', (tester) async {
        sideshift.maxResult = const Right(500000);
        await open(
          tester,
          overrides: [appNetworkProvider.overrideWithValue(network)],
        );
        await btcUsdt(tester);

        // Said at once, before any amount.
        expect(
          find.text(t.swap_sideshift_unavailable_test_network),
          findsOneWidget,
        );
        await type(tester, '100000');
        await tester.tap(find.text('MAX'));
        await settle(tester);

        expect(
          find.text(t.swap_sideshift_unavailable_test_network),
          findsOneWidget,
        );
        expect(swapEnabled(tester), isFalse);
        expect(sideshift.calls, isEmpty);
      });
    }
  });

  group('the amount', () {
    testWidgets('below the minimum keeps Swap off and asks no quote', (
      tester,
    ) async {
      await open(tester);
      await btcUsdt(tester);

      await type(tester, '5000');

      expect(find.text('Valor mínimo: 6.206 sats'), findsOneWidget);
      expect(swapEnabled(tester), isFalse);
      expect(quotes(), isEmpty);
    });

    testWidgets('a minimum in USDt is written in USDt, rounded up', (
      tester,
    ) async {
      await open(tester);
      await btcUsdt(tester);
      await flip(tester);

      await type(tester, '4');

      expect(find.text('Valor mínimo: 5,00 USDT'), findsOneWidget);
      expect(swapEnabled(tester), isFalse);
    });

    testWidgets('above the maximum keeps Swap off and asks no quote', (
      tester,
    ) async {
      sideshift.limitsResult = const Right(
        SideshiftSwapLimits(minUnits: 6206, maxUnits: 500000, rate: '95120'),
      );
      await open(tester);
      await btcUsdt(tester);

      await type(tester, '600000');

      expect(find.text('Valor máximo: 500.000 sats'), findsOneWidget);
      expect(swapEnabled(tester), isFalse);
      expect(quotes(), isEmpty);
    });

    testWidgets('above the balance keeps Swap off and asks no quote', (
      tester,
    ) async {
      await open(tester);
      await btcUsdt(tester);

      await type(tester, '2000000');

      expect(find.text(t.swap_insufficient_balance), findsOneWidget);
      expect(swapEnabled(tester), isFalse);
      // Only what the choice of the pair asked.
      expect(sideshift.calls, ['canSwap', call('limits', btcToUsdt)]);
    });

    testWidgets('an empty wallet asks SideShift nothing, from the choice of '
        'the pair to an amount typed', (tester) async {
      await open(tester, balances: {..._balances, Asset.btc: 0});
      await btcUsdt(tester);

      await type(tester, '100000');

      expect(find.text(t.swap_insufficient_balance), findsOneWidget);
      expect(swapEnabled(tester), isFalse);
      expect(sideshift.calls, isEmpty);
    });

    testWidgets('Max of an empty wallet says so and asks neither the core '
        'nor SideShift', (tester) async {
      await open(tester, balances: {..._balances, Asset.usdt: 0});
      await btcUsdt(tester);
      await flip(tester);

      await tester.tap(find.text('MAX'));
      await settle(tester);

      expect(find.text(t.swap_insufficient_balance), findsOneWidget);
      expect(quotes(), isEmpty);
      expect(sideshift.calls, ['canSwap', call('limits', btcToUsdt)]);
    });

    testWidgets('Max asks the core its largest deposit and quotes that '
        'exact amount', (tester) async {
      sideshift.maxResult = const Right(987654);
      await open(tester);
      await btcUsdt(tester);

      await tester.tap(find.text('MAX'));
      await settle(tester);

      expect(sideshift.calls, contains(call('max', btcToUsdt)));
      expect(quotes(), [call('quote', btcToUsdt, 987654)]);
      expect(find.text('987.654'), findsOneWidget);
      expect(swapEnabled(tester), isTrue);
    });

    testWidgets('Max loads the amount received at once and a second tap '
        'asks the core nothing more', (tester) async {
      final hold = Completer<void>();
      sideshift
        ..maxHold = hold
        ..maxResult = const Right(987654);
      await open(tester);
      await btcUsdt(tester);
      expect(find.byType(Shimmer), findsNothing);

      await tester.tap(find.text('MAX'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(Shimmer), findsOneWidget);
      await tester.tap(find.text('MAX'));
      await tester.pump();

      hold.complete();
      await settle(tester);

      expect(sideshift.calls.where((c) => c.startsWith('max')), hasLength(1));
      expect(quotes(), [call('quote', btcToUsdt, 987654)]);
      expect(find.text('987.654'), findsOneWidget);
    });

    testWidgets('Max with nothing left after the fees says so', (tester) async {
      sideshift.maxResult = const Right(0);
      await open(tester);
      await btcUsdt(tester);

      await tester.tap(find.text('MAX'));
      await settle(tester);

      expect(find.text(t.swap_insufficient_balance), findsOneWidget);
      expect(quotes(), isEmpty);
      expect(swapEnabled(tester), isFalse);
    });

    testWidgets('a Max the core cannot size says why', (tester) async {
      sideshift.maxResult = const Left(
        CrossChainFailure(CrossChainErrorCode.notConnected),
      );
      await open(tester);
      await btcUsdt(tester);

      await tester.tap(find.text('MAX'));
      await settle(tester);

      expect(find.text(t.swap_sideshift_error_not_connected), findsOneWidget);
      expect(quotes(), isEmpty);
    });

    testWidgets('an amount SideShift finds low shows its minimum', (
      tester,
    ) async {
      sideshift.quoteResult = const Left(
        CrossChainFailure(CrossChainErrorCode.belowMinimum, limit: '0.002'),
      );
      await open(tester);
      await btcUsdt(tester);

      await type(tester, '100000');

      expect(find.text('Valor mínimo: 200.000 sats'), findsOneWidget);
      expect(swapEnabled(tester), isFalse);
    });

    testWidgets('a pair that is off says so and asks nothing more', (
      tester,
    ) async {
      sideshift.quoteResult = const Left(
        CrossChainFailure(CrossChainErrorCode.pairNotAllowed),
      );
      await open(tester);
      await btcUsdt(tester);

      await type(tester, '100000');
      await type(tester, '200000');

      expect(find.text(t.cross_chain_error_pair_not_allowed), findsOneWidget);
      expect(swapEnabled(tester), isFalse);
      expect(quotes(), hasLength(1));
      expect(sideshift.orders, isEmpty);
    });

    testWidgets('a refused quote says why and keeps Swap off', (tester) async {
      sideshift.quoteResult = const Left(
        CrossChainFailure(CrossChainErrorCode.unavailable),
      );
      await open(tester);
      await btcUsdt(tester);

      await type(tester, '100000');

      expect(find.text(t.cross_chain_error_unavailable), findsOneWidget);
      expect(swapEnabled(tester), isFalse);
    });
  });

  group('the confirm sheet', () {
    final sheet = find.byType(SideshiftSwapConfirmSheet);

    testWidgets('shows what arrives, the Bitcoin fee and the time left', (
      tester,
    ) async {
      await open(tester);
      await btcUsdt(tester);
      await type(tester, '100000');
      final asked = quotes().length;

      await tester.tap(swapButton);
      await settle(tester);

      expect(sheet, findsOneWidget);
      // The quote of the screen: no new one.
      expect(quotes().length, asked);
      final inSheet = find.descendant(of: sheet, matching: find.text('95,12'));
      expect(inSheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('1.410 sats')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.textContaining('Cotação válida por 14:'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Powered by SideShift')),
        findsOneWidget,
      );
      expect(
        find.text(t.swap_sideshift_fee_in_asset_note('USDT')),
        findsNothing,
      );
    });

    testWidgets('a PayJoin quote shows the fee in the asset, and why', (
      tester,
    ) async {
      sideshift.quoteResult = Right(
        sideshiftSwapQuote(usdtToBtc, 1000000000, assetFeeUnits: 3120000),
      );
      await open(tester);
      await btcUsdt(tester);
      await flip(tester);
      await type(tester, '10');

      await tester.tap(swapButton);
      await settle(tester);

      expect(
        find.descendant(of: sheet, matching: find.text('0,0312 USDT')),
        findsOneWidget,
      );
      expect(
        find.text(t.swap_sideshift_fee_in_asset_note('USDT')),
        findsOneWidget,
      );
    });

    testWidgets('confirming pays the order of the quote once, shows the '
        'swap in the history and the success', (tester) async {
      final reviews = _Reviews();
      await open(
        tester,
        overrides: [
          analyticsProvider.overrideWith(
            (ref) => AnalyticsController(
              configured: true,
              store: _Consent(),
              load: (_) async => reviews,
            ),
          ),
        ],
      );
      await ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      ).read(analyticsProvider).start();
      await btcUsdt(tester);
      await type(tester, '100000');
      await tester.tap(swapButton);
      await settle(tester);

      await slideToConfirm(tester);
      await settle(tester);

      final order = sideshift.orders.single;
      final expected = SideshiftSwapOrder.of(order.quote);
      expect(order.quote.pair, btcToUsdt);
      expect(order.quote.depositUnits, 100000);
      expect(order.quote.feeRateSatPerVByte, 10);
      expect(order.maxNetworkFeeSat, expected.maxNetworkFeeSat);
      expect(order.maxNetworkFeeSat, 2115);
      expect(order.maxAssetFeeUnits, 0);
      expect(tracker.currentSwaps.single.pair, btcToUsdt);
      expect(effects.refreshes, 1);
      expect(sheet, findsNothing);
      expect(find.byType(SwapSuccessScreen), findsOneWidget);
      expect(reviews.events, [
        ('swap_review_opened', 'sideshift'),
        ('swap_started', 'sideshift'),
        ('swap_submission_succeeded', 'sideshift'),
      ]);
    });

    testWidgets('an unknown outcome says so, never shows a success and is '
        'not paid again', (tester) async {
      sideshift.executeResult = Right(
        SideshiftSwapResult(
          transfer: sideshiftSwapTransfer(pair: btcToUsdt),
          txid: 'tx-deposit',
          outcomeUnknown: true,
          networkFeeSat: 1410,
        ),
      );
      await open(tester);
      await btcUsdt(tester);
      await type(tester, '100000');
      await tester.tap(swapButton);
      await settle(tester);

      await slideToConfirm(tester);
      await settle(tester);

      expect(find.text(t.swap_sideshift_unknown_body), findsOneWidget);
      expect(find.byType(SwapSuccessScreen), findsNothing);
      expect(sheet, findsNothing);
      // The core follows it: the history shows it.
      expect(tracker.currentSwaps, hasLength(1));
      // The amount is gone: nothing offers the same swap again.
      expect(swapEnabled(tester), isFalse);
      await tester.tap(swapButton, warnIfMissed: false);
      await settle(tester);
      expect(sheet, findsNothing);
      expect(sideshift.orders, hasLength(1));
    });

    testWidgets('a failure of unknown outcome says so and restores the '
        'tracker', (tester) async {
      sideshift.executeResult = const Left(
        CrossChainFailure(CrossChainErrorCode.outcomeUnknown),
      );
      await open(tester);
      await btcUsdt(tester);
      await type(tester, '100000');
      await tester.tap(swapButton);
      await settle(tester);

      await slideToConfirm(tester);
      await settle(tester);

      expect(find.text(t.swap_sideshift_unknown_body), findsOneWidget);
      expect(find.byType(SwapSuccessScreen), findsNothing);
      expect(tracker.restores, 1);
      expect(sideshift.orders, hasLength(1));
    });

    testWidgets('a failure that paid nothing says why', (tester) async {
      sideshift.executeResult = const Left(
        CrossChainFailure(CrossChainErrorCode.insufficientFunds),
      );
      await open(tester);
      await btcUsdt(tester);
      await type(tester, '100000');
      await tester.tap(swapButton);
      await settle(tester);

      await slideToConfirm(tester);
      await settle(tester);

      expect(find.text(t.swap_insufficient_balance), findsOneWidget);
      expect(find.byType(SwapSuccessScreen), findsNothing);
      expect(tracker.currentSwaps, isEmpty);
    });

    testWidgets('a pair turned off after the quote is not asked again', (
      tester,
    ) async {
      sideshift.executeResult = const Left(
        CrossChainFailure(CrossChainErrorCode.pairNotAllowed),
      );
      await open(tester);
      await btcUsdt(tester);
      await type(tester, '100000');
      await tester.tap(swapButton);
      await settle(tester);
      await slideToConfirm(tester);
      await settle(tester);
      expect(find.text(t.cross_chain_error_pair_not_allowed), findsOneWidget);
      final asked = quotes().length;

      await type(tester, '200000');

      expect(quotes(), hasLength(asked));
      expect(swapEnabled(tester), isFalse);
      expect(sideshift.orders, hasLength(1));
    });

    testWidgets('a double tap on Swap opens one sheet', (tester) async {
      await open(tester);
      await btcUsdt(tester);
      await type(tester, '100000');
      final at = tester.getCenter(swapButton);

      for (final pointer in [101, 102]) {
        tester.binding.handlePointerEvent(
          PointerDownEvent(pointer: pointer, position: at),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(pointer: pointer, position: at),
        );
      }
      await settle(tester);

      expect(sheet, findsOneWidget);
    });
  });

  group('while an earlier deposit is unknown', () {
    OutgoingOperation unknown(ChainId wallet) => OutgoingOperation(
      localId: 'op-1',
      kind: wallet == ChainId.bitcoin
          ? OperationKind.btcSend
          : OperationKind.liquidSend,
      wallet: wallet,
      state: OperationState.unknown,
      // As the core journals a SideShift deposit.
      blocks: const {SpendKind.crossChain},
      createdAt: DateTime(2026),
      destination: 'SideShift',
      amountSat: 1000,
      feeSat: 10,
    );

    testWidgets('a Bitcoin deposit keeps a new swap from Bitcoin off', (
      tester,
    ) async {
      await open(tester, journal: [unknown(ChainId.bitcoin)]);
      await btcUsdt(tester);
      await type(tester, '100000');

      expect(swapEnabled(tester), isFalse);
      expect(find.text(t.ops_cross_chain_unknown_body), findsOneWidget);
      await tester.tap(swapButton, warnIfMissed: false);
      await settle(tester);
      expect(find.byType(SideshiftSwapConfirmSheet), findsNothing);
    });

    testWidgets('a Liquid deposit leaves a swap from Bitcoin free', (
      tester,
    ) async {
      await open(tester, journal: [unknown(ChainId.liquid)]);
      await btcUsdt(tester);
      await type(tester, '100000');

      expect(swapEnabled(tester), isTrue);
    });

    testWidgets('a Liquid deposit keeps a new swap from USDt off', (
      tester,
    ) async {
      await open(tester, journal: [unknown(ChainId.liquid)]);
      await btcUsdt(tester);
      await flip(tester);
      await type(tester, '10');

      expect(swapEnabled(tester), isFalse);
    });
  });
}

/// The wallet updates that follow a swap, counted.
class _Effects implements PostSwapEffects {
  var refreshes = 0;

  @override
  void applyOptimisticBalance({
    required String sendAssetId,
    required int sendAmountSat,
    required String receiveAssetId,
    required int receiveAmountSat,
  }) {}

  @override
  void refresh() => refreshes++;
}

/// Consent given.
class _Consent implements ConsentStore {
  @override
  bool read() => true;

  @override
  Future<void> write(bool enabled) async {}
}

/// The swap events of the screen, with their type.
class _Reviews implements AnalyticsSink {
  final events = <(String, Object)>[];

  @override
  Future<void> capture(AnalyticsEvent event) async {
    if (event.name.startsWith('swap_')) {
      events.add((event.name, event.properties['swap_type']!));
    }
  }

  @override
  Future<void> stop() async {}
}

/// Pumps frames for the debounce, the quote and the shimmer. The screen
/// animates without end, so `pumpAndSettle` would not return.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The core journal, with fixed records.
class _Journal implements OperationsRepository {
  _Journal(this.ops);

  final List<OutgoingOperation> ops;

  @override
  Future<List<OutgoingOperation>> list() async => ops;

  @override
  Future<List<OutgoingOperation>> check(ChainId wallet) async => const [];

  @override
  Future<OutgoingOperation> rebroadcast(String localId) =>
      throw UnimplementedError();

  @override
  Future<int> unreadableCount() async => 0;
}
