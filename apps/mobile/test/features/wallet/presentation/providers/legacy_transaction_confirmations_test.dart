import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/domain/entities/chain.dart' as v2;
import 'package:mooze_mobile/domain/entities/transaction.dart' as v2;
import 'package:mooze_mobile/domain/repositories/wallet_repository.dart';
import 'package:mooze_mobile/features/wallet/data/mappers/v2_transaction_mapper.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart'
    as legacy;
import 'package:mooze_mobile/features/wallet/presentation/providers/peg_evidence_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';

v2.Transaction _receive(int confirmations) => v2.Transaction(
  id: 'in',
  chain: v2.ChainId.bitcoin,
  direction: v2.TransactionDirection.incoming,
  status: v2.TransactionStatus.confirmed,
  amountSat: 42000,
  feeSat: 0,
  timestamp: DateTime(2026, 11, 24),
  confirmations: confirmations,
  source: v2.TransactionSource.bdk,
);

/// A wallet repository whose history the test writes.
class _History implements WalletRepository {
  final controller = StreamController<List<v2.Transaction>>.broadcast();

  @override
  Stream<List<v2.Transaction>> watchTransactions({v2.ChainFilter? filter}) =>
      controller.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('not faked: ${invocation.memberName}');
}

void main() {
  test('a history row carries the confirmations the core counted', () {
    expect(legacyTransactionFromV2(_receive(3))!.confirmations, 3);
  });

  // The adapter caches its result by a fingerprint of the rows: a new block
  // changes only the count, and the details must show the new one.
  test('the history updates when only the count changes', () async {
    final history = _History();
    final container = ProviderContainer(
      overrides: [
        walletRepositoryProvider.overrideWith((ref) async => history),
        pegEvidenceProvider.overrideWith((ref) => const Stream.empty()),
      ],
    );
    addTearDown(container.dispose);
    final rows = <List<legacy.Transaction>>[];
    container.listen(
      v2LegacyTransactionsProvider,
      (_, next) => next.whenData(rows.add),
    );
    await container.read(walletRepositoryProvider.future);
    await pumpEventQueue();

    history.controller.add([_receive(1)]);
    await pumpEventQueue();
    history.controller.add([_receive(2)]);
    await pumpEventQueue();

    expect(rows.map((r) => r.single.confirmations), [1, 2]);
    await history.controller.close();
  });
}
