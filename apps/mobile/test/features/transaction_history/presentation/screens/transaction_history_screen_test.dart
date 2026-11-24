import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/screens/transaction_history_screen.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/unknown_asset_activity_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/visibility_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/themes/app_extra_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../shared/test_app.dart';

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

/// [count] L-BTC receives, one per hour back from noon of 27 October 2026,
/// newest first: about 24 rows a day.
List<Transaction> _history(int count) => [
  for (var i = 0; i < count; i++)
    Transaction(
      id: 'tx-$i',
      amount: BigInt.from(1000 + i),
      blockchain: Blockchain.liquid,
      asset: Asset.lbtc,
      type: TransactionType.receive,
      status: TransactionStatus.confirmed,
      createdAt: DateTime(2026, 10, 27, 12).subtract(Duration(hours: i)),
    ),
];

final _rows = find.byType(HomeTransactionItem, skipOffstage: false);
final _rowsOnScreen = find.byType(HomeTransactionItem);

/// Ids of the rows built now, on screen or in the cache extent.
Set<String> _builtIds(WidgetTester tester) => {
  for (final row in tester.widgetList<HomeTransactionItem>(_rows))
    row.transaction!.id,
};

/// Pumps the history screen over [transactions], with a details route that
/// shows the id of the transaction it opens.
Future<void> _pumpScreen(
  WidgetTester tester,
  List<Transaction> transactions,
) async {
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const TransactionHistoryScreen(),
      ),
      GoRoute(
        path: '/transactions/details',
        builder: (context, state) =>
            Text('details ${(state.extra! as Transaction).id}'),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        v2LegacyTransactionsProvider.overrideWith(
          (ref) => Stream.value(transactions),
        ),
        unknownAssetActivityProvider.overrideWith(
          (ref) => Stream.value(const []),
        ),
        isUsingCacheProvider.overrideWithValue(false),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        locale: testLocale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark().copyWith(
          extensions: const [AppExtraColors.dark],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    // `balance_visibility` false: the balance is shown.
    SharedPreferences.setMockInitialValues({'balance_visibility': false});
  });

  group('A history of 2,000 transactions', () {
    testWidgets('builds only the rows on screen', (tester) async {
      await _pumpScreen(tester, _history(2000));

      final onScreen = tester.widgetList(_rowsOnScreen).length;
      final built = tester.widgetList(_rows).length;
      expect(onScreen, greaterThan(0));
      // The rows on screen and the few in the cache extent below them: 250
      // points, at 68 points a row at least.
      expect(built, lessThanOrEqualTo(onScreen + 4));
      expect(_builtIds(tester), contains('tx-0'));
      expect(_builtIds(tester), isNot(contains('tx-1999')));
    });

    testWidgets('builds the next rows as they scroll in', (tester) async {
      await _pumpScreen(tester, _history(2000));
      final first = _builtIds(tester);
      final seen = {...first};

      for (var page = 0; page < 5; page++) {
        await tester.drag(find.byType(Scrollable), const Offset(0, -500));
        await tester.pump();
        final built = _builtIds(tester);
        // The cache extent now holds a few rows above the screen too.
        final onScreen = tester.widgetList(_rowsOnScreen).length;
        expect(built.length, lessThanOrEqualTo(onScreen + 8));
        seen.addAll(built);
      }

      // The first rows went away and the next ones came in: 2,500 points of
      // rows, never the whole history.
      expect(_builtIds(tester).intersection(first), isEmpty);
      expect(seen.length, greaterThan(first.length * 3));
      expect(seen.length, lessThan(80));
    });

    testWidgets('a toggle of the balance eye does not filter it again', (
      tester,
    ) async {
      final transactions = _CountingList(_history(2000));
      await _pumpScreen(tester, transactions);
      final reads = transactions.reads;
      expect(reads, greaterThanOrEqualTo(2000));

      final container = ProviderScope.containerOf(
        tester.element(find.byType(TransactionHistoryScreen)),
      );
      container.read(isVisibleProvider.notifier).toggle();
      await tester.pumpAndSettle();

      // The rows now hide their amounts, from the same filtered list.
      expect(find.text('•••••••'), findsWidgets);
      expect(transactions.reads, reads);
    });
  });

  group('Rows', () {
    final today = DateUtils.dateOnly(DateTime.now());

    Transaction tx(
      String id,
      DateTime createdAt, {
      TransactionStatus? status,
    }) => Transaction(
      id: id,
      amount: BigInt.from(30000),
      blockchain: Blockchain.bitcoin,
      asset: Asset.btc,
      type: TransactionType.send,
      status: status ?? TransactionStatus.confirmed,
      createdAt: createdAt,
    );

    testWidgets('one header per day, newest day first', (tester) async {
      await _pumpScreen(tester, [
        tx('a', today.add(const Duration(hours: 9))),
        tx('b', today.subtract(const Duration(hours: 3))),
        tx('c', today.add(const Duration(hours: 10))),
      ]);

      expect(find.text('Hoje'), findsOneWidget);
      expect(find.text('Ontem'), findsOneWidget);
      final hoje = tester.getTopLeft(find.text('Hoje')).dy;
      final ontem = tester.getTopLeft(find.text('Ontem')).dy;
      expect(hoje, lessThan(ontem));
      expect(
        [
          for (final row in tester.widgetList<HomeTransactionItem>(_rows))
            row.transaction!.id,
        ],
        ['c', 'a', 'b'],
      );
    });

    testWidgets('a replaced send keeps its struck amount', (tester) async {
      await _pumpScreen(tester, [
        tx('r', today, status: TransactionStatus.replaced),
      ]);

      final t = lookupAppLocalizations(testLocale);
      expect(find.textContaining(t.tx_status_replaced), findsOneWidget);
      final struck = tester
          .widgetList<Text>(find.textContaining('30.000'))
          .where(
            (text) => text.style?.decoration == TextDecoration.lineThrough,
          );
      expect(struck, hasLength(1));
    });

    testWidgets('a tap on a row opens its details', (tester) async {
      await _pumpScreen(tester, [tx('a', today), tx('b', today)]);

      await tester.tap(find.byType(HomeTransactionItem).last);
      await tester.pumpAndSettle();

      expect(find.text('details b'), findsOneWidget);
    });

    testWidgets('an empty history shows the empty panel', (tester) async {
      await _pumpScreen(tester, const []);

      expect(find.byType(EmptyTransactionList), findsOneWidget);
      expect(_rows, findsNothing);
    });
  });
}
