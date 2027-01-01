import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/asset.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/repositories/notified_tx_registry.dart';
import 'package:mooze_mobile/features/wallet/data/models/transaction_status_event.dart';
import 'package:mooze_mobile/infra/notification/transaction_notifier_impl.dart';

import '../../features/sync/sync_harness.dart';
import '../core/core_test_fixtures.dart';

/// A ledger in memory. The wallet was imported at [importedAt].
class _Ledger implements NotifiedTxRegistry {
  _Ledger(this.importedAt);

  final int? importedAt;
  final marked = <String>[];

  @override
  Future<Either<StorageFailure, bool>> markIfNew({
    required ChainId chain,
    required String txId,
  }) async {
    final isNew = !marked.contains('${chain.name}:$txId');
    if (isNew) marked.add('${chain.name}:$txId');
    return Right(isNew);
  }

  @override
  Future<Either<StorageFailure, Unit>> bulkMark(
    Iterable<({ChainId chain, String txId})> entries,
  ) async => const Right(unit);

  @override
  Future<Either<StorageFailure, bool>> isBaselineComplete() async =>
      const Right(true);

  @override
  Future<Either<StorageFailure, Unit>> setBaselineComplete() async =>
      const Right(unit);

  @override
  Future<Either<StorageFailure, int?>> getImportedAtMs() async =>
      Right(importedAt);

  @override
  Future<Either<StorageFailure, Unit>> setImportedAtMs(int ms) async =>
      const Right(unit);

  @override
  Future<Either<StorageFailure, Unit>> clear() async => const Right(unit);
}

void main() {
  // The import of a long history ends with thousands of events at once, and
  // each row of the ledger is a write of its own on the UI isolate.
  test('the history from before the import is neither announced nor written '
      'to the ledger, and a payment after it is', () async {
    final h = SyncHarness();
    addTearDown(h.dispose);
    await h.liquid.connect(testCredentials);
    await h.sync.start();
    await settle();

    // The fixtures confirm their transactions at one fixed time.
    final old = txDto(
      id: 'old',
      chain: ChainDto.liquid,
      status: StatusDto.confirmed,
      assetId: lbtcAssetId,
    );
    final at = old.timestampMs.toInt();
    for (final (importedAt, announced) in [
      (at + 1, <String>[]),
      (at, ['old']),
    ]) {
      final ledger = _Ledger(importedAt);
      final notifier = V2TransactionNotifier(
        orchestrator: h.sync,
        registry: ledger,
        transactionStore: h.store,
        logger: h.logger,
      );
      addTearDown(notifier.dispose);
      notifier.setHomeReached();
      final seen = <TransactionStatusEvent>[];
      notifier.notifications.listen(seen.add);
      await settle();

      h.core.returns(#liquidTakeEvents, [createdEvent(old)], once: true);
      await h.sync.refresh();
      await settle();

      expect(seen.map((e) => e.transactionId), announced);
      expect(ledger.marked.where((m) => m.startsWith('liquid:')), [
        for (final id in announced) 'liquid:$id',
      ]);
      await notifier.dispose();
    }
  });
}
