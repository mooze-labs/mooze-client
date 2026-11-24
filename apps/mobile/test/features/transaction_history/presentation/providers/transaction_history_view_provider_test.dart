import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/providers/transaction_history_view_provider.dart';
import 'package:mooze_mobile/features/transaction_history/widgets/asset_filter_entity.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

/// The filter of the history screen before it moved to a provider, as it
/// was, with the screen's filters as a parameter.
List<Transaction> _legacyApplyFilters(
  List<Transaction> transactions,
  TransactionFiltersEntity filters,
) {
  List<Transaction> filtered = List.from(transactions);

  final type = filters.filter?['type'] as String?;
  if (type != null && type != 'all') {
    filtered = filtered.where((tx) => tx.type.name == type).toList();
  }

  final status = filters.filter?['status'] as String?;
  if (status != null && status != 'all') {
    filtered = filtered.where((tx) => tx.status.name == status).toList();
  }

  final assetIds = filters.filter?['assets'] as List<String>?;
  if (assetIds != null && assetIds.isNotEmpty) {
    filtered = filtered.where((tx) => assetIds.contains(tx.asset.id)).toList();
  }

  if (filters.startDate != null) {
    filtered = filtered
        .where(
          (tx) =>
              tx.createdAt.isAfter(filters.startDate!) ||
              tx.createdAt.isAtSameMomentAs(filters.startDate!),
        )
        .toList();
  }
  if (filters.endDate != null) {
    final endOfDay = DateTime(
      filters.endDate!.year,
      filters.endDate!.month,
      filters.endDate!.day,
      23,
      59,
      59,
      999,
    );
    filtered = filtered
        .where(
          (tx) =>
              tx.createdAt.isBefore(endOfDay) ||
              tx.createdAt.isAtSameMomentAs(endOfDay),
        )
        .toList();
  }

  final orderByMostRecent = filters.orderByMostRecent ?? true;
  filtered.sort((a, b) {
    if (orderByMostRecent) {
      return b.createdAt.compareTo(a.createdAt);
    } else {
      return a.createdAt.compareTo(b.createdAt);
    }
  });

  return filtered;
}

final _start = DateTime(2026, 9, 10);
final _end = DateTime(2026, 9, 20);

/// 2,000 transactions of every type, status and asset, in a shuffled order,
/// many of them at the same moment, and some on the edges of the date
/// filters: the first and the last millisecond of the range, and the
/// millisecond outside each.
List<Transaction> _dataset() {
  final random = Random(7);
  final edges = [
    _start,
    _start.subtract(const Duration(milliseconds: 1)),
    DateTime(_end.year, _end.month, _end.day, 23, 59, 59, 999),
    DateTime(_end.year, _end.month, _end.day + 1),
  ];
  return [
    for (var i = 0; i < 2000; i++)
      Transaction(
        id: 'tx-$i',
        amount: BigInt.from(1000 + i),
        blockchain: Blockchain.liquid,
        asset: Asset.values[random.nextInt(Asset.values.length)],
        type: TransactionType
            .values[random.nextInt(TransactionType.values.length)],
        status: TransactionStatus
            .values[random.nextInt(TransactionStatus.values.length)],
        createdAt: i % 50 == 0
            ? edges[(i ~/ 50) % edges.length]
            // Whole hours over two months: many rows share a moment.
            : DateTime(2026, 8, 25).add(Duration(hours: random.nextInt(1400))),
      ),
  ];
}

/// The filter states of the filter sheet, alone and together.
final _filterStates = <String, TransactionFiltersEntity>{
  'none': TransactionFiltersEntity(),
  'empty map': TransactionFiltersEntity(filter: {}),
  for (final type in ['all', 'send', 'receive', 'swap', 'refund'])
    'type $type': TransactionFiltersEntity(filter: {'type': type}),
  for (final status in TransactionStatus.values)
    'status ${status.name}': TransactionFiltersEntity(
      filter: {'status': status.name},
    ),
  'status all': TransactionFiltersEntity(filter: {'status': 'all'}),
  'no asset': TransactionFiltersEntity(filter: {'assets': <String>[]}),
  'L-BTC': TransactionFiltersEntity(
    filter: {
      'assets': [Asset.lbtc.id],
    },
  ),
  'BTC and USDt': TransactionFiltersEntity(
    filter: {
      'assets': [Asset.btc.id, Asset.usdt.id],
    },
  ),
  'from': TransactionFiltersEntity(startDate: _start),
  'until': TransactionFiltersEntity(endDate: _end),
  'from until': TransactionFiltersEntity(startDate: _start, endDate: _end),
  'oldest first': TransactionFiltersEntity(orderByMostRecent: false),
  'newest first': TransactionFiltersEntity(orderByMostRecent: true),
  'everything': TransactionFiltersEntity(
    filter: {
      'type': 'receive',
      'status': 'confirmed',
      'assets': [Asset.lbtc.id, Asset.depix.id],
    },
    startDate: _start,
    endDate: _end,
    orderByMostRecent: false,
  ),
};

List<String> _ids(List<Transaction> transactions) => [
  for (final tx in transactions) tx.id,
];

void main() {
  final dataset = _dataset();

  group('The filters', () {
    for (final MapEntry(key: name, value: filters) in _filterStates.entries) {
      test('$name: the same rows in the same order as before', () {
        final expected = _ids(_legacyApplyFilters(dataset, filters));
        expect(_ids(applyTransactionFilters(dataset, filters)), expected);
      });
    }

    test('keep the rows on the edges of the date range', () {
      final rows = applyTransactionFilters(
        dataset,
        TransactionFiltersEntity(startDate: _start, endDate: _end),
      );
      final moments = {for (final tx in rows) tx.createdAt};

      expect(moments, contains(_start));
      expect(
        moments,
        contains(DateTime(_end.year, _end.month, _end.day, 23, 59, 59, 999)),
      );
      expect(
        moments,
        isNot(contains(_start.subtract(const Duration(milliseconds: 1)))),
      );
      expect(
        moments,
        isNot(contains(DateTime(_end.year, _end.month, _end.day + 1))),
      );
    });

    test('leave the list they read as it was', () {
      final before = _ids(dataset);
      applyTransactionFilters(
        dataset,
        TransactionFiltersEntity(orderByMostRecent: false),
      );
      expect(_ids(dataset), before);
    });
  });

  group('The list items', () {
    test('a header per day, then the rows of that day on one panel', () {
      final rows = applyTransactionFilters(dataset, TransactionFiltersEntity());
      final items = TransactionHistoryView(rows).items;

      // Every row, in the filtered order.
      expect(
        _ids([
          for (final item in items)
            if (item is TransactionRowItem) item.transaction,
        ]),
        _ids(rows),
      );

      DateTime? day;
      var headers = 0;
      for (var i = 0; i < items.length; i++) {
        switch (items[i]) {
          case TransactionDayItem(:final date, :final isFirst):
            expect(isFirst, headers == 0);
            headers++;
            day = DateUtils.dateOnly(date);
            // The panel starts right below its header.
            final next = items[i + 1] as TransactionRowItem;
            expect(next.panel.first, i + 1);
          case TransactionRowItem(:final transaction, :final panel):
            expect(DateUtils.dateOnly(transaction.createdAt), day);
            expect(i, inInclusiveRange(panel.first, panel.last));
            final after = panel.last + 1;
            expect(
              after == items.length || items[after] is TransactionDayItem,
              isTrue,
            );
        }
      }
      expect(headers, groupTransactionsByDay(rows).length);
    });
  });

  group('The provider', () {
    test('filters once per filter state', () {
      final container = ProviderContainer(
        overrides: [
          v2LegacyTransactionsProvider.overrideWith(
            (ref) => Stream.value(dataset),
          ),
        ],
      );
      addTearDown(container.dispose);
      final filters = TransactionFiltersEntity(filter: {'type': 'send'});
      final provider = transactionHistoryViewProvider(filters);
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);

      final first = container.read(provider);
      expect(identical(container.read(provider), first), isTrue);

      final other = container.read(
        transactionHistoryViewProvider(TransactionFiltersEntity()),
      );
      expect(identical(other, first), isFalse);
    });

    test('follows the transactions as they change', () async {
      final container = ProviderContainer(
        overrides: [
          v2LegacyTransactionsProvider.overrideWith(
            (ref) => Stream.value(dataset),
          ),
        ],
      );
      addTearDown(container.dispose);
      final provider = transactionHistoryViewProvider(
        TransactionFiltersEntity(),
      );
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);

      expect(container.read(provider).transactions, isEmpty);
      await container.read(v2LegacyTransactionsProvider.future);

      expect(container.read(provider).transactions, hasLength(2000));
    });
  });
}
