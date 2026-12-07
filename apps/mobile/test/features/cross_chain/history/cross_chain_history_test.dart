import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/history/cross_chain_history_provider.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/history/cross_chain_history_item.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/peg_execution_provider.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/screens/transaction_history_screen.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/unknown_asset_activity_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';

import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));

class _NoPendingSwaps extends PendingSwapsNotifier {
  @override
  List<PendingSwap> build() => const [];
}

void main() {
  late FakeClock clock;

  setUp(() => clock = FakeClock());

  /// A transfer in [phase], last updated [age] ago.
  CrossChainTransfer transfer(
    String id,
    CrossChainPhase phase, {
    Duration age = Duration.zero,
    CrossChainDirection direction = CrossChainDirection.send,
    CrossChainNetwork network = CrossChainNetwork.tron,
    CrossChainCoin coin = CrossChainCoin.usdt,
  }) => fakeTransfer(
    id: id,
    phase: phase,
    direction: direction,
    network: network,
    coin: coin,
    createdAt: clock.now().subtract(age),
  );

  group('the rows', () {
    late FakeCrossChainTracker tracker;
    late ProviderContainer container;

    ProviderContainer containerWith(
      List<CrossChainTransfer> transfers, {
      bool onNetwork = true,
    }) {
      tracker = FakeCrossChainTracker(transfers);
      final container = ProviderContainer(
        overrides: [
          ...trackingOverrides(
            repository: FakeCrossChainRepository(),
            tracker: tracker,
          ),
          crossChainOnNetworkProvider.overrideWithValue(onNetwork),
          clockProvider.overrideWithValue(clock),
        ],
      );
      addTearDown(container.dispose);
      container.listen(crossChainHistoryProvider, (_, _) {});
      return container;
    }

    Future<List<String>> ids() async {
      await container.read(crossChainTransfersProvider.future);
      await Future<void>.delayed(Duration.zero);
      return [for (final t in container.read(crossChainHistoryProvider)) t.id];
    }

    test('show every unfinished transfer, and the finished ones of the last '
        '7 days', () async {
      container = containerWith([
        transfer('waiting', CrossChainPhase.awaitingDeposit),
        transfer(
          'stuck',
          CrossChainPhase.needsAttention,
          age: const Duration(days: 30),
        ),
        transfer(
          'old-but-moving',
          CrossChainPhase.processing,
          age: const Duration(days: 9),
        ),
        transfer(
          'done',
          CrossChainPhase.completed,
          age: const Duration(days: 6),
        ),
        transfer(
          'done-long-ago',
          CrossChainPhase.completed,
          age: const Duration(days: 8),
        ),
        transfer(
          'expired-long-ago',
          CrossChainPhase.expired,
          age: const Duration(days: 7, minutes: 1),
        ),
        transfer(
          'refunded',
          CrossChainPhase.refunded,
          age: const Duration(days: 1),
        ),
      ]);

      expect(await ids(), [
        'waiting',
        'stuck',
        'old-but-moving',
        'done',
        'refunded',
      ]);
    });

    test('follow the tracker', () async {
      container = containerWith(const []);
      expect(await ids(), isEmpty);

      tracker.emit([transfer('new', CrossChainPhase.awaitingDeposit)]);
      await Future<void>.delayed(Duration.zero);
      expect(await ids(), ['new']);
    });

    test('are none where the feature is off', () async {
      container = containerWith([
        transfer('waiting', CrossChainPhase.awaitingDeposit),
      ], onNetwork: false);

      expect(container.read(crossChainHistoryProvider), isEmpty);
    });

    test('are none while the tracker cannot be read', () async {
      final container = ProviderContainer(
        overrides: [
          crossChainOnNetworkProvider.overrideWithValue(true),
          crossChainTrackerProvider.overrideWith(
            (ref) => throw StateError('no core'),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(crossChainHistoryProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      expect(container.read(crossChainHistoryProvider), isEmpty);
    });

    test('of a preview keep every unfinished transfer and fill the rest '
        'with finished ones', () {
      final rows = [
        transfer('done-1', CrossChainPhase.completed),
        transfer('open-1', CrossChainPhase.processing),
        transfer('done-2', CrossChainPhase.refunded),
        transfer('open-2', CrossChainPhase.awaitingDeposit),
        transfer('done-3', CrossChainPhase.expired),
      ];
      List<String> preview(int limit) => [
        for (final t in crossChainPreviewRows(rows, limit)) t.id,
      ];

      expect(preview(5), ['done-1', 'open-1', 'done-2', 'open-2', 'done-3']);
      expect(preview(3), ['done-1', 'open-1', 'open-2']);
      expect(preview(1), ['open-1', 'open-2']);
    });
  });

  group('the home list', () {
    Future<TestApp> open(
      WidgetTester tester,
      List<CrossChainTransfer> transfers, {
      bool balanceHidden = false,
    }) async {
      final app = await pumpApp(
        tester,
        home: const Scaffold(
          body: SingleChildScrollView(child: TransactionList()),
        ),
        clock: clock,
        preferences: {'balance_visibility': balanceHidden},
        stubs: ['/cross-chain/transfer/:id'],
        overrides: [
          ...trackingOverrides(
            repository: FakeCrossChainRepository(),
            tracker: FakeCrossChainTracker(transfers),
          ),
          v2LegacyTransactionsProvider.overrideWith(
            (ref) => Stream.value(const <Transaction>[]),
          ),
          pendingSwapsProvider.overrideWith(_NoPendingSwaps.new),
          pendingSwapsReconciliationProvider.overrideWith((ref) {}),
          unknownPegReconcilerProvider.overrideWith((ref) {}),
        ],
      );
      await app.settle(tester);
      return app;
    }

    testWidgets('shows a transfer as its own row, with the coin, the '
        'network, the direction, the amount and the phase', (tester) async {
      final app = await open(tester, [
        transfer('send-1', CrossChainPhase.processing),
        transfer(
          'receive-1',
          CrossChainPhase.awaitingDeposit,
          direction: CrossChainDirection.receive,
          network: CrossChainNetwork.solana,
        ).withoutAmounts(),
      ]);

      expect(find.byType(CrossChainHistoryItem), findsNWidgets(2));
      expect(find.text(_t.cross_chain_history_title), findsNWidgets(2));
      expect(
        find.text(_t.cross_chain_history_to('USDT · TRON')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_history_from('USDT · Solana')),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_phase_processing), findsOneWidget);
      expect(find.text(_t.cross_chain_phase_awaiting_deposit), findsOneWidget);
      expect(find.text('-100 USDT'), findsOneWidget);
      // The rows take the place of the empty state.
      expect(find.byType(EmptyTransactionList), findsNothing);
      await app.close(tester);
    });

    testWidgets('names the USDC of the other network and keeps the wallet\'s '
        'amounts in USDT', (tester) async {
      final app = await open(tester, [
        transfer(
          'send-usdc',
          CrossChainPhase.processing,
          network: CrossChainNetwork.base,
          coin: CrossChainCoin.usdc,
        ),
        transfer(
          'receive-usdc',
          CrossChainPhase.completed,
          direction: CrossChainDirection.receive,
          network: CrossChainNetwork.stellar,
          coin: CrossChainCoin.usdc,
        ).withSettled(9620000000),
        transfer(
          'receive-usdc-waiting',
          CrossChainPhase.depositDetected,
          direction: CrossChainDirection.receive,
          network: CrossChainNetwork.solana,
          coin: CrossChainCoin.usdc,
        ).withSettled(null),
      ]);

      expect(
        find.text(_t.cross_chain_history_to('USDC · Base')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_history_from('USDC · Stellar')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_history_from('USDC · Solana')),
        findsOneWidget,
      );
      // What the wallet paid and got: USDT on Liquid, never USDC.
      expect(find.text('-100 USDT'), findsOneWidget);
      expect(find.text('+96,2 USDT'), findsOneWidget);
      // An estimate before the settlement.
      expect(find.text('~96,2 USDT'), findsOneWidget);
      expect(find.textContaining(RegExp(r'\d USDC')), findsNothing);
      await app.close(tester);
    });

    testWidgets('hides the amount with the balance', (tester) async {
      final app = await open(tester, [
        transfer('send-1', CrossChainPhase.processing),
      ], balanceHidden: true);

      expect(find.text('-100 USDT'), findsNothing);
      expect(find.text('•••••••'), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('opens the details of a transfer on a tap', (tester) async {
      final app = await open(tester, [
        transfer('send-1', CrossChainPhase.processing),
      ]);

      await tester.tap(find.byType(CrossChainHistoryItem));
      await app.settle(tester);

      expect(app.stubs.last, '/cross-chain/transfer/send-1');
      await app.close(tester);
    });

    testWidgets('adds nothing without transfers', (tester) async {
      final app = await open(tester, const []);

      expect(find.byType(CrossChainHistoryItem), findsNothing);
      expect(find.byType(EmptyTransactionList), findsOneWidget);
      await app.close(tester);
    });
  });

  group('the transaction history', () {
    Future<TestApp> open(
      WidgetTester tester,
      List<CrossChainTransfer> transfers,
    ) async {
      final app = await pumpApp(
        tester,
        home: const TransactionHistoryScreen(),
        clock: clock,
        preferences: {'balance_visibility': false},
        stubs: ['/cross-chain/transfer/:id'],
        overrides: [
          ...trackingOverrides(
            repository: FakeCrossChainRepository(),
            tracker: FakeCrossChainTracker(transfers),
          ),
          v2LegacyTransactionsProvider.overrideWith(
            (ref) => Stream.value(const <Transaction>[]),
          ),
          unknownAssetActivityProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          isUsingCacheProvider.overrideWithValue(false),
        ],
      );
      await app.settle(tester);
      return app;
    }

    testWidgets('lists the transfers above the rows and opens one on a tap', (
      tester,
    ) async {
      final app = await open(tester, [
        transfer('send-1', CrossChainPhase.completed),
        transfer(
          'old',
          CrossChainPhase.completed,
          age: const Duration(days: 8),
        ),
      ]);

      expect(find.byType(CrossChainHistoryItem), findsOneWidget);
      expect(find.text(_t.cross_chain_phase_completed), findsOneWidget);
      expect(find.byType(EmptyTransactionList), findsNothing);

      await tester.tap(find.byType(CrossChainHistoryItem));
      await app.settle(tester);
      expect(app.stubs.last, '/cross-chain/transfer/send-1');
      await app.close(tester);
    });

    testWidgets('keeps the empty state without transfers', (tester) async {
      final app = await open(tester, const []);

      expect(find.byType(CrossChainHistoryItem), findsNothing);
      expect(find.byType(EmptyTransactionList), findsOneWidget);
      await app.close(tester);
    });
  });
}

extension on CrossChainTransfer {
  /// This receive before its deposit: no amount is known yet.
  CrossChainTransfer withoutAmounts() => CrossChainTransfer(
    id: id,
    direction: direction,
    network: network,
    coin: coin,
    phase: phase,
    status: status,
    fixedRate: fixedRate,
    createdAt: createdAt,
    updatedAt: updatedAt,
    expiresAt: expiresAt,
    depositAddress: depositAddress,
    counterpartyAddress: counterpartyAddress,
  );

  /// This receive with [units] of USDT settled in the wallet, or none yet.
  CrossChainTransfer withSettled(int? units) => CrossChainTransfer(
    id: id,
    direction: direction,
    network: network,
    coin: coin,
    phase: phase,
    status: status,
    fixedRate: fixedRate,
    createdAt: createdAt,
    updatedAt: updatedAt,
    expiresAt: expiresAt,
    depositAddress: depositAddress,
    depositAmount: depositAmount,
    settleAmount: settleAmount,
    amountUnits: units,
    counterpartyAddress: counterpartyAddress,
    isTerminal: phase.isTerminal,
  );
}
