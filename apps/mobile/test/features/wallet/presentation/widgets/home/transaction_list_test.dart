import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/peg_execution_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/visibility_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/pending_swap_item.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../shared/test_app.dart';
import '../../../../../shared/widgets/motion/motion_test_helpers.dart';

class _NoPendingSwaps extends PendingSwapsNotifier {
  @override
  List<PendingSwap> build() => const [];
}

class _FixedPendingSwaps extends PendingSwapsNotifier {
  _FixedPendingSwaps(this.swaps);

  final List<PendingSwap> swaps;

  @override
  List<PendingSwap> build() => swaps;
}

/// A peg-in in flight whose lockup is the persisted transaction [lockupId].
PendingSwap _pegIn(String lockupId) => PendingSwap(
  localId: 'peg-1',
  fromAsset: Asset.btc,
  toAsset: Asset.lbtc,
  sentAmount: BigInt.from(30000),
  estimatedReceivedAmount: BigInt.from(29000),
  destination: null,
  phase: PendingSwapPhase.broadcasted,
  createdAt: DateTime(2026, 10, 27, 12),
  breezTxId: lockupId,
);

/// A read-only list that counts the reads of its elements, to tell when a
/// build walks the whole history.
class _CountingList extends ListBase<Transaction> {
  _CountingList(this._items);

  final List<Transaction> _items;
  int reads = 0;

  @override
  int get length => _items.length;

  @override
  set length(int value) => throw UnsupportedError('read only');

  @override
  Transaction operator [](int index) {
    reads++;
    return _items[index];
  }

  @override
  void operator []=(int index, Transaction value) =>
      throw UnsupportedError('read only');
}

Transaction _tx(String id, {TransactionType type = TransactionType.receive}) {
  return Transaction(
    id: id,
    amount: BigInt.from(1000),
    blockchain: Blockchain.liquid,
    asset: Asset.lbtc,
    type: type,
    status: TransactionStatus.confirmed,
    createdAt: DateTime(2026, 10, 27, 12),
  );
}

/// Pumps the home transaction list fed by [transactions], with
/// [pendingSwaps] in flight.
Future<void> _pumpList(
  WidgetTester tester,
  StreamController<List<Transaction>> transactions, {
  List<PendingSwap> pendingSwaps = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        v2LegacyTransactionsProvider.overrideWith((ref) => transactions.stream),
        pendingSwaps.isEmpty
            ? pendingSwapsProvider.overrideWith(_NoPendingSwaps.new)
            : pendingSwapsProvider.overrideWith(
                () => _FixedPendingSwaps(pendingSwaps),
              ),
        pendingSwapsReconciliationProvider.overrideWith((ref) {}),
        unknownPegReconcilerProvider.overrideWith((ref) {}),
      ],
      child: wrapForTest(
        const Scaffold(body: SingleChildScrollView(child: TransactionList())),
      ),
    ),
  );
}

/// Sends [list] and waits until the list shows it.
Future<void> _emit(
  WidgetTester tester,
  StreamController<List<Transaction>> transactions,
  List<Transaction> list,
) async {
  transactions.add(list);
  await tester.pump();
  await tester.pump();
}

final _inserts = find.byType(SizeTransition);

List<String> _messages(WidgetTester tester) => [
  for (final announcement in tester.takeAnnouncements()) announcement.message,
];

void main() {
  late StreamController<List<Transaction>> transactions;

  setUp(() {
    // `balance_visibility` false: the balance is shown.
    SharedPreferences.setMockInitialValues({'balance_visibility': false});
    transactions = StreamController<List<Transaction>>();
  });

  tearDown(() => transactions.close());

  testWidgets('the first data shows the rows without insert and without '
      'announcement', (tester) async {
    await _pumpList(tester, transactions);
    await _emit(tester, transactions, [_tx('a'), _tx('b')]);

    expect(_inserts, findsNothing);
    expect(_messages(tester), isEmpty);
  });

  testWidgets('a new received row animates in and is announced', (
    tester,
  ) async {
    await _pumpList(tester, transactions);
    await _emit(tester, transactions, [_tx('a'), _tx('b')]);
    _messages(tester);

    await _emit(tester, transactions, [_tx('c'), _tx('a'), _tx('b')]);
    await tester.pump(Motion.durationEmphasis ~/ 2);

    final insert = tester.widget<SizeTransition>(_inserts);
    expect(insert.sizeFactor.value, inExclusiveRange(0, 1));
    final messages = _messages(tester);
    expect(messages, hasLength(1));
    expect(messages.single, 'Recebeu ${Asset.lbtc.ticker}, +1.000 sats');

    await tester.pumpAndSettle();
    // The transition widgets go away when the insert ends.
    expect(_inserts, findsNothing);
  });

  testWidgets('a hidden balance hides the amount in the announcement', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'balance_visibility': true});
    await _pumpList(tester, transactions);
    await _emit(tester, transactions, [_tx('a'), _tx('b')]);
    _messages(tester);

    await _emit(tester, transactions, [_tx('c'), _tx('a'), _tx('b')]);
    expect(_messages(tester), ['Recebeu ${Asset.lbtc.ticker}']);

    await tester.pumpAndSettle();
  });

  testWidgets('a new sent row animates in without announcement', (
    tester,
  ) async {
    await _pumpList(tester, transactions);
    await _emit(tester, transactions, [_tx('a'), _tx('b')]);
    _messages(tester);

    await _emit(tester, transactions, [
      _tx('c', type: TransactionType.send),
      _tx('a'),
      _tx('b'),
    ]);
    await tester.pump(Motion.durationEmphasis ~/ 2);

    expect(_inserts, findsOneWidget);
    expect(_messages(tester), isEmpty);

    await tester.pumpAndSettle();
  });

  testWidgets('reduced motion inserts at once and still announces', (
    tester,
  ) async {
    reduceMotion(tester);
    await _pumpList(tester, transactions);
    await _emit(tester, transactions, [_tx('a'), _tx('b')]);
    _messages(tester);

    await _emit(tester, transactions, [_tx('c'), _tx('a'), _tx('b')]);

    expect(_inserts, findsNothing);
    expect(_messages(tester), hasLength(1));
  });

  // A send that a fee bump replaced reads replaced, with its amount struck
  // through: it is not a second payment, and it did not fail.
  testWidgets('a replaced send reads replaced, its amount struck', (
    tester,
  ) async {
    final replaced = Transaction(
      id: 'replaced',
      amount: BigInt.from(30000),
      blockchain: Blockchain.bitcoin,
      asset: Asset.btc,
      type: TransactionType.send,
      status: TransactionStatus.replaced,
      createdAt: DateTime(2026, 10, 27, 12),
    );
    await _pumpList(tester, transactions);
    await _emit(tester, transactions, [replaced, _tx('a')]);

    final t = lookupAppLocalizations(const Locale('pt'));
    expect(find.textContaining(t.tx_status_replaced), findsOneWidget);
    expect(find.textContaining(t.tx_status_failed), findsNothing);
    final struck = tester
        .widgetList<Text>(find.textContaining('30.000'))
        .where((text) => text.style?.decoration == TextDecoration.lineThrough);
    expect(struck, hasLength(1));
  });

  testWidgets('all new rows are a reload: no insert and no announcement', (
    tester,
  ) async {
    await _pumpList(tester, transactions);
    await _emit(tester, transactions, [_tx('a'), _tx('b')]);
    _messages(tester);

    await _emit(tester, transactions, [_tx('c'), _tx('d')]);

    expect(_inserts, findsNothing);
    expect(_messages(tester), isEmpty);
  });

  group('A wallet of 2,000 transactions', () {
    final history = [for (var i = 0; i < 2000; i++) _tx('tx-$i')];
    final rows = find.byType(HomeTransactionItem, skipOffstage: false);

    List<String> rowIds(WidgetTester tester) => [
      for (final row in tester.widgetList<HomeTransactionItem>(rows))
        row.transaction!.id,
    ];

    testWidgets('the home builds only the five newest rows', (tester) async {
      await _pumpList(tester, transactions);
      await _emit(tester, transactions, history);

      expect(rowIds(tester), ['tx-0', 'tx-1', 'tx-2', 'tx-3', 'tx-4']);
    });

    testWidgets('a swap in flight hides its lockup leg from the preview', (
      tester,
    ) async {
      await _pumpList(tester, transactions, pendingSwaps: [_pegIn('tx-1')]);
      await _emit(tester, transactions, history);

      expect(find.byType(PendingSwapItem), findsOneWidget);
      expect(rowIds(tester), ['tx-0', 'tx-2', 'tx-3', 'tx-4', 'tx-5']);
    });

    testWidgets('a toggle of the balance eye does not walk the history '
        'again', (tester) async {
      // With a swap in flight, the preview reads the whole history to hide
      // the lockup leg.
      final counted = _CountingList(history);
      await _pumpList(tester, transactions, pendingSwaps: [_pegIn('tx-1')]);
      await _emit(tester, transactions, counted);
      final reads = counted.reads;
      expect(reads, greaterThanOrEqualTo(2000));

      final container = ProviderScope.containerOf(
        tester.element(find.byType(TransactionList)),
      );
      container.read(isVisibleProvider.notifier).toggle();
      // The row of the swap in flight never settles: it pulses.
      await tester.pump();
      await tester.pump(Motion.durationFast);

      expect(find.text('•••••••'), findsWidgets);
      expect(counted.reads, reads);
    });
  });
}
