import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';

/// [shown] as [history] has it now, or null when [history] no longer has it.
///
/// A row keeps its id while its status changes. A send or a receive that
/// turns out to be one leg of a swap leaves the history, and the swap row
/// that takes its place names it as one of its legs.
Transaction? currentVersionOf(Transaction shown, List<Transaction> history) {
  for (final t in history) {
    if (t.id == shown.id) return t;
  }
  final legs = {shown.id, ?shown.sendTxId, ?shown.receiveTxId};
  for (final t in history) {
    if (legs.contains(t.sendTxId) || legs.contains(t.receiveTxId)) return t;
  }
  return null;
}
