import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/visibility_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/wallet_holdings_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/asset_activity/asset_activity_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/expanding_glass_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/prices/store/locale_string_provider.dart';

import '../../../../../shared/test_app.dart';

// The activity sheet of an asset over the real providers, from the
// transaction list to the sheet: the sheet shows the totals of a long
// history, builds no transaction row, and sums the history once per new
// list, not on each build.

/// Currency without storage access.
class _FakeCurrency extends StateNotifier<Currency>
    implements CurrencyNotifier {
  _FakeCurrency() : super(Currency.brl);

  @override
  String get icon => 'R\$';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Balance visibility without storage access. The state is true when the
/// balance is hidden.
class _FakeVisibility extends StateNotifier<bool>
    implements VisibilityNotifier {
  _FakeVisibility() : super(false);

  @override
  void toggle() => state = !state;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A transaction list that counts the elements read from it, so a test can
/// tell how many times the history is walked.
class _CountingList extends ListBase<Transaction> {
  _CountingList(this._items);

  final List<Transaction> _items;

  /// Elements read so far.
  int reads = 0;

  @override
  int get length => _items.length;

  @override
  set length(int value) => throw UnsupportedError('read-only');

  @override
  Transaction operator [](int index) {
    reads++;
    return _items[index];
  }

  @override
  void operator []=(int index, Transaction value) =>
      throw UnsupportedError('read-only');
}

/// The moment of the newest transaction.
final _newest = DateTime.utc(2026, 10, 30, 14, 5);

/// 2,000 BTC transactions, newest first, one hour apart, in four kinds:
///
/// - received, `10000 + i` sats;
/// - sent, `4000 + i` sats;
/// - a pending peg-in of 20,000 sats out of BTC (a swap leg);
/// - a send of 1,000,000 sats that moved no money: replaced or failed.
///
/// Every 7th hour also holds a transaction of another asset, the largest of
/// all, that the BTC sheet leaves out.
List<Transaction> _history() => [
  for (var i = 0; i < 2000; i++) ...[
    if (i % 7 == 0)
      Transaction(
        id: 'lbtc-$i',
        amount: BigInt.from(90000000),
        blockchain: Blockchain.liquid,
        asset: Asset.lbtc,
        type: i % 2 == 0 ? TransactionType.receive : TransactionType.send,
        status: TransactionStatus.confirmed,
        createdAt: _newest.subtract(Duration(hours: i)),
      ),
    switch (i % 4) {
      0 => Transaction(
        id: 'in-$i',
        amount: BigInt.from(10000 + i),
        blockchain: Blockchain.bitcoin,
        asset: Asset.btc,
        type: TransactionType.receive,
        status: TransactionStatus.confirmed,
        createdAt: _newest.subtract(Duration(hours: i)),
      ),
      1 => Transaction(
        id: 'out-$i',
        amount: BigInt.from(4000 + i),
        blockchain: Blockchain.bitcoin,
        asset: Asset.btc,
        type: TransactionType.send,
        status: TransactionStatus.confirmed,
        createdAt: _newest.subtract(Duration(hours: i)),
      ),
      2 => Transaction(
        id: 'peg-$i',
        amount: BigInt.from(19800),
        blockchain: Blockchain.liquid,
        asset: Asset.lbtc,
        type: TransactionType.swap,
        status: TransactionStatus.pending,
        createdAt: _newest.subtract(Duration(hours: i)),
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(20000),
        receivedAmount: BigInt.from(19800),
      ),
      _ => Transaction(
        id: 'void-$i',
        amount: BigInt.from(1000000),
        blockchain: Blockchain.bitcoin,
        asset: Asset.btc,
        type: TransactionType.send,
        status: i % 8 == 3
            ? TransactionStatus.replaced
            : TransactionStatus.failed,
        createdAt: _newest.subtract(Duration(hours: i)),
      ),
    },
  ],
];

/// A container whose transaction list comes from [transactions].
ProviderContainer _container(Stream<List<Transaction>> transactions) {
  final container = ProviderContainer(
    overrides: [
      v2LegacyTransactionsProvider.overrideWith((ref) => transactions),
      walletHoldingsProvider.overrideWithValue(const AsyncValue.loading()),
      currencyControllerProvider.overrideWith((ref) => _FakeCurrency()),
      isVisibleProvider.overrideWith((ref) => _FakeVisibility()),
      localeStringProvider.overrideWithValue('pt_BR'),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// A screen with one origin that opens the activity sheet of BTC.
Widget _launcher(ProviderContainer container) => UncontrolledProviderScope(
  container: container,
  child: wrapForTest(
    Scaffold(
      body: Center(
        child: GlassSheetOrigin(
          borderRadius: const BorderRadius.all(Radius.circular(20)),
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showAssetActivitySheet(context, asset: Asset.btc),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  ),
);

/// A short phone, so the sheet scrolls.
void _useShortPhone(WidgetTester tester) {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = const Size(390, 560) * 3;
  addTearDown(tester.view.reset);
}

/// Opens the sheet and lets it settle.
Future<void> _open(WidgetTester tester, ProviderContainer container) async {
  _useShortPhone(tester);
  await tester.pumpWidget(_launcher(container));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(find.byType(AssetActivitySheet), findsOneWidget);
}

/// The scroll view of the sheet.
Finder get _sheetScroll => find
    .descendant(
      of: find.byType(AssetActivitySheet),
      matching: find.byType(Scrollable),
    )
    .first;

/// Scrolls the sheet to its end and back to its top.
Future<void> _scrollThrough(WidgetTester tester) async {
  final position = tester.state<ScrollableState>(_sheetScroll).position;
  expect(position.maxScrollExtent, greaterThan(0));
  await tester.drag(_sheetScroll, const Offset(0, -3000));
  await tester.pumpAndSettle();
  expect(position.pixels, position.maxScrollExtent);
  await tester.drag(_sheetScroll, const Offset(0, 3000));
  await tester.pumpAndSettle();
  expect(position.pixels, 0);
}

/// Expects no transaction row, day header, or list in the sheet.
void _expectNoRows() {
  for (final type in [
    HomeTransactionItem,
    TransactionDateHeader,
    SuccessfulTransactionList,
    SliverTransactionList,
  ]) {
    expect(
      find.descendant(
        of: find.byType(AssetActivitySheet),
        matching: find.byType(type),
      ),
      findsNothing,
      reason: '$type',
    );
  }
}

void main() {
  testWidgets('with 2,000 transactions of the asset, the sheet builds no '
      'transaction row, open or scrolled', (tester) async {
    final history = _CountingList(_history());
    final container = _container(Stream.value(history));
    await _open(tester, container);

    expect(find.text('2000'), findsOneWidget);
    _expectNoRows();

    await _scrollThrough(tester);
    _expectNoRows();
  });

  testWidgets('the totals and highlights of 2,000 transactions match the '
      'history', (tester) async {
    final container = _container(Stream.value(_history()));
    await _open(tester, container);

    // Received: 500 receives of 10,000 + i sats, i = 0, 4, ..., 1996.
    expect(find.text('5.499.000'), findsOneWidget);
    // Sent: 500 sends of 4,000 + i sats, i = 1, 5, ..., 1997, and 500
    // pending peg-ins of 20,000 sats. The replaced and the failed sends
    // moved no money.
    expect(find.text('12.499.500'), findsOneWidget);
    // Every transaction that touches BTC, of any status, and none of
    // another asset.
    expect(find.text('2000'), findsOneWidget);
    // Volume, largest receive, and largest send.
    expect(find.text('17.998.500 sats'), findsOneWidget);
    expect(find.text('11.996 sats'), findsOneWidget);
    expect(find.text('20.000 sats'), findsOneWidget);
    // The first and the last movement: 1,999 hours apart.
    expect(find.text('08 ago. 2026'), findsOneWidget);
    expect(find.text('30 out. 2026, 14:05'), findsOneWidget);
  });

  testWidgets('a balance-eye toggle and a scroll do not walk the history '
      'again', (tester) async {
    final history = _CountingList(_history());
    final container = _container(Stream.value(history));
    await _open(tester, container);

    // Opening the sheet walks the history once.
    expect(history.reads, history.length);

    final eye = container.read(isVisibleProvider.notifier);
    for (var i = 0; i < 4; i++) {
      eye.toggle();
      await tester.pumpAndSettle();
      // The amounts follow the eye; the count always shows.
      expect(find.text('5.499.000'), i.isEven ? findsNothing : findsOneWidget);
      expect(find.text('2000'), findsOneWidget);
    }
    await _scrollThrough(tester);

    expect(history.reads, history.length);
  });

  testWidgets('a new transaction list is walked once and updates the totals', (
    tester,
  ) async {
    final lists = StreamController<List<Transaction>>();
    addTearDown(lists.close);
    final first = _CountingList(_history());
    lists.add(first);
    final container = _container(lists.stream);
    await _open(tester, container);
    expect(find.text('5.499.000'), findsOneWidget);

    // A receive of 1,000 sats arrives on top of the history.
    final next = _CountingList([
      Transaction(
        id: 'new',
        amount: BigInt.from(1000),
        blockchain: Blockchain.bitcoin,
        asset: Asset.btc,
        type: TransactionType.receive,
        status: TransactionStatus.pending,
        createdAt: _newest.add(const Duration(minutes: 5)),
      ),
      ..._history(),
    ]);
    lists.add(next);
    await tester.pumpAndSettle();

    expect(find.text('5.500.000'), findsOneWidget);
    expect(find.text('2001'), findsOneWidget);
    expect(find.text('30 out. 2026, 14:10'), findsOneWidget);
    expect(first.reads, first.length);
    expect(next.reads, next.length);
    _expectNoRows();

    // Rebuilds of the sheet reuse the totals of the new list.
    container.read(isVisibleProvider.notifier).toggle();
    await tester.pumpAndSettle();
    expect(next.reads, next.length);
  });
}
