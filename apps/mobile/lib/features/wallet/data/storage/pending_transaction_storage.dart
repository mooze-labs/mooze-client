import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/pending_transaction.dart';

/// The stored pending transactions cannot be read. Nothing was written.
class PendingTransactionsUnreadable implements Exception {
  const PendingTransactionsUnreadable(this.cause);

  /// What the read threw.
  final Object cause;

  @override
  String toString() => 'PendingTransactionsUnreadable: $cause';
}

class PendingTransactionStorage {
  static const String _storageKey = 'pending_transactions';

  /// The stored pending transactions. Throws
  /// [PendingTransactionsUnreadable] when the stored list cannot be read.
  Future<List<PendingTransaction>> getPendingTransactions() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonString = prefs.getString(_storageKey);

    if (jsonString == null || jsonString.isEmpty) {
      return [];
    }

    try {
      final List<dynamic> jsonList = jsonDecode(jsonString);
      return jsonList
          .map(
            (json) => PendingTransaction.fromJson(json as Map<String, dynamic>),
          )
          .toList();
    } catch (e) {
      // An unreadable list is not an empty one: a save on top of it would
      // drop every record it holds.
      throw PendingTransactionsUnreadable(e);
    }
  }

  /// Adds [transaction]. A storage error reaches the caller, and so does
  /// [PendingTransactionsUnreadable]: the stored list is then left as it is.
  Future<void> savePendingTransaction(PendingTransaction transaction) async {
    final prefs = await SharedPreferences.getInstance();
    final currentTransactions = await getPendingTransactions();

    if (!currentTransactions.contains(transaction)) {
      currentTransactions.add(transaction);
      await _saveAll(prefs, currentTransactions);
    }
  }

  /// Replaces the stored list. A storage error reaches the caller.
  Future<void> savePendingTransactions(
    List<PendingTransaction> transactions,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await _saveAll(prefs, transactions);
  }

  /// Removes [transactionId]. Errors reach the caller as in
  /// [savePendingTransaction].
  Future<void> removePendingTransaction(String transactionId) async {
    final prefs = await SharedPreferences.getInstance();
    final currentTransactions = await getPendingTransactions();

    final updatedTransactions =
        currentTransactions.where((t) => t.id != transactionId).toList();

    await _saveAll(prefs, updatedTransactions);
  }

  /// Removes every pending transaction. Throws if they may still be
  /// stored: the wallet deletion reports it.
  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_storageKey)) {
      throw StateError('pending transactions were not removed');
    }
  }

  Future<void> _saveAll(
    SharedPreferences prefs,
    List<PendingTransaction> transactions,
  ) async {
    final jsonList = transactions.map((t) => t.toJson()).toList();
    await prefs.setString(_storageKey, jsonEncode(jsonList));
  }

  Future<bool> hasPendingTransaction(String transactionId) async {
    final transactions = await getPendingTransactions();
    return transactions.any((t) => t.id == transactionId);
  }
}
