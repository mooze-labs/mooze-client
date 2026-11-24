import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/services/service_state.dart';
import 'package:mooze_mobile/features/sync/domain/sync_config.dart';
import 'package:mooze_mobile/features/sync/domain/sync_freshness.dart';

import '../../support/fake_mooze_core.dart';
import 'sync_harness.dart';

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
  });
}
