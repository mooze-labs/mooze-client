
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/sync_progress.dart';
import 'package:mooze_mobile/domain/services/wallet_service.dart';
import 'package:mooze_mobile/infra/core/first_sync_gate.dart';

import '../../features/sync/sync_harness.dart';
import '../../support/fake_time.dart';
import 'core_test_fixtures.dart';

/// Runs [work] to its end on the fake time of [tester].
Future<T> _ended<T>(WidgetTester tester, Future<T> work) async {
  var done = false;
  final result = work.whenComplete(() => done = true);
  await settleFakeTime(tester);
  expect(done, isTrue, reason: 'it waits for nothing');
  return result;
}

void main() {
  for (final (chain, connect, sync, balance, service) in [
    (
      ChainDto.liquid,
      #liquidConnect,
      #liquidSync,
      #liquidBalance,
      (SyncHarness h) => h.liquid as WalletService,
    ),
    (
      ChainDto.bitcoin,
      #bitcoinConnect,
      #bitcoinSync,
      #bitcoinBalance,
      (SyncHarness h) => h.bitcoin as WalletService,
    ),
  ]) {
    testWidgets('a call of the ${chain.name} wallet gives up on the first '
        'sync, which goes on to its end', (tester) async {
      final h = SyncHarness();
      final wallet = service(h);
      expect(wallet.firstSync, isNull);
      await _ended(tester, wallet.connect(testCredentials));
      expect(h.core.count(connect), 1);

      // The core holds the wallet: neither the sync nor a read answers.
      final syncing = h.core.hold<SyncOutcomeDto>(sync);
      final reading = h.core.hold<BalanceDto>(balance);
      h.core.firstSyncs[chain] = const SyncProgressDto(
        step: SyncStepDto.transactions,
        done: 400,
        total: 15000,
      );
      var synced = false;
      final first = wallet.sync().whenComplete(() => synced = true);
      await settleFakeTime(tester);
      expect(
        wallet.firstSync,
        const SyncProgress(SyncStep.transactions, done: 400, total: 15000),
      );

      final read = wallet.getBalance();
      await settleFakeTime(tester);
      await tester.pump(FirstSyncGate.patience);
      final failed = await _ended(tester, read);
      expect(failed.getLeft().toNullable()!.message, contains('first sync'));
      expect(reading.waiting, 1, reason: 'the core still has that call');

      // Longer than any later sync may take.
      await tester.pump(const Duration(minutes: 10));
      expect(synced, isFalse);

      h.core.firstSyncs.clear();
      syncing.release(syncDto(chain, fetched: 15000, changed: 15000));
      reading.release(balanceDto(chain, const {}));
      expect((await _ended(tester, first)).isRight(), isTrue);
      expect(wallet.firstSync, isNull);

      await _ended(tester, h.liquid.dispose());
      await _ended(tester, h.bitcoin.dispose());
    });
  }
}
