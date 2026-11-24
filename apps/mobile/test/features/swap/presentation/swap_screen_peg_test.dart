import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/features/swap/data/models.dart';
import 'package:mooze_mobile/features/swap/data/services/swap_onboarding_service.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/di/providers/swap_repository_provider.dart';
import 'package:mooze_mobile/features/swap/domain/entities/swap_failure.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/swap_execution_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/swap/domain/repositories/swap_repository.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_screen.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/btc_lbtc_confirm_bottom_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/fiat_price_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/fee_speed_selector.dart';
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

import '../../../shared/fake_core_sync_helpers.dart';
import '../../../support/fake_peg_orchestrator.dart';
import '../../../support/fake_swap_repository.dart';
import 'fixed_fee_provider.dart';
import 'peg_rule_core_sync_helpers.dart';

/// The market swaps are not under test here: no assets and no markets.
class _NoMarkets implements SwapRepository {
  @override
  TaskEither<String, List<SideswapAsset>> getAssets() =>
      TaskEither.right(const []);

  @override
  TaskEither<String, List<SideswapMarket>> getMarkets() =>
      TaskEither.right(const []);

  @override
  ({
    String baseAsset,
    String quoteAsset,
    SwapDirection direction,
    String assetType,
  })?
  normalizeSwapParams({
    required String sendAsset,
    required String receiveAsset,
  }) => null;

  @override
  Future<Either<String, Stream<QuoteResponse>>> startQuote({
    required String sendAsset,
    required String receiveAsset,
    required BigInt amount,
  }) async => const Left('no markets');

  @override
  Stream<QuoteResponse> get quoteStream => const Stream.empty();

  @override
  void stopQuote() {}

  @override
  Future<void> forceReconnect() async {}

  @override
  TaskEither<SwapFailure, String> executeSwap(int quoteId) =>
      TaskEither.left(const SwapFailure('no markets'));

  @override
  void dispose() {}
}

void main() {
  useCoreSyncHelpers(const PegRuleCoreSyncHelpers());

  final t = lookupAppLocalizations(const Locale('pt'));
  late FakePegOrchestrator peg;

  /// When set, the peg limits wait for it: the checks of a tap on Swap
  /// take that long.
  Completer<void>? limitsHold;

  /// How many times the screen asked for the peg limits.
  late int limitsAsked;

  setUp(() {
    peg = FakePegOrchestrator();
    limitsHold = null;
    limitsAsked = 0;
    SharedPreferences.setMockInitialValues({
      // The BTC / L-BTC warning was already seen.
      SwapOnboardingService.btcLbtcSwapWarningKey: true,
    });
  });

  /// [widthPt] defaults to the width of the phone in the bug report. The
  /// confirm sheet needs more: the test font draws each glyph as a full
  /// square.
  Future<void> open(
    WidgetTester tester, {
    double widthPt = 440,
    List<OutgoingOperation> journal = const [],
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = Size(widthPt * 3, 2868);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // The analytics of the confirm sheet keep their state there.
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          swapRepositoryProvider.overrideWith((ref) async => _NoMarkets()),
          pegOrchestratorProvider.overrideWithValue(peg),
          pegLimitsProvider.overrideWith((ref) async {
            limitsAsked++;
            await limitsHold?.future;
            return testPegLimits;
          }),
          bitcoinFeeServiceProvider.overrideWithValue(
            FixedFeeProvider().service,
          ),
          balanceProvider.overrideWith(
            (ref, asset) async => Right(
              BigInt.from(switch (asset) {
                Asset.btc => peg.bitcoinBalanceSat,
                Asset.lbtc => peg.liquidBalanceSat,
                _ => 0,
              }),
            ),
          ),
          fiatPriceProvider.overrideWith(
            (ref, asset) async => const Right(1.0),
          ),
          isUsingCacheProvider.overrideWithValue(false),
          operationsRepositoryProvider.overrideWithValue(_Journal(journal)),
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

  /// BTC → L-BTC: picks BTC as the asset to send.
  Future<void> pegIn(WidgetTester tester) async {
    await tester.tap(find.text('Depix').first);
    await settle(tester);
    await tester.tap(find.text('BTC').last);
    await settle(tester);
  }

  /// L-BTC → BTC: the peg-in, flipped.
  Future<void> pegOut(WidgetTester tester) async {
    await pegIn(tester);
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_SwapDirectionChip',
      ),
    );
    await settle(tester);
  }

  Future<void> type(WidgetTester tester, String sats) async {
    await tester.enterText(find.byType(TextField).first, sats);
    await settle(tester);
  }

  Future<void> tapMax(WidgetTester tester) async {
    await tester.tap(find.text('MAX'));
    await settle(tester);
  }

  final swapButton = find.ancestor(
    of: find.text('Swap'),
    matching: find.byType(PrimaryButton),
  );

  bool swapEnabled(WidgetTester tester) =>
      tester.widget<PrimaryButton>(swapButton).isEnabled;

  group('peg-out (L-BTC → BTC)', () {
    testWidgets('Max on 1 015 sats keeps Swap off and never opens the sheet', (
      tester,
    ) async {
      await open(tester);
      await pegOut(tester);

      await tapMax(tester);

      expect(swapEnabled(tester), isFalse);
      expect(find.text('Valor mínimo: 25.000 sats'), findsOneWidget);
      // The rules refused the balance: no quote was even asked for.
      expect(peg.quotes, isEmpty);
      await tester.tap(swapButton, warnIfMissed: false);
      await settle(tester);
      expect(find.text('Confirmar Swap'), findsNothing);
      expect(peg.executions, 0);
    });

    testWidgets('Max whose amount after the fee falls below 25 000 stays off', (
      tester,
    ) async {
      // The balance reaches the minimum, but the drain sends 24 990: only
      // the live quote of mooze-core sees it.
      peg = FakePegOrchestrator(liquidBalanceSat: 25010);
      await open(tester);
      await pegOut(tester);

      await tapMax(tester);

      expect(peg.quotes.last.drain, isTrue);
      expect(swapEnabled(tester), isFalse);
      expect(find.text('Valor mínimo: 25.000 sats'), findsOneWidget);
    });

    testWidgets('a typed amount below 25 000 sats keeps Swap off', (
      tester,
    ) async {
      await open(tester);
      await pegOut(tester);

      await type(tester, '24999');

      expect(swapEnabled(tester), isFalse);
      expect(find.text('Valor mínimo: 25.000 sats'), findsOneWidget);
    });

    testWidgets('Swap opens the sheet on the live quote, with no new one', (
      tester,
    ) async {
      peg = FakePegOrchestrator(liquidBalanceSat: 50000);
      await open(tester, widthPt: 600);
      await pegOut(tester);
      await type(tester, '30000');
      final asked = peg.quotes.length;

      await tester.tap(swapButton);
      await settle(tester);

      expect(peg.quotes.length, asked);
      // The total of the screen and of the sheet: 20 plus 30.
      expect(find.text('Total de taxas: 50 sats'), findsOneWidget);
      expect(find.text('50 sats'), findsOneWidget);
    });
  });

  group('while an earlier outcome is unknown', () {
    OutgoingOperation unknown(OperationKind kind, ChainId wallet) =>
        OutgoingOperation(
          localId: 'op-1',
          kind: kind,
          wallet: wallet,
          state: OperationState.unknown,
          // As the core reads it: an unknown outcome blocks its own kind.
          blocks: {
            switch (kind) {
              OperationKind.assetSwap => SpendKind.swap,
              OperationKind.pegIn => SpendKind.pegIn,
              OperationKind.pegOut => SpendKind.pegOut,
              OperationKind.btcSend ||
              OperationKind.liquidSend ||
              OperationKind.btcFeeBump => SpendKind.send,
            },
          },
          createdAt: DateTime(2026),
          destination: 'SideSwap',
          amountSat: 1000,
          feeSat: 10,
        );

    testWidgets('a peg-out whose deposit is unknown keeps a new peg-out off, '
        'and says why', (tester) async {
      peg = FakePegOrchestrator(liquidBalanceSat: 50000);
      await open(
        tester,
        widthPt: 600,
        journal: [unknown(OperationKind.pegOut, ChainId.liquid)],
      );
      await pegOut(tester);
      await type(tester, '30000');

      expect(swapEnabled(tester), isFalse);
      expect(find.text(t.peg_unknown_body), findsOneWidget);
      await tester.tap(swapButton, warnIfMissed: false);
      await settle(tester);
      expect(peg.executions, 0);
    });

    // Another kind of the same wallet stops nothing here, and says nothing:
    // the core never spends its coins for the peg-out.
    for (final kind in [OperationKind.assetSwap, OperationKind.liquidSend]) {
      testWidgets('a ${kind.name} whose outcome is unknown leaves a peg-out '
          'free, with no warning', (tester) async {
        peg = FakePegOrchestrator(liquidBalanceSat: 50000);
        await open(
          tester,
          widthPt: 600,
          journal: [unknown(kind, ChainId.liquid)],
        );
        await pegOut(tester);
        await type(tester, '30000');

        expect(swapEnabled(tester), isTrue);
        expect(find.text(t.swap_unknown_body), findsNothing);
        expect(find.text(t.ops_unknown_body), findsNothing);
        expect(find.text(t.peg_unknown_body), findsNothing);
      });
    }

    testWidgets('a Bitcoin send whose outcome is unknown leaves a peg-in '
        'free', (tester) async {
      await open(
        tester,
        widthPt: 600,
        journal: [unknown(OperationKind.btcSend, ChainId.bitcoin)],
      );
      await pegIn(tester);
      await type(tester, '30000');

      expect(swapEnabled(tester), isTrue);
      expect(find.text(t.ops_unknown_body), findsNothing);
    });

    testWidgets('a peg whose deposit is unknown keeps a new peg from the '
        'same wallet off, in the words of a conversion', (tester) async {
      await open(
        tester,
        widthPt: 600,
        journal: [unknown(OperationKind.pegIn, ChainId.bitcoin)],
      );
      await pegIn(tester);
      await type(tester, '30000');

      expect(swapEnabled(tester), isFalse);
      expect(find.text(t.peg_unknown_body), findsOneWidget);
      expect(find.text(t.swap_unknown_body), findsNothing);
      await tester.tap(swapButton, warnIfMissed: false);
      await settle(tester);
      expect(peg.executions, 0);
    });

    testWidgets('a Liquid outcome leaves a swap from Bitcoin free', (
      tester,
    ) async {
      await open(
        tester,
        widthPt: 600,
        journal: [unknown(OperationKind.assetSwap, ChainId.liquid)],
      );
      await pegIn(tester);
      await type(tester, '30000');

      expect(swapEnabled(tester), isTrue);
      expect(find.text(t.swap_unknown_body), findsNothing);
    });

    testWidgets('a swap still running keeps Swap off', (tester) async {
      peg = FakePegOrchestrator(liquidBalanceSat: 50000);
      final running = Completer<Either<SwapFailure, String>>();
      final swaps = FakeSwapRepository(const [])
        ..onExecute = (_) => running.future;
      await open(tester, widthPt: 600);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      );
      unawaited(
        container
            .read(swapExecutionProvider.notifier)
            .run(swaps, const SwapTerms(quoteId: 1)),
      );
      await pegOut(tester);
      await type(tester, '30000');

      expect(swapEnabled(tester), isFalse);

      running.complete(const Right('tx'));
      await settle(tester);
      expect(swapEnabled(tester), isTrue);
    });
  });

  group('peg-in (BTC → L-BTC)', () {
    testWidgets('a typed amount below 10 000 sats keeps Swap off', (
      tester,
    ) async {
      await open(tester);
      await pegIn(tester);

      await type(tester, '5000');

      expect(swapEnabled(tester), isFalse);
      expect(find.text('Valor mínimo: 10.000 sats'), findsOneWidget);
    });

    testWidgets('a valid amount shows its live quote before Swap', (
      tester,
    ) async {
      await open(tester);
      await pegIn(tester);

      await type(tester, '30000');

      expect(peg.quotes.last.amountSat, BigInt.from(30000));
      expect(peg.quotes.last.direction, PegDirection.pegIn);
      // Priced at the normal 5 sat/vB: 30 000 less the network fee of 500
      // and the service fee of 30.
      expect(peg.quotes.last.feeRateSatPerVByte, 5);
      expect(find.text('29.470'), findsOneWidget);
      expect(swapEnabled(tester), isTrue);
    });

    testWidgets('Max quotes a drain and shows what arrives', (tester) async {
      await open(tester);
      await pegIn(tester);

      await tapMax(tester);

      expect(peg.quotes.last.drain, isTrue);
      // The drain sends 66 734 (67 234 less the network fee of 500). The
      // estimate takes the network fee of 500 and the service fee of 67.
      expect(find.text('66.167'), findsOneWidget);
      expect(swapEnabled(tester), isTrue);
    });

    testWidgets('Swap opens the sheet on the live quote, with no new one', (
      tester,
    ) async {
      await open(tester, widthPt: 600);
      await pegIn(tester);
      await type(tester, '30000');
      final asked = peg.quotes.length;

      await tester.tap(swapButton);
      await settle(tester);

      // The sheet is open, with no economic speed.
      expect(find.text('Normal'), findsOneWidget);
      expect(find.text('Econômica'), findsNothing);
      expect(peg.quotes.length, asked);
      // The total of the screen and of the sheet: 500 plus 30.
      expect(find.text('Total de taxas: 530 sats'), findsOneWidget);
      expect(find.text('530 sats'), findsOneWidget);
    });

    testWidgets('with the economy fee on, screen and sheet use it', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        SwapOnboardingService.btcLbtcSwapWarningKey: true,
        'pegLowFeeEnabled': true,
      });
      await open(tester, widthPt: 600);
      await pegIn(tester);
      await type(tester, '30000');

      expect(peg.quotes.last.feeRateSatPerVByte, 2);
      expect(find.text('Total de taxas: 230 sats'), findsOneWidget);

      await tester.tap(swapButton);
      await settle(tester);

      expect(
        tester
            .widget<FeeSpeedSelector>(find.byType(FeeSpeedSelector))
            .selectedSpeed,
        FeeSpeed.low,
      );
      // 2 sat/vB × 100 vB plus 30, on the screen and on the sheet.
      expect(find.text('230 sats'), findsOneWidget);
    });
  });

  group('on a test network', () {
    for (final network in [AppNetwork.testnet, AppNetwork.regtest]) {
      testWidgets('${network.name}: a peg-in says conversions are closed '
          'there, keeps Swap off and asks SideSwap nothing', (tester) async {
        await open(
          tester,
          widthPt: 600,
          overrides: [appNetworkProvider.overrideWithValue(network)],
        );
        await pegIn(tester);

        // Said at once, before any amount.
        expect(find.text(t.swap_peg_unavailable_test_network), findsOneWidget);
        await type(tester, '30000');

        expect(find.text(t.swap_peg_unavailable_test_network), findsOneWidget);
        expect(swapEnabled(tester), isFalse);
        expect(peg.quotes, isEmpty);
        expect(limitsAsked, 0);
        await tester.tap(swapButton, warnIfMissed: false);
        await settle(tester);
        expect(find.text('Confirmar Swap'), findsNothing);
        expect(peg.executions, 0);
      });
    }

    testWidgets('a peg-out and Max are closed too', (tester) async {
      peg = FakePegOrchestrator(liquidBalanceSat: 50000);
      await open(
        tester,
        widthPt: 600,
        overrides: [appNetworkProvider.overrideWithValue(AppNetwork.testnet)],
      );
      await pegOut(tester);
      await tapMax(tester);

      expect(find.text(t.swap_peg_unavailable_test_network), findsOneWidget);
      expect(swapEnabled(tester), isFalse);
      expect(peg.quotes, isEmpty);
      expect(limitsAsked, 0);
    });

    testWidgets('mainnet keeps pegs open and never shows the notice', (
      tester,
    ) async {
      await open(tester, widthPt: 600);
      await pegIn(tester);
      await type(tester, '30000');

      expect(find.text(t.swap_peg_unavailable_test_network), findsNothing);
      expect(swapEnabled(tester), isTrue);
      expect(peg.quotes, isNotEmpty);
    });
  });

  group('a double tap on Swap', () {
    final sheets = find.byType(BtcLbtcConfirmBottomSheet);

    /// The screen, with the reviews it records.
    Future<_Reviews> openRecording(WidgetTester tester) async {
      final reviews = _Reviews();
      await open(
        tester,
        widthPt: 600,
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
      return reviews;
    }

    // Once the sheet is pushed, the navigator and then the sheet's barrier
    // take the taps. Before, while the checks of the first tap run, Swap
    // still takes them.
    for (final (name, swapType, pick) in [
      ('peg-in', 'peg_in', pegIn),
      ('peg-out', 'peg_out', pegOut),
    ]) {
      testWidgets('for a $name opens one sheet while the checks run', (
        tester,
      ) async {
        peg = FakePegOrchestrator(liquidBalanceSat: 50000);
        final reviews = await openRecording(tester);
        await pick(tester);
        await type(tester, '30000');
        final checks = Completer<void>();
        limitsHold = checks;
        ProviderScope.containerOf(
          tester.element(find.byType(SwapScreen)),
        ).invalidate(pegLimitsProvider);

        await tester.tap(swapButton);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(swapButton);
        await tester.pump(const Duration(milliseconds: 100));
        checks.complete();
        await settle(tester);

        expect(sheets, findsOneWidget);
        // The second tap started nothing, not even a review.
        expect(reviews.opened, [swapType]);
      });
    }

    testWidgets('in one batch of pointer events opens one sheet', (
      tester,
    ) async {
      final reviews = await openRecording(tester);
      await pegIn(tester);
      await type(tester, '30000');
      final at = tester.getCenter(swapButton);

      // As the engine hands over a batch: no microtask runs between the
      // taps, so the flag must be taken before the first await.
      for (final pointer in [101, 102]) {
        tester.binding.handlePointerEvent(
          PointerDownEvent(pointer: pointer, position: at),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(pointer: pointer, position: at),
        );
      }
      await settle(tester);

      expect(sheets, findsOneWidget);
      expect(reviews.opened, ['peg_in']);
    });

    testWidgets('after the sheet closes, Swap opens it again', (tester) async {
      final reviews = await openRecording(tester);
      await pegIn(tester);
      await type(tester, '30000');
      await tester.tap(swapButton);
      await settle(tester);
      expect(sheets, findsOneWidget);

      await tester.tap(find.widgetWithIcon(IconButton, Icons.close));
      await settle(tester);
      expect(sheets, findsNothing);

      await tester.tap(swapButton);
      await settle(tester);
      expect(sheets, findsOneWidget);
      expect(reviews.opened, ['peg_in', 'peg_in']);
    });

    testWidgets('after a drag down closes the sheet, Swap opens it again', (
      tester,
    ) async {
      final reviews = await openRecording(tester);
      await pegIn(tester);
      await type(tester, '30000');
      await tester.tap(swapButton);
      await settle(tester);
      expect(sheets, findsOneWidget);

      final top = tester.getRect(find.byType(BottomSheet)).topCenter;
      await tester.dragFrom(top + const Offset(0, 8), const Offset(0, 900));
      await settle(tester);
      expect(sheets, findsNothing);
      expect(peg.executions, 0);

      await tester.tap(swapButton);
      await settle(tester);
      expect(sheets, findsOneWidget);
      expect(reviews.opened, ['peg_in', 'peg_in']);
    });
  });
}

/// Consent given.
class _Consent implements ConsentStore {
  @override
  bool read() => true;

  @override
  Future<void> write(bool enabled) async {}
}

/// The analytics of the screen, as far as a peg review goes.
class _Reviews implements AnalyticsSink {
  /// The swap types of the reviews opened, in order.
  final opened = <Object>[];

  @override
  Future<void> capture(AnalyticsEvent event) async {
    if (event.name == 'swap_review_opened') {
      opened.add(event.properties['swap_type']!);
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
