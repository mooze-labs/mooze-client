import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/domain/entities/chain.dart' as v2;
import 'package:mooze_mobile/domain/entities/transaction.dart' as v2;
import 'package:mooze_mobile/features/wallet/data/mappers/v2_transaction_mapper.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart'
    as legacy;

void main() {
  // A send that a fee bump replaced stays in the history as replaced: not
  // failed, and not a second payment.
  test('a replaced Bitcoin send maps to a replaced send', () {
    final row = legacyTransactionFromV2(
      v2.Transaction(
        id: 'original',
        chain: v2.ChainId.bitcoin,
        direction: v2.TransactionDirection.outgoing,
        status: v2.TransactionStatus.replaced,
        amountSat: 30000,
        feeSat: 282,
        timestamp: DateTime(2026, 11, 23),
      ),
    )!;

    expect(row.status, legacy.TransactionStatus.replaced);
    expect(row.type, legacy.TransactionType.send);
  });
}
