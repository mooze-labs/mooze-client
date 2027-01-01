import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/transaction.dart';
import 'package:mooze_mobile/domain/events/transaction_event.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/services/service_state.dart';
import 'package:mooze_mobile/features/sync/data/sync_orchestrator_impl.dart';
import 'package:mooze_mobile/features/sync/domain/sync_config.dart';
import 'package:mooze_mobile/features/sync/domain/sync_freshness.dart';
import 'package:mooze_mobile/features/sync/domain/sync_state.dart';
import 'package:mooze_mobile/features/sync/domain/sync_strategy.dart';

import '../../infra/core/core_test_fixtures.dart'
    show createdEvent, syncDto, txDto;
import '../../support/fake_mooze_core.dart';
import '../../support/fake_time.dart';
import 'sync_harness.dart';

const _ms = Duration(milliseconds: 1);

/// The sync of the tests that need no first refresh at its start.
const _noStartupSync = SyncConfig(startupSyncOnBoot: false);

/// A store in memory that records each batch the sync writes, and what
/// the sync said of its chains at that moment.
class _RecordingStore extends MemoryTransactionStore {
  final batches = <List<String>>[];
  final syncedAtWrite = <Set<ChainId>>[];
  SyncOrchestratorImpl? sync;

  /// What the next writes answer instead of storing; a [StateError]
  /// throws.
  Object? refusal;

  @override
  Future<Either<StorageFailure, Unit>> upsertAll(List<Transaction> txs) async {
    batches.add([for (final tx in txs) tx.id]);
    syncedAtWrite.add({...?sync?.currentState.firstSyncedChains});
    final r = refusal;
    if (r is StateError) throw r;
    if (r is StorageFailure) return Left(r);
    return super.upsertAll(txs);
  }
}

/// A sync over the chains of [h] that writes to [store].
SyncOrchestratorImpl _syncOn(
  SyncHarness h,
  _RecordingStore store, {
  SyncConfig config = const SyncConfig(),
}) {
  final sync = SyncOrchestratorImpl(
    liquid: h.liquid,
    bitcoin: h.bitcoin,
    transactionStore: store,
    config: config,
    logger: h.logger,
    clock: h.clock,
  );
  store.sync = sync;
  return sync;
}

/// The log records of [tag].
List<Map<String, Object?>> _logged(SyncHarness h, String tag) => [
  for (final r in h.logger.logs)
    if (r.tag == tag) r.fields,
];

Future<void> _connectBoth(SyncHarness h) async {
  await h.liquid.connect(testCredentials);
  await h.bitcoin.connect(testCredentials);
}

/// Stops and disposes [h] on the fake time of [tester].
Future<void> _dispose(WidgetTester tester, SyncHarness h) async {
  var done = false;
  final disposed = h.dispose().whenComplete(() => done = true);
  await settleFakeTime(tester);
  expect(done, isTrue, reason: 'the disposal waits for nothing');
  await disposed;
}

void main() {
  group('the time of the last sync', () {
    test('is kept per chain: a chain that stops answering keeps its own '
        'time while the other moves on', () async {
      final core = FakeMoozeCore();
      final h = SyncHarness(core: core);
      addTearDown(h.dispose);
      await h.liquid.connect(testCredentials);
      await h.bitcoin.connect(testCredentials);

      await h.sync.refresh();
      final first = h.clock.now();
      expect(h.sync.currentState.lastSuccessAtByChain, {
        ChainId.liquid: first,
        ChainId.bitcoin: first,
      });
      expect(h.sync.currentState.failedChains, isEmpty);

      // Esplora goes down for Bitcoin only.
      h.clock.advance(const Duration(minutes: 4));
      core.fails(#bitcoinSync, CoreErrorKind.network, once: true);
      await h.sync.refresh();

      final state = h.sync.currentState;
      expect(state.lastSuccessAtByChain[ChainId.liquid], h.clock.now());
      expect(state.lastSuccessAtByChain[ChainId.bitcoin], first);
      expect(state.failedChains, {ChainId.bitcoin});
      // The aggregate time moved on: alone it hides the stale chain.
      expect(state.lastSuccessAt, h.clock.now());
      expect(
        SyncFreshness.of(state, h.clock.now()).level,
        SyncFreshnessLevel.stale,
      );

      // Bitcoin answers again.
      h.clock.advance(const Duration(minutes: 1));
      await h.sync.refresh();
      expect(h.sync.currentState.failedChains, isEmpty);
      expect(
        h.sync.currentState.lastSuccessAtByChain[ChainId.bitcoin],
        h.clock.now(),
      );
    });

    test('a chain that is not connected counts as failed, never as '
        'synced', () async {
      final h = SyncHarness();
      addTearDown(h.dispose);
      await h.bitcoin.connect(testCredentials);

      await h.sync.refresh();

      final state = h.sync.currentState;
      expect(state.failedChains, {ChainId.liquid});
      expect(state.lastSuccessAtByChain.keys, [ChainId.bitcoin]);
      expect(
        SyncFreshness.of(state, h.clock.now()).level,
        SyncFreshnessLevel.failed,
      );
    });

    test('a stop forgets the times of the wallet', () async {
      final h = SyncHarness();
      addTearDown(h.dispose);
      await h.liquid.connect(testCredentials);
      await h.bitcoin.connect(testCredentials);
      await h.sync.start();
      expect(h.sync.currentState.lastSuccessAtByChain, hasLength(2));

      await h.sync.stop();

      expect(h.sync.currentState.lastSuccessAtByChain, isEmpty);
      expect(h.sync.currentState.failedChains, isEmpty);
    });
  });

  group('a reconnect', () {
    test(
      'connects again a chain whose connect failed, then syncs it',
      () async {
        final core = FakeMoozeCore();
        core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
        final h = SyncHarness(core: core);
        addTearDown(h.dispose);
        await h.liquid.connect(testCredentials);
        await h.bitcoin.connect(testCredentials);
        await h.sync.start();
        expect(h.sync.disconnectedChains, {ChainId.liquid});

        final r = await h.sync.reconnect(credentials: testCredentials);

        expect(r.isRight(), isTrue);
        expect(h.sync.disconnectedChains, isEmpty);
        expect(h.sync.currentState.failedChains, isEmpty);
        expect(
          h.sync.currentState.lastSuccessAtByChain.keys,
          containsAll([ChainId.liquid, ChainId.bitcoin]),
        );
        // Only the failed chain was touched.
        expect(core.count(#liquidConnect), 2);
        expect(core.count(#bitcoinConnect), 1);
      },
    );

    test(
      'leaves a connect still running to finish: one attempt per chain',
      () async {
        final core = FakeMoozeCore();
        final held = core.hold<void>(#liquidConnect, once: true);
        final h = SyncHarness(core: core);
        addTearDown(h.dispose);
        await h.bitcoin.connect(testCredentials);
        // The boot's connect is still running.
        final bootConnect = h.liquid.connect(testCredentials);
        await held.arrived;
        await h.sync.start();
        expect(h.liquid.currentState.lifecycle, ServiceLifecycle.connecting);

        final r = await h.sync.reconnect(credentials: testCredentials);

        expect(r.isRight(), isTrue, reason: 'Bitcoin still syncs');
        expect(core.count(#liquidConnect), 1);
        expect(core.count(#liquidDisconnect), 0);
        expect(h.sync.disconnectedChains, {ChainId.liquid});

        held.release(null);
        await bootConnect;
        expect(h.sync.disconnectedChains, isEmpty);
      },
    );

    test('gives up on a connect that does not answer after the connect '
        'timeout, so the sync is free again', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
      final held = core.hold<void>(#liquidConnect, once: true);
      final h = SyncHarness(
        core: core,
        config: const SyncConfig(
          connectTimeout: Duration(milliseconds: 300),
          startupSyncOnBoot: false,
        ),
      );
      addTearDown(h.dispose);
      // Before the disposal, which a held connect would block.
      addTearDown(() => held.release(null));
      await h.liquid.connect(testCredentials);
      await h.bitcoin.connect(testCredentials);
      await h.sync.start();

      var done = false;
      final reconnect = h.sync
          .reconnect(credentials: testCredentials)
          .whenComplete(() => done = true);
      await held.arrived;
      await settle();
      expect(done, isFalse, reason: 'waits for the connect meanwhile');

      final r = await reconnect.timeout(const Duration(seconds: 5));
      expect(r.isRight(), isTrue, reason: 'Bitcoin still syncs');
      expect(held.waiting, 1, reason: 'the connect itself goes on');
      expect(h.sync.disconnectedChains, {ChainId.liquid});

      // The mutex is free: a refresh runs.
      expect((await h.sync.refresh()).isRight(), isTrue);

      held.release(null);
      await settle();
      expect(h.sync.disconnectedChains, isEmpty);
    });

    test('does nothing once the sync is stopped: a wallet being deleted '
        'stays down', () async {
      final core = FakeMoozeCore();
      final h = SyncHarness(core: core);
      addTearDown(h.dispose);
      await h.bitcoin.connect(testCredentials);
      await h.sync.start();
      await h.sync.stop();

      final r = await h.sync.reconnect(credentials: testCredentials);

      expect(r.isLeft(), isTrue);
      expect(core.count(#liquidConnect), 0);
      expect(h.sync.isRunning, isFalse);
    });

    test('fails with the reason when no chain is up after it', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage);
      core.fails(#bitcoinConnect, CoreErrorKind.storage);
      final h = SyncHarness(core: core);
      addTearDown(h.dispose);
      await _connectBoth(h);
      await h.sync.start();

      final r = await h.sync.reconnect(credentials: testCredentials);

      final f = r.getLeft().toNullable()!;
      expect(f.message, startsWith('reconnect: no service operational'));
      expect(core.count(#liquidConnect), 2);
      expect(core.count(#bitcoinConnect), 2);
      expect(h.sync.disconnectedChains, {ChainId.liquid, ChainId.bitcoin});
    });

    testWidgets('gives up on a silent connect at 45 s by default, and the '
        'sync waits for nothing longer', (tester) async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
      final held = core.hold<void>(#liquidConnect, once: true);
      final h = SyncHarness(core: core, config: _noStartupSync);
      await _connectBoth(h);
      await h.sync.start();

      var done = false;
      final reconnect = h.sync
          .reconnect(credentials: testCredentials)
          .whenComplete(() => done = true);
      await settleFakeTime(tester);
      await held.arrived;
      var refreshed = false;
      final refresh = h.sync.refresh().whenComplete(() => refreshed = true);

      await tester.pump(const Duration(seconds: 45) - _ms);
      expect(done, isFalse);
      expect(refreshed, isFalse, reason: 'a refresh waits for the reconnect');

      await tester.pump(_ms);
      expect(done, isTrue);
      expect((await reconnect).isRight(), isTrue, reason: 'Bitcoin syncs');
      expect(
        _logged(h, 'sync.reconnect.failed').single['reason'],
        'reconnect timeout',
      );
      await settleFakeTime(tester);
      expect(refreshed, isTrue);
      await refresh;

      held.release(null);
      await settleFakeTime(tester);
      expect(h.sync.disconnectedChains, isEmpty);
      await _dispose(tester, h);
    });
  });

  group('refreshes asked together', () {
    test('of the same kind run one sync, and share its result', () async {
      final core = FakeMoozeCore();
      final h = SyncHarness(core: core);
      addTearDown(h.dispose);
      await _connectBoth(h);

      final first = h.sync.refresh();
      final second = h.sync.refresh();

      expect(second, same(first));
      expect((await first).isRight(), isTrue);
      expect(core.count(#liquidSync), 1);
      expect(core.count(#bitcoinSync), 1);
    });

    test('of different kinds run one after the other: the syncs of a chain '
        'never overlap', () async {
      final core = FakeMoozeCore();
      final held = core.hold<SyncOutcomeDto>(#liquidSync, once: true);
      final h = SyncHarness(core: core);
      addTearDown(h.dispose);
      await _connectBoth(h);

      final light = h.sync.refresh();
      await held.arrived;
      final full = h.sync.refresh(strategy: SyncStrategy.full);
      await settle();
      expect(core.count(#liquidSync), 1);
      expect(core.count(#bitcoinSync), 1, reason: 'the full one waits');

      held.release(syncDto(ChainDto.liquid));
      expect((await light).isRight(), isTrue);
      expect((await full).isRight(), isTrue);
      expect(core.count(#liquidSync), 2);
      expect(core.count(#bitcoinSync), 2);
    });

    test('a reconnect asked during a refresh waits for it: no chain is '
        'connected in the middle of a sync', () async {
      final core = FakeMoozeCore();
      core.fails(#bitcoinConnect, CoreErrorKind.storage, once: true);
      final held = core.hold<SyncOutcomeDto>(#liquidSync, once: true);
      final h = SyncHarness(core: core, config: _noStartupSync);
      addTearDown(h.dispose);
      await _connectBoth(h);
      await h.sync.start();

      final refresh = h.sync.refresh();
      await held.arrived;
      final reconnect = h.sync.reconnect(credentials: testCredentials);
      await settle();
      expect(core.count(#bitcoinConnect), 1);
      expect(core.count(#bitcoinDisconnect), 0);

      held.release(syncDto(ChainDto.liquid));
      await refresh;
      expect((await reconnect).isRight(), isTrue);
      expect(core.count(#bitcoinConnect), 2);
      expect(h.sync.disconnectedChains, isEmpty);
    });

    testWidgets('the ticker refreshes on its own, and a tick during a long '
        'refresh joins it', (tester) async {
      final core = FakeMoozeCore();
      final h = SyncHarness(
        core: core,
        config: const SyncConfig(
          tick: Duration(seconds: 10),
          startupSyncOnBoot: false,
        ),
      );
      await _connectBoth(h);
      await h.sync.start();
      expect(core.count(#bitcoinSync), 0);

      await tester.pump(const Duration(seconds: 10) - _ms);
      expect(core.count(#bitcoinSync), 0);
      await tester.pump(_ms);
      expect(core.count(#bitcoinSync), 1);

      // A sync of 35 s: the three ticks meanwhile join it.
      final held = core.hold<SyncOutcomeDto>(#bitcoinSync, once: true);
      await tester.pump(const Duration(seconds: 10));
      await held.arrived;
      await tester.pump(const Duration(seconds: 35));
      expect(core.count(#bitcoinSync), 2);
      expect(core.count(#liquidSync), 2);
      held.release(syncDto(ChainDto.bitcoin));
      await settleFakeTime(tester);

      await tester.pump(const Duration(seconds: 5));
      expect(core.count(#bitcoinSync), 3);
      expect(core.count(#liquidSync), 3);
      await _dispose(tester, h);
    });
  });

  group('a sync', () {
    test('gives each chain its time limit, which reaches the core', () async {
      final core = FakeMoozeCore();
      final h = SyncHarness(
        core: core,
        config: const SyncConfig(
          liquidTimeout: Duration(seconds: 30),
          bitcoinTimeout: Duration(seconds: 20),
        ),
      );
      addTearDown(h.dispose);
      await _connectBoth(h);

      await h.sync.refresh();

      expect(core.callsTo(#liquidSync).single.arg<int?>('timeoutMs'), 30000);
      expect(core.callsTo(#bitcoinSync).single.arg<int?>('timeoutMs'), 20000);
    });

    testWidgets('of a chain that never ends is given up at its time limit '
        'plus 5 s; the other chain still lands', (tester) async {
      final core = FakeMoozeCore();
      // The core answers the sync, then never hands over its events.
      final held = core.hold<List<TransactionEventDto>>(
        #liquidTakeEvents,
        once: true,
      );
      final h = SyncHarness(core: core);
      await _connectBoth(h);

      var done = false;
      final refresh = h.sync.refresh().whenComplete(() => done = true);
      await settleFakeTime(tester);
      await held.arrived;
      expect(h.sync.currentState.lastSuccessAtByChain.keys, [ChainId.bitcoin]);

      await tester.pump(const Duration(seconds: 65) - _ms);
      expect(done, isFalse);
      await tester.pump(_ms);
      expect(done, isTrue);

      expect((await refresh).isRight(), isTrue);
      expect(h.sync.currentState.phase, SyncPhase.cooling);
      expect(h.sync.currentState.failedChains, {ChainId.liquid});
      expect(_logged(h, 'sync.chain.failed').single, {
        'chain': 'liquid',
        'reason': 'sync hard timeout',
      });

      held.release(const []);
      await _dispose(tester, h);
    });

    test('writes the transactions it finds to the store, at once, before the '
        'chain counts as synced, then publishes them', () async {
      final core = FakeMoozeCore();
      core.returns<List<TransactionEventDto>>(#liquidTakeEvents, [
        createdEvent(txDto(id: 'tx-1', chain: ChainDto.liquid)),
        createdEvent(txDto(id: 'tx-2', chain: ChainDto.liquid)),
      ], once: true);
      final h = SyncHarness(core: core);
      final store = _RecordingStore();
      final sync = _syncOn(h, store, config: _noStartupSync);
      addTearDown(() async {
        await sync.dispose();
        await h.dispose();
      });
      final published = <TransactionEvent>[];
      sync.transactions.listen(published.add);
      await _connectBoth(h);
      await sync.start();

      expect((await sync.refresh()).isRight(), isTrue);
      await settle();

      expect(store.batches, [
        ['tx-1', 'tx-2'],
      ]);
      expect(store.syncedAtWrite.single, isNot(contains(ChainId.liquid)));
      expect(sync.currentState.firstSyncedChains, contains(ChainId.liquid));
      expect(store.rows.keys, ['tx-1', 'tx-2']);
      expect([for (final e in published) e.transaction.id], ['tx-1', 'tx-2']);
    });

    test('publishes none of the transactions the store refuses', () async {
      final core = FakeMoozeCore();
      core.returns<List<TransactionEventDto>>(#liquidTakeEvents, [
        createdEvent(txDto(id: 'tx-1', chain: ChainDto.liquid)),
      ], once: true);
      final h = SyncHarness(core: core);
      final store = _RecordingStore()
        ..refusal = const StorageFailure('disk full');
      final sync = _syncOn(h, store, config: _noStartupSync);
      addTearDown(() async {
        await sync.dispose();
        await h.dispose();
      });
      final published = <TransactionEvent>[];
      sync.transactions.listen(published.add);
      await _connectBoth(h);
      await sync.start();

      final r = await sync.refresh();
      await settle();

      expect(r.isRight(), isTrue, reason: 'the chain synced');
      expect(store.batches, [
        ['tx-1'],
      ]);
      expect(published, isEmpty);
      expect(
        _logged(h, 'sync.tx.persist.batch.failed').single['reason'],
        'disk full',
      );
    });

    testWidgets('of the ticker that throws is logged, and the next tick '
        'runs', (tester) async {
      final core = FakeMoozeCore();
      core.returns<List<TransactionEventDto>>(#liquidTakeEvents, [
        createdEvent(txDto(id: 'tx-1', chain: ChainDto.liquid)),
      ], once: true);
      final h = SyncHarness(core: core);
      final store = _RecordingStore()..refusal = StateError('store closed');
      final sync = _syncOn(h, store, config: _noStartupSync);
      await _connectBoth(h);
      await sync.start();

      await tester.pump(const Duration(minutes: 1));
      expect(_logged(h, 'sync.periodic.error'), hasLength(1));
      expect(core.count(#liquidSync), 1);

      store.refusal = null;
      await tester.pump(const Duration(minutes: 1));
      expect(core.count(#liquidSync), 2);
      expect(sync.currentState.phase, SyncPhase.cooling);
      expect(_logged(h, 'sync.periodic.error'), hasLength(1));

      var done = false;
      final disposed = sync.dispose().whenComplete(() => done = true);
      await settleFakeTime(tester);
      expect(done, isTrue);
      await disposed;
      await _dispose(tester, h);
    });
  });

  group('the import of a long history', () {
    /// Runs [work] to its end on the fake time of [tester].
    Future<T> ended<T>(WidgetTester tester, Future<T> work) async {
      var done = false;
      final result = work.whenComplete(() => done = true);
      await settleFakeTime(tester);
      expect(done, isTrue, reason: 'it waits for nothing');
      return result;
    }

    /// A sync whose Liquid chain still reads its history when the first
    /// refresh gives up waiting for it.
    Future<(SyncHarness, HeldCalls<SyncOutcomeDto>)> importing(
      WidgetTester tester,
    ) async {
      final core = FakeMoozeCore();
      final held = core.hold<SyncOutcomeDto>(#liquidSync, once: true);
      core.firstSyncs[ChainDto.liquid] = const SyncProgressDto(
        step: SyncStepDto.transactions,
        done: 300,
        total: 15000,
      );
      final h = SyncHarness(core: core, config: _noStartupSync);
      await _connectBoth(h);
      await h.sync.start();
      var done = false;
      final refresh = h.sync.refresh().whenComplete(() => done = true);
      await settleFakeTime(tester);
      await held.arrived;
      await tester.pump(const Duration(seconds: 65) - _ms);
      expect(done, isFalse);
      expect(h.sync.currentState.importingChains, isEmpty);
      await tester.pump(_ms);
      await settleFakeTime(tester);
      expect(done, isTrue);
      expect((await refresh).isRight(), isTrue);
      return (h, held);
    }

    testWidgets('goes on by itself, while the other chain keeps syncing, and '
        'lands as any sync', (tester) async {
      final (h, held) = await importing(tester);
      var state = h.sync.currentState;
      expect(state.phase, SyncPhase.cooling);
      expect(state.importingChains, {ChainId.liquid});
      expect(state.failedChains, isEmpty);
      expect(state.firstSyncedChains, {ChainId.bitcoin});
      expect(
        SyncFreshness.of(state, h.clock.now()).level,
        SyncFreshnessLevel.pending,
      );

      h.clock.advance(const Duration(minutes: 1));
      await ended(tester, h.sync.refresh());
      expect(h.core.count(#bitcoinSync), 2);
      expect(h.core.count(#liquidSync), 1, reason: 'the import still runs');
      state = h.sync.currentState;
      expect(state.importingChains, {ChainId.liquid});
      expect(state.lastSuccessAtByChain, {ChainId.bitcoin: h.clock.now()});

      h.core.returns(#liquidTakeEvents, [
        createdEvent(txDto(id: 'old', chain: ChainDto.liquid)),
      ], once: true);
      h.core.firstSyncs.clear();
      held.release(syncDto(ChainDto.liquid, fetched: 1, changed: 1));
      await settleFakeTime(tester);
      state = h.sync.currentState;
      expect(state.importingChains, isEmpty);
      expect(state.firstSyncedChains, {ChainId.bitcoin, ChainId.liquid});
      expect(state.lastSuccessAtByChain[ChainId.liquid], h.clock.now());
      expect(h.store.rows.keys, ['old']);

      await ended(tester, h.sync.refresh());
      expect(h.core.count(#liquidSync), 2);
      await _dispose(tester, h);
    });

    testWidgets('that fails counts as a failed sync, and the next refresh '
        'tries again', (tester) async {
      final (h, held) = await importing(tester);
      h.core.firstSyncs.clear();
      held.fail(CoreErrorKind.timeout);
      await settleFakeTime(tester);
      expect(h.sync.currentState.importingChains, isEmpty);
      expect(h.sync.currentState.failedChains, {ChainId.liquid});

      await ended(tester, h.sync.refresh());
      expect(h.sync.currentState.failedChains, isEmpty);
      expect(h.sync.currentState.firstSyncedChains, {
        ChainId.bitcoin,
        ChainId.liquid,
      });
      await _dispose(tester, h);
    });

    testWidgets('does not hide that the other chain failed, nor counts as '
        'synced by itself', (tester) async {
      final (h, held) = await importing(tester);
      final before = h.sync.currentState.lastSuccessAt;
      h.clock.advance(const Duration(minutes: 1));
      h.core.fails(#bitcoinSync, CoreErrorKind.network, once: true);

      expect((await ended(tester, h.sync.refresh())).isLeft(), isTrue);
      expect(h.sync.currentState.failedChains, {ChainId.bitcoin});
      expect(h.sync.currentState.importingChains, {ChainId.liquid});
      expect(h.sync.currentState.lastSuccessAt, before);

      await ended(tester, h.bitcoin.disconnect());
      await ended(tester, h.sync.refresh());
      expect(h.sync.currentState.lastSuccessAt, before);

      h.core.firstSyncs.clear();
      held.release(syncDto(ChainDto.liquid));
      await settleFakeTime(tester);
      await _dispose(tester, h);
    });

    testWidgets('of a stopped wallet tells nothing to the next one, whose own '
        'chains sync', (tester) async {
      final (h, held) = await importing(tester);
      await ended(tester, h.sync.stop());
      expect(h.sync.currentState.importingChains, isEmpty);

      h.core.firstSyncs.clear();
      held.release(syncDto(ChainDto.liquid));
      await settleFakeTime(tester);
      expect(h.sync.currentState.firstSyncedChains, isEmpty);

      await ended(tester, h.sync.start());
      await ended(tester, h.sync.refresh());
      expect(h.core.count(#liquidSync), 2);
      expect(h.sync.currentState.firstSyncedChains, {
        ChainId.bitcoin,
        ChainId.liquid,
      });
      await _dispose(tester, h);
    });

    testWidgets('whose transactions cannot be stored leaves the chain to the '
        'next refresh', (tester) async {
      final core = FakeMoozeCore();
      final held = core.hold<SyncOutcomeDto>(#liquidSync, once: true);
      core.firstSyncs[ChainDto.liquid] = const SyncProgressDto(
        step: SyncStepDto.saving,
        done: 0,
      );
      final h = SyncHarness(core: core);
      final store = _RecordingStore();
      final sync = _syncOn(h, store, config: _noStartupSync);
      await _connectBoth(h);
      await sync.start();
      final refresh = sync.refresh();
      await settleFakeTime(tester);
      await tester.pump(const Duration(seconds: 65));
      await settleFakeTime(tester);
      await refresh;

      core.returns(#liquidTakeEvents, [
        createdEvent(txDto(id: 'old', chain: ChainDto.liquid)),
      ], once: true);
      core.firstSyncs.clear();
      store.refusal = StateError('closed');
      held.release(syncDto(ChainDto.liquid));
      await settleFakeTime(tester);
      expect(sync.currentState.importingChains, isEmpty);
      expect(sync.currentState.firstSyncedChains, {ChainId.bitcoin});

      store.refusal = null;
      await ended(tester, sync.refresh());
      expect(sync.currentState.firstSyncedChains, {
        ChainId.bitcoin,
        ChainId.liquid,
      });
      await ended(tester, sync.dispose());
      await _dispose(tester, h);
    });
  });

  group('a stop', () {
    testWidgets('waits at most 5 s for a refresh in flight', (tester) async {
      final core = FakeMoozeCore();
      final h = SyncHarness(core: core, config: _noStartupSync);
      await _connectBoth(h);
      await h.sync.start();
      final held = core.hold<SyncOutcomeDto>(#liquidSync, once: true);
      final refresh = h.sync.refresh();
      await settleFakeTime(tester);
      await held.arrived;

      var stopped = false;
      final stop = h.sync.stop().whenComplete(() => stopped = true);
      await settleFakeTime(tester);
      expect(h.sync.isRunning, isFalse);

      await tester.pump(const Duration(seconds: 5) - _ms);
      expect(stopped, isFalse);
      await tester.pump(_ms);
      await settleFakeTime(tester);
      expect(stopped, isTrue);
      await stop;
      expect(_logged(h, 'sync.stop.drain_timeout'), hasLength(1));
      expect(h.sync.currentState.phase, SyncPhase.stopped);

      held.release(syncDto(ChainDto.liquid));
      await settleFakeTime(tester);
      await refresh;
      await _dispose(tester, h);
    });

    // A wallet deleted while its sync hangs: the stop gives up on the sync
    // after 5 s and clears the state, which the next wallet starts from.
    testWidgets('a refresh that outlives it leaves the state of the stopped '
        'wallet empty', (tester) async {
      final core = FakeMoozeCore();
      final h = SyncHarness(core: core, config: _noStartupSync);
      await _connectBoth(h);
      await h.sync.start();
      final held = core.hold<SyncOutcomeDto>(#liquidSync, once: true);
      final refresh = h.sync.refresh();
      await settleFakeTime(tester);
      await held.arrived;
      var stopped = false;
      final stop = h.sync.stop().whenComplete(() => stopped = true);
      await settleFakeTime(tester);
      await tester.pump(const Duration(seconds: 5));
      await settleFakeTime(tester);
      expect(stopped, isTrue);
      await stop;

      // The sync of the deleted wallet answers late.
      held.release(syncDto(ChainDto.liquid));
      await settleFakeTime(tester);
      await refresh;

      final state = h.sync.currentState;
      expect(state.phase, SyncPhase.stopped);
      expect(state.firstSyncedChains, isEmpty);
      expect(state.lastSuccessAtByChain, isEmpty);
      expect(state.failedChains, isEmpty);
      expect(state.lastSuccessAt, isNull);
      await _dispose(tester, h);
    });
  });
}
