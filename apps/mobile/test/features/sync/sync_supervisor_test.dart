import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/sync/data/sync_supervisor.dart';
import 'package:mooze_mobile/features/sync/domain/sync_freshness.dart';

import '../../support/fake_mooze_core.dart';
import 'sync_harness.dart';

/// The core calls of connection and sync. A supervisor makes no other.
const _connectionAndSync = {
  'liquidConnect',
  'liquidDisconnect',
  'liquidSync',
  'liquidTakeEvents',
  'bitcoinConnect',
  'bitcoinDisconnect',
  'bitcoinSync',
  'bitcoinTakeEvents',
  'opsRecordSync',
};

const _second = Duration(seconds: 1);

/// How many times the app logged [tag].
int _logged(SyncHarness h, String tag) =>
    h.logger.logs.where((r) => r.tag == tag).length;

/// Opens the wallet of [h] and starts its supervisor. The app, its sync
/// and the supervisor stop at the end of the test.
Future<SyncSupervisor> _open(SyncHarness h) async {
  final started = h.app.start();
  await settle();
  await started;
  final supervisor = h.supervisor()..start();
  addTearDown(() async {
    await supervisor.dispose();
    await h.dispose();
  });
  return supervisor;
}

/// Moves the supervisor's time on by [step], and lets what fired run.
Future<void> _elapse(SyncHarness h, Duration step) async {
  h.timers.elapse(step);
  await settle();
}

void main() {
  group('a chain whose connect failed', () {
    test('is connected again at the first check, a minute later', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
      final h = SyncHarness(core: core);
      final supervisor = await _open(h);
      expect(h.app.currentState.phase, AppPhase.ready);
      expect(h.sync.disconnectedChains, {ChainId.liquid});

      await _elapse(h, SyncSupervisor.defaultInterval - _second);
      expect(core.count(#liquidConnect), 1, reason: 'not before a minute');

      await _elapse(h, _second);
      expect(core.count(#liquidConnect), 2);
      expect(h.sync.disconnectedChains, isEmpty);
      expect(supervisor.failures, 0);
      expect(
        h.sync.currentState.lastSuccessAtByChain.keys,
        contains(ChainId.liquid),
      );
    });

    test('is tried again after a wait that doubles with each failure, up to '
        '5 min, and back to a minute once it connects', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage);
      final h = SyncHarness(core: core);
      final supervisor = await _open(h);
      var tries = 1;

      for (final wait in const [60, 120, 240, 300, 300]) {
        await _elapse(h, Duration(seconds: wait - 1));
        expect(core.count(#liquidConnect), tries, reason: 'before ${wait}s');
        await _elapse(h, _second);
        expect(core.count(#liquidConnect), ++tries, reason: 'at ${wait}s');
      }
      expect(supervisor.failures, 5);
      expect(supervisor.nextDelay, SyncSupervisor.defaultMaxInterval);

      // The storage is back.
      core.answer<void>(#liquidConnect, (_) {});
      await _elapse(h, const Duration(minutes: 5));
      expect(h.sync.disconnectedChains, isEmpty);
      expect(supervisor.failures, 0);
      expect(supervisor.nextDelay, SyncSupervisor.defaultInterval);
      expect(h.timers.pending, 1);
    });

    test('is left alone in the background, and checked at once back in the '
        'foreground', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
      final h = SyncHarness(core: core);
      final supervisor = await _open(h);

      supervisor.setForeground(false);
      expect(supervisor.isScheduled, isFalse);
      await _elapse(h, const Duration(minutes: 30));
      supervisor.onConnectivityRegained();
      await settle();
      expect(core.count(#liquidConnect), 1, reason: 'nothing in background');
      expect(supervisor.isScheduled, isFalse);

      supervisor.setForeground(true);
      await settle();
      expect(core.count(#liquidConnect), 2);
      expect(h.sync.disconnectedChains, isEmpty);
      expect(supervisor.isScheduled, isTrue);
    });

    test('is checked at once when the device is back online', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
      final h = SyncHarness(core: core);
      final supervisor = await _open(h);

      supervisor.onConnectivityRegained();
      await settle();

      expect(core.count(#liquidConnect), 2);
      expect(h.sync.disconnectedChains, isEmpty);
    });

    test(
      'one attempt at a time: a trigger during an attempt joins it',
      () async {
        final core = FakeMoozeCore();
        core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
        final held = core.hold<void>(#liquidConnect, once: true);
        final h = SyncHarness(core: core);
        final supervisor = await _open(h);

        final manual = supervisor.retryNow();
        await held.arrived;

        supervisor.onConnectivityRegained();
        supervisor.setForeground(false);
        supervisor.setForeground(true);
        final again = supervisor.retryNow();
        await _elapse(h, const Duration(minutes: 30));
        expect(core.count(#liquidConnect), 2, reason: 'boot, then one attempt');
        expect(supervisor.isScheduled, isFalse, reason: 'no check meanwhile');

        held.release(null);
        await manual;
        await again;
        await settle();
        expect(h.sync.disconnectedChains, isEmpty);
        expect(core.count(#liquidConnect), 2);
        expect(
          _logged(h, 'sync.supervisor.reconnect'),
          1,
          reason: 'one attempt',
        );
        expect(supervisor.isScheduled, isTrue);
      },
    );

    test('stays down once the sync stopped: a wallet being deleted is never '
        'connected again', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
      final h = SyncHarness(core: core);
      final supervisor = await _open(h);

      // The delete stops the sync first; the app stays ready meanwhile.
      await h.sync.stop();
      supervisor.onConnectivityRegained();
      await _elapse(h, const Duration(minutes: 30));
      await supervisor.retryNow();

      expect(h.app.currentState.phase, AppPhase.ready);
      expect(core.count(#liquidConnect), 1);
      expect(_logged(h, 'sync.supervisor.reconnect'), 0);
      expect(
        supervisor.failures,
        0,
        reason: 'nothing to recover is no failure',
      );
    });
  });

  group('a failed boot', () {
    test('is tried again, and the wallet opens', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
      core.fails(#bitcoinConnect, CoreErrorKind.storage, once: true);
      final h = SyncHarness(core: core);
      final supervisor = await _open(h);
      expect(h.app.currentState.phase, AppPhase.error);
      expect(h.sync.isRunning, isFalse);

      await _elapse(h, SyncSupervisor.defaultInterval);

      expect(h.app.currentState.phase, AppPhase.ready);
      expect(h.sync.isRunning, isTrue);
      expect(h.sync.disconnectedChains, isEmpty);
      expect(supervisor.failures, 0);
    });

    test(
      'is tried again after a growing wait while it keeps failing',
      () async {
        final core = FakeMoozeCore();
        core.fails(#liquidConnect, CoreErrorKind.storage);
        core.fails(#bitcoinConnect, CoreErrorKind.storage);
        final h = SyncHarness(core: core);
        final supervisor = await _open(h);
        var boots = 1;

        for (final wait in const [60, 120, 240, 300]) {
          await _elapse(h, Duration(seconds: wait - 1));
          expect(core.count(#bitcoinConnect), boots, reason: 'before ${wait}s');
          await _elapse(h, _second);
          expect(core.count(#bitcoinConnect), ++boots, reason: 'at ${wait}s');
          expect(h.app.currentState.phase, AppPhase.error);
        }
        expect(supervisor.failures, 4);
        expect(h.timers.pending, 1, reason: 'one supervisor, one timer');
      },
    );
  });

  group('data that did not sync', () {
    test('a start offline syncs once the device is back online, without '
        'waiting for the next tick', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidSync, CoreErrorKind.network, once: true);
      core.fails(#bitcoinSync, CoreErrorKind.network, once: true);
      final h = SyncHarness(core: core);
      final supervisor = await _open(h);
      expect(
        SyncFreshness.of(h.sync.currentState, h.clock.now()).level,
        SyncFreshnessLevel.failed,
      );

      supervisor.onConnectivityRegained();
      await settle();

      expect(
        SyncFreshness.of(h.sync.currentState, h.clock.now()).level,
        SyncFreshnessLevel.fresh,
      );
      expect(core.count(#liquidSync), 2);
    });

    test('fresh data is not refreshed again: the sync ticker keeps it '
        'fresh', () async {
      final core = FakeMoozeCore();
      final h = SyncHarness(core: core);
      final supervisor = await _open(h);
      final syncs = core.count(#bitcoinSync);

      supervisor.onConnectivityRegained();
      await settle();

      expect(core.count(#bitcoinSync), syncs);
    });
  });

  test('only connects and syncs: no other call reaches the core', () async {
    final core = FakeMoozeCore();
    core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
    core.fails(#bitcoinConnect, CoreErrorKind.storage, once: true);
    core.fails(#liquidSync, CoreErrorKind.network, once: true);
    final h = SyncHarness(core: core);
    final supervisor = await _open(h);

    await _elapse(h, const Duration(minutes: 20));
    supervisor.onConnectivityRegained();
    supervisor.setForeground(false);
    supervisor.setForeground(true);
    await supervisor.retryNow();
    await settle();

    expect(h.app.currentState.phase, AppPhase.ready);
    expect(
      core.calls.map((c) => c.name).toSet().difference(_connectionAndSync),
      isEmpty,
    );
    expect(core.unscripted, isEmpty);
  });
}
