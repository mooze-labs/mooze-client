import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/sync/data/sync_supervisor.dart';
import 'package:mooze_mobile/features/sync/domain/sync_freshness.dart';
import 'package:mooze_mobile/features/sync/domain/sync_state.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_freshness_provider.dart';

import '../../../../support/fake_clock.dart';
import '../../../../support/fake_mooze_core.dart';
import '../../../sync/sync_harness.dart';

/// The app's phase and the sync, as the test sets them.
class _World {
  _World() {
    container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith(
          (ref) => _replay(() => _app, _apps.stream),
        ),
        syncStateProvider.overrideWith(
          (ref) => _replay(() => _sync, _syncs.stream),
        ),
        clockProvider.overrideWithValue(clock),
      ],
    );
    // Both streams listen from the start, as on the home screen.
    container.listen(appStateProvider, (_, _) {});
    container.listen(syncStateProvider, (_, _) {});
  }

  final clock = FakeClock();
  final _apps = StreamController<AppState>.broadcast();
  final _syncs = StreamController<SyncState>.broadcast();
  AppState? _app;
  SyncState? _sync;
  late final ProviderContainer container;

  /// Both chains synced [ago].
  SyncState synced(Duration ago) => SyncState(
    phase: SyncPhase.cooling,
    perChain: const {},
    lastSuccessAtByChain: {
      ChainId.liquid: clock.now().subtract(ago),
      ChainId.bitcoin: clock.now().subtract(ago),
    },
  );

  void set({AppState? app, SyncState? sync}) {
    if (app != null) _apps.add(_app = app);
    if (sync != null) _syncs.add(_sync = sync);
  }

  void dispose() {
    container.dispose();
    _apps.close();
    _syncs.close();
  }
}

/// The latest value at the time of the listen, then every change.
Stream<T> _replay<T>(T? Function() latest, Stream<T> changes) async* {
  final value = latest();
  if (value != null) yield value;
  yield* changes;
}

Future<void> _flush() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

const _ready = AppState(phase: AppPhase.ready);

void main() {
  group('the freshness of the balances', () {
    late _World w;
    late ProviderSubscription<SyncFreshness> sub;

    setUp(() {
      w = _World();
      sub = w.container.listen(balanceFreshnessProvider, (_, _) {});
    });
    tearDown(() {
      sub.close();
      w.dispose();
    });

    test('is failed when the wallet did not open', () async {
      w.set(app: const AppState(phase: AppPhase.error));
      await _flush();
      expect(sub.read(), SyncFreshness.bootFailed);
    });

    test('tells nothing while the wallet opens', () async {
      w.set(
        app: const AppState(phase: AppPhase.booting),
        sync: w.synced(const Duration(minutes: 30)),
      );
      await _flush();
      expect(sub.read().level, SyncFreshnessLevel.pending);
    });

    test('follows the per-chain sync times of the open wallet', () async {
      w.set(app: _ready, sync: w.synced(const Duration(minutes: 4)));
      await _flush();
      expect(
        sub.read(),
        const SyncFreshness(
          SyncFreshnessLevel.stale,
          age: Duration(minutes: 4),
        ),
      );

      w.set(sync: w.synced(Duration.zero));
      await _flush();
      expect(sub.read().level, SyncFreshnessLevel.fresh);
    });
  });

  testWidgets('moves on as the data ages, with no new sync', (tester) async {
    final w = _World();
    final sub = w.container.listen(balanceFreshnessProvider, (_, _) {});
    w.set(app: _ready, sync: w.synced(const Duration(seconds: 90)));
    await tester.pump();
    await tester.pump();
    expect(sub.read().level, SyncFreshnessLevel.fresh);

    // At 2 min 1 s it is still fresh: the note waits for 3 min.
    w.clock.advance(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 31));
    expect(sub.read().level, SyncFreshnessLevel.fresh);

    // At 3 min 1 s it is stale.
    w.clock.advance(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(sub.read().level, SyncFreshnessLevel.stale);
    expect(sub.read().age, const Duration(minutes: 3));

    // At 10 min 1 s it failed.
    w.clock.advance(const Duration(minutes: 7));
    await tester.pump(const Duration(minutes: 7));
    expect(sub.read().level, SyncFreshnessLevel.failed);
    expect(sub.read().age, const Duration(minutes: 10));

    sub.close();
    w.dispose();
    // The disposal leaves no timer behind.
    await tester.pump(const Duration(minutes: 2));
  });

  group('the sync pill of the wallet screens', () {
    test('shows while the wallet opens for the first time', () {
      expect(isOpeningWallet(null), isTrue);
      expect(isOpeningWallet(AppState.uninitialized), isTrue);
      expect(isOpeningWallet(const AppState(phase: AppPhase.booting)), isTrue);
    });

    test('ends when the boot fails', () {
      expect(isOpeningWallet(const AppState(phase: AppPhase.error)), isFalse);
    });

    test('ends once the wallet opened', () {
      final opened = AppState(phase: AppPhase.ready, readyAt: DateTime(2026));
      expect(isOpeningWallet(opened), isFalse);
    });

    test(
      'shows during a sync, and ends with it or with a failed boot',
      () async {
        final w = _World();
        addTearDown(w.dispose);
        final sub = w.container.listen(walletLoadingProvider, (_, _) {});
        addTearDown(sub.close);
        final opened = AppState(phase: AppPhase.ready, readyAt: DateTime(2026));

        w.set(
          app: opened,
          sync: const SyncState(phase: SyncPhase.running, perChain: {}),
        );
        await _flush();
        expect(sub.read(), isTrue);

        w.set(
          sync: const SyncState(phase: SyncPhase.cooling, perChain: {}),
        );
        await _flush();
        expect(sub.read(), isFalse);

        w.set(app: const AppState(phase: AppPhase.booting));
        await _flush();
        expect(sub.read(), isTrue, reason: 'a boot runs');

        w.set(app: const AppState(phase: AppPhase.error));
        await _flush();
        expect(sub.read(), isFalse);
      },
    );
  });

  test('a boot that the supervisor tries again shows in the sync pill, as '
      'the first boot does', () async {
    final core = FakeMoozeCore();
    core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
    core.fails(#bitcoinConnect, CoreErrorKind.storage, once: true);
    final retried = core.hold<void>(#liquidConnect, once: true);
    final h = SyncHarness(core: core);
    final supervisor = h.supervisor();
    final container = ProviderContainer(
      overrides: [
        appStateProvider.overrideWith((ref) => h.app.state),
        syncStateProvider.overrideWith((ref) => h.sync.state),
        clockProvider.overrideWithValue(h.clock),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await supervisor.dispose();
      await h.dispose();
    });
    final pill = container.listen(walletLoadingProvider, (_, _) {});
    await settle();
    expect(pill.read(), isTrue, reason: 'the first boot');

    final boot = h.app.start();
    await settle();
    await boot;
    expect(h.app.currentState.phase, AppPhase.error);
    expect(pill.read(), isFalse, reason: 'a failed boot ends it');

    // The periodic check of the supervisor tries the boot again.
    supervisor.start();
    h.timers.elapse(SyncSupervisor.defaultInterval);
    await retried.arrived;
    await settle();
    expect(h.app.currentState.phase, AppPhase.booting);
    expect(pill.read(), isTrue, reason: 'the retry shows in the pill');

    retried.release(null);
    await settle();
    expect(h.app.currentState.phase, AppPhase.ready);
    expect(supervisor.failures, 0);
  });
}
