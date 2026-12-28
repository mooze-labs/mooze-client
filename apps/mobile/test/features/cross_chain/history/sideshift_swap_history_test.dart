import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/history/cross_chain_history_provider.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/history/sideshift_swap_history_provider.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/history/cross_chain_history_item.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/history/sideshift_swap_history_item.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/peg_execution_provider.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/screens/transaction_history_screen.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/unknown_asset_activity_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));
final _btcToUsdt = SideshiftSwapPair.of(Asset.btc, Asset.usdt)!;
final _usdtToBtc = SideshiftSwapPair.of(Asset.usdt, Asset.btc)!;
final _depixToBtc = SideshiftSwapPair.of(Asset.depix, Asset.btc)!;

class _NoPendingSwaps extends PendingSwapsNotifier {
  @override
  List<PendingSwap> build() => const [];
}

void main() {
  late FakeClock clock;

  setUp(() => clock = FakeClock());

  /// A swap of [pair] in [phase], created and last updated [age] ago.
  SideshiftSwapTransfer swap(
    String id,
    CrossChainPhase phase, {
    Duration age = Duration.zero,
    SideshiftSwapPair? pair,
    int? depositUnits = 100000,
    String settleAmount = '95.12',
  }) => sideshiftSwapTransfer(
    id: id,
    phase: phase,
    pair: pair ?? _btcToUsdt,
    createdAt: clock.now().subtract(age),
    depositUnits: depositUnits,
    settleAmount: settleAmount,
  );

  /// A send to another network in [phase], created [age] ago.
  CrossChainTransfer transfer(
    String id,
    CrossChainPhase phase, {
    Duration age = Duration.zero,
  }) =>
      fakeTransfer(id: id, phase: phase, createdAt: clock.now().subtract(age));

  group('the rows', () {
    late FakeCrossChainTracker tracker;
    late ProviderContainer container;

    ProviderContainer containerWith(
      List<SideshiftSwapTransfer> swaps, {
      bool onNetwork = true,
    }) {
      tracker = FakeCrossChainTracker()..emitSwaps(swaps);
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
      container.listen(sideshiftSwapHistoryProvider, (_, _) {});
      return container;
    }

    Future<List<String>> ids() async {
      await container.read(sideshiftSwapsProvider.future);
      await Future<void>.delayed(Duration.zero);
      return [
        for (final s in container.read(sideshiftSwapHistoryProvider)) s.id,
      ];
    }

    test('show every unfinished swap, and the finished ones of the last '
        '7 days', () async {
      container = containerWith([
        swap('waiting', CrossChainPhase.awaitingDeposit),
        swap(
          'stuck',
          CrossChainPhase.needsAttention,
          age: const Duration(days: 30),
        ),
        swap(
          'old-but-moving',
          CrossChainPhase.sending,
          age: const Duration(days: 9),
        ),
        swap('done', CrossChainPhase.completed, age: const Duration(days: 6)),
        swap(
          'done-long-ago',
          CrossChainPhase.completed,
          age: const Duration(days: 8),
        ),
        swap(
          'expired-long-ago',
          CrossChainPhase.expired,
          age: const Duration(days: 7, minutes: 1),
        ),
        swap(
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

      tracker.upsertSwap(swap('new', CrossChainPhase.awaitingDeposit));
      await Future<void>.delayed(Duration.zero);
      expect(await ids(), ['new']);
    });

    test('are none off mainnet', () async {
      container = containerWith([
        swap('waiting', CrossChainPhase.awaitingDeposit),
      ], onNetwork: false);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(sideshiftSwapHistoryProvider), isEmpty);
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
      container.listen(sideshiftSwapHistoryProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      expect(container.read(sideshiftSwapHistoryProvider), isEmpty);
    });
  });

  group('a preview with sends and swaps', () {
    List<String> idsOf(
      ({List<CrossChainTransfer> transfers, List<SideshiftSwapTransfer> swaps})
      rows,
    ) => [
      for (final t in rows.transfers) t.id,
      for (final s in rows.swaps) s.id,
    ];

    test('keeps every unfinished row and fills the room with the newest '
        'finished ones of both', () {
      final transfers = [
        transfer('send-done-1', CrossChainPhase.completed),
        transfer(
          'send-open',
          CrossChainPhase.processing,
          age: const Duration(hours: 2),
        ),
        transfer(
          'send-done-2',
          CrossChainPhase.refunded,
          age: const Duration(hours: 4),
        ),
      ];
      final swaps = [
        swap(
          'swap-open',
          CrossChainPhase.awaitingDeposit,
          age: const Duration(minutes: 1),
        ),
        swap(
          'swap-done-1',
          CrossChainPhase.completed,
          age: const Duration(hours: 3),
        ),
        swap(
          'swap-done-2',
          CrossChainPhase.expired,
          age: const Duration(hours: 5),
        ),
      ];
      List<String> preview(int limit) => idsOf(
        crossChainPreviewWithSwaps(
          transfers: transfers,
          swaps: swaps,
          limit: limit,
        ),
      );

      expect(preview(6), [
        'send-done-1',
        'send-open',
        'send-done-2',
        'swap-open',
        'swap-done-1',
        'swap-done-2',
      ]);
      // Two unfinished rows; the newest finished ones take the room left.
      expect(preview(4), [
        'send-done-1',
        'send-open',
        'swap-open',
        'swap-done-1',
      ]);
      expect(preview(3), ['send-done-1', 'send-open', 'swap-open']);
      // The unfinished rows always show.
      expect(preview(1), ['send-open', 'swap-open']);
    });

    test('without swaps keeps the rows of the sends\' own preview', () {
      final transfers = [
        transfer('done-1', CrossChainPhase.completed),
        transfer('open-1', CrossChainPhase.processing),
        transfer('done-2', CrossChainPhase.refunded),
        transfer('open-2', CrossChainPhase.awaitingDeposit),
        transfer('done-3', CrossChainPhase.expired),
      ];
      for (final limit in [0, 1, 3, 5, 8]) {
        expect(
          crossChainPreviewWithSwaps(
            transfers: transfers,
            swaps: const [],
            limit: limit,
          ).transfers,
          crossChainPreviewRows(transfers, limit),
          reason: 'limit $limit',
        );
      }
    });
  });

  group('the home list', () {
    Future<TestApp> open(
      WidgetTester tester,
      List<SideshiftSwapTransfer> swaps, {
      List<CrossChainTransfer> transfers = const [],
      bool balanceHidden = false,
      bool onNetwork = true,
    }) async {
      final app = await pumpApp(
        tester,
        home: const Scaffold(
          body: SingleChildScrollView(child: TransactionList()),
        ),
        clock: clock,
        preferences: {'balance_visibility': balanceHidden},
        stubs: ['/cross-chain/swap/:id', '/cross-chain/transfer/:id'],
        overrides: [
          ...trackingOverrides(
            repository: FakeCrossChainRepository(),
            tracker: FakeCrossChainTracker(transfers)..emitSwaps(swaps),
          ),
          crossChainOnNetworkProvider.overrideWithValue(onNetwork),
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

    testWidgets('shows a swap with its coins, its phase, what it gave and '
        'what arrives', (tester) async {
      final app = await open(tester, [
        swap('btc-usdt', CrossChainPhase.processing),
        swap(
          'usdt-btc',
          CrossChainPhase.sending,
          pair: _usdtToBtc,
          depositUnits: 9512000000,
          settleAmount: '0.00099',
        ),
      ]);

      expect(find.byType(SideshiftSwapHistoryItem), findsNWidgets(2));
      expect(find.text(_t.wallet_tx_swap_pair('BTC', 'USDT')), findsOneWidget);
      expect(find.text(_t.wallet_tx_swap_pair('USDT', 'BTC')), findsOneWidget);
      expect(
        find.textContaining(_t.cross_chain_phase_processing),
        findsOneWidget,
      );
      // The payout goes to the wallet itself.
      expect(
        find.textContaining(_t.sideshift_swap_phase_sending),
        findsOneWidget,
      );
      // 100 000 sats in whole BTC; the USDT SideShift pays, to the cent.
      expect(find.text('-0,001 BTC'), findsOneWidget);
      expect(find.text('+95,12 USDT'), findsOneWidget);
      expect(find.text('-95,12 USDT'), findsOneWidget);
      expect(find.text('+0,00099 BTC'), findsOneWidget);
      expect(find.byType(EmptyTransactionList), findsNothing);
      await app.close(tester);
    });

    testWidgets('a DePix swap without the wallet\'s units shows the deposit '
        'SideShift asked for', (tester) async {
      final depix = sideshiftSwapTransfer(
        id: 'depix-btc',
        pair: _depixToBtc,
        phase: CrossChainPhase.depositDetected,
        createdAt: clock.now(),
        depositUnits: null,
        settleAmount: '0.0002',
      );
      final app = await open(tester, [depix]);

      expect(find.text(_t.wallet_tx_swap_pair('Depix', 'BTC')), findsOneWidget);
      // The builder's deposit amount: 0.001.
      expect(find.text('-0,00 Depix'), findsNothing);
      expect(find.text('-0,001 Depix'), findsOneWidget);
      expect(find.text('+0,0002 BTC'), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('marks a problem, and strikes through money that came back', (
      tester,
    ) async {
      final app = await open(tester, [
        swap('stuck', CrossChainPhase.needsAttention),
        swap('back', CrossChainPhase.refunded),
      ]);

      final stuck = find.ancestor(
        of: find.textContaining(_t.cross_chain_phase_needs_attention),
        matching: find.byType(SideshiftSwapHistoryItem),
      );
      expect(
        find.descendant(of: stuck, matching: find.byIcon(Icons.error_outline)),
        findsOneWidget,
      );

      final back = find.ancestor(
        of: find.textContaining(_t.cross_chain_phase_refunded),
        matching: find.byType(SideshiftSwapHistoryItem),
      );
      final given = tester.widget<Text>(
        find.descendant(of: back, matching: find.text('-0,001 BTC')),
      );
      expect(given.style?.decoration, TextDecoration.lineThrough);
      // Nothing arrives from a refunded swap, nor while its outcome is open.
      expect(find.text('+95,12 USDT'), findsNothing);
      await app.close(tester);
    });

    testWidgets('hides the amounts with the balance', (tester) async {
      final handle = tester.ensureSemantics();
      final app = await open(tester, [
        swap('btc-usdt', CrossChainPhase.processing),
      ], balanceHidden: true);

      expect(find.text('-0,001 BTC'), findsNothing);
      expect(find.text('+95,12 USDT'), findsNothing);
      expect(find.text('•••••••'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('BTC, ')), findsNothing);
      expect(
        find.bySemanticsLabel(
          RegExp(RegExp.escape(_t.wallet_tx_swap_pair('BTC', 'USDT'))),
        ),
        findsOneWidget,
      );
      await app.close(tester);
      handle.dispose();
    });

    testWidgets('reads the swap and its amounts to a screen reader', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final app = await open(tester, [
        swap('btc-usdt', CrossChainPhase.processing),
      ]);

      expect(
        find.bySemanticsLabel(
          RegExp(
            '^${RegExp.escape(_t.wallet_tx_swap_pair('BTC', 'USDT'))}, '
            '${RegExp.escape(_t.cross_chain_phase_processing)}, '
            '-0,001 BTC, \\+95,12 USDT, ',
          ),
        ),
        findsOneWidget,
      );
      await app.close(tester);
      handle.dispose();
    });

    testWidgets('opens the details of a swap on a tap', (tester) async {
      final app = await open(tester, [
        swap('btc-usdt', CrossChainPhase.processing),
      ]);

      await tester.tap(find.byType(SideshiftSwapHistoryItem));
      await app.settle(tester);

      expect(app.stubs.last, '/cross-chain/swap/btc-usdt');
      await app.close(tester);
    });

    testWidgets('shares the room of the preview with the sends', (
      tester,
    ) async {
      final app = await open(
        tester,
        [
          for (var i = 0; i < 3; i++)
            swap(
              'swap-done-$i',
              CrossChainPhase.completed,
              age: Duration(hours: 2 * i + 1),
            ),
        ],
        transfers: [
          for (var i = 0; i < 3; i++)
            transfer(
              'send-done-$i',
              CrossChainPhase.completed,
              age: Duration(hours: 2 * i),
            ),
        ],
      );

      // Five rows on a phone: the newest finished ones of both.
      expect(find.byType(CrossChainHistoryItem), findsNWidgets(3));
      expect(find.byType(SideshiftSwapHistoryItem), findsNWidgets(2));
      await app.close(tester);
    });

    testWidgets('adds nothing off mainnet', (tester) async {
      final app = await open(tester, [
        swap('btc-usdt', CrossChainPhase.processing),
      ], onNetwork: false);

      expect(find.byType(SideshiftSwapHistoryItem), findsNothing);
      expect(find.byType(EmptyTransactionList), findsOneWidget);
      await app.close(tester);
    });
  });

  group('the transaction history', () {
    Future<TestApp> open(
      WidgetTester tester,
      List<SideshiftSwapTransfer> swaps, {
      List<CrossChainTransfer> transfers = const [],
    }) async {
      final app = await pumpApp(
        tester,
        home: const TransactionHistoryScreen(),
        clock: clock,
        preferences: {'balance_visibility': false},
        stubs: ['/cross-chain/swap/:id', '/cross-chain/transfer/:id'],
        overrides: [
          ...trackingOverrides(
            repository: FakeCrossChainRepository(),
            tracker: FakeCrossChainTracker(transfers)..emitSwaps(swaps),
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

    testWidgets('lists the swaps below the sends and opens one on a tap', (
      tester,
    ) async {
      final app = await open(
        tester,
        [
          swap('btc-usdt', CrossChainPhase.completed),
          swap('old', CrossChainPhase.completed, age: const Duration(days: 8)),
        ],
        transfers: [transfer('send-1', CrossChainPhase.processing)],
      );

      expect(find.byType(CrossChainHistoryItem), findsOneWidget);
      expect(find.byType(SideshiftSwapHistoryItem), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(CrossChainHistoryItem)).dy,
        lessThan(tester.getTopLeft(find.byType(SideshiftSwapHistoryItem)).dy),
      );
      expect(find.byType(EmptyTransactionList), findsNothing);

      await tester.tap(find.byType(SideshiftSwapHistoryItem));
      await app.settle(tester);
      expect(app.stubs.last, '/cross-chain/swap/btc-usdt');
      await app.close(tester);
    });

    testWidgets('shows a swap alone in place of the empty state', (
      tester,
    ) async {
      final app = await open(tester, [
        swap('btc-usdt', CrossChainPhase.awaitingDeposit),
      ]);

      expect(find.byType(SideshiftSwapHistoryItem), findsOneWidget);
      expect(find.byType(EmptyTransactionList), findsNothing);
      await app.close(tester);
    });
  });

  test('the banner of an unknown SideShift deposit speaks of a transfer or '
      'a swap, not of USDT only', () {
    for (final locale in const ['pt', 'en', 'es']) {
      final t = lookupAppLocalizations(Locale(locale));
      expect(t.ops_cross_chain_unknown_title, contains('SideShift'));
      expect(t.ops_cross_chain_unknown_body, contains('SideShift'));
      expect(t.ops_cross_chain_unknown_body, isNot(contains('USDT')));
    }
  });
}
