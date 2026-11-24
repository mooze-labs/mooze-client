import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/data/models/pending_transaction.dart';
import 'package:mooze_mobile/features/wallet/data/storage/pending_transaction_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const key = 'pending_transactions';

  PendingTransaction tx(String id) => PendingTransaction(
    id: id,
    assetId: 'asset',
    assetTicker: 'L-BTC',
    amount: BigInt.from(1000),
    detectedAt: DateTime.utc(2026, 11, 24),
  );

  test('a save and a removal keep the other records', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = PendingTransactionStorage();

    await storage.savePendingTransaction(tx('a'));
    await storage.savePendingTransaction(tx('b'));
    await storage.removePendingTransaction('a');

    expect((await storage.getPendingTransactions()).map((t) => t.id), ['b']);
  });

  group('a stored list that cannot be read', () {
    // One record whose amount is no number: the list cannot be read.
    const unreadable =
        '[{"id":"a","assetId":"x","assetTicker":"L-BTC","amount":"1000",'
        '"detectedAt":"2026-11-24T00:00:00.000Z"},'
        '{"id":"b","assetId":"x","assetTicker":"L-BTC","amount":"oops",'
        '"detectedAt":"2026-11-24T00:00:00.000Z"}]';

    setUp(() => SharedPreferences.setMockInitialValues({key: unreadable}));

    test('is reported, never read as an empty list', () async {
      await expectLater(
        PendingTransactionStorage().getPendingTransactions(),
        throwsA(isA<PendingTransactionsUnreadable>()),
      );
    });

    test('is never overwritten by a save or a removal', () async {
      final storage = PendingTransactionStorage();

      await expectLater(
        storage.savePendingTransaction(tx('c')),
        throwsA(isA<PendingTransactionsUnreadable>()),
      );
      await expectLater(
        storage.removePendingTransaction('a'),
        throwsA(isA<PendingTransactionsUnreadable>()),
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(key), unreadable);
    });
  });
}
