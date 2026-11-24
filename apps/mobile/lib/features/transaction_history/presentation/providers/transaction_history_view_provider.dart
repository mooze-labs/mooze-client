import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/transaction_history/widgets/asset_filter_entity.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';

/// The transaction history after the filters, laid out for its list.
class TransactionHistoryView {
  TransactionHistoryView(this.transactions)
    : items = transactionListItems(transactions);

  /// The transactions that pass the filters, in the order the filters set.
  final List<Transaction> transactions;

  /// The header of each day, then the rows of that day.
  final List<TransactionListItem> items;
}

/// The history filtered and sorted by the filters, and grouped by day.
///
/// The work runs once per transaction list and filter state, not on every
/// build of the history screen: a rebuild for the balance eye reuses it.
/// The filters have no value equality. The screen makes a new object for
/// each change of the filters, so each change is a new key.
final transactionHistoryViewProvider = Provider.autoDispose
    .family<TransactionHistoryView, TransactionFiltersEntity>((ref, filters) {
      final transactions = ref.watch(
        v2LegacyTransactionsProvider.select((state) => state.valueOrNull),
      );
      return TransactionHistoryView(
        applyTransactionFilters(transactions ?? const [], filters),
      );
    });

/// Returns the [transactions] that pass [filters], newest first unless the
/// filters ask for the oldest first.
///
/// The end date counts up to its last millisecond. The sort is the same
/// call on a list in the same order as before, so transactions of the same
/// moment keep the order they always had.
List<Transaction> applyTransactionFilters(
  List<Transaction> transactions,
  TransactionFiltersEntity filters,
) {
  final type = filters.filter?['type'] as String?;
  final status = filters.filter?['status'] as String?;
  final assetIds = filters.filter?['assets'] as List<String>?;
  final start = filters.startDate;
  final end = filters.endDate;
  final endOfDay = end == null
      ? null
      : DateTime(end.year, end.month, end.day, 23, 59, 59, 999);

  final filtered = [
    for (final tx in transactions)
      if ((type == null || type == 'all' || tx.type.name == type) &&
          (status == null || status == 'all' || tx.status.name == status) &&
          (assetIds == null ||
              assetIds.isEmpty ||
              assetIds.contains(tx.asset.id)) &&
          (start == null || !tx.createdAt.isBefore(start)) &&
          (endOfDay == null || !tx.createdAt.isAfter(endOfDay)))
        tx,
  ];

  final orderByMostRecent = filters.orderByMostRecent ?? true;
  filtered.sort(
    orderByMostRecent
        ? (a, b) => b.createdAt.compareTo(a.createdAt)
        : (a, b) => a.createdAt.compareTo(b.createdAt),
  );
  return filtered;
}
