import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/lifecycle/app_lifecycle_controller_impl.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/wallet_credentials.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/services/service_state.dart';
import 'package:mooze_mobile/features/boot/domain/boot_orchestrator.dart';
import 'package:mooze_mobile/features/boot/domain/boot_state.dart';
import 'package:mooze_mobile/features/sync/domain/sync_freshness.dart';
import 'package:mooze_mobile/features/sync/domain/sync_orchestrator.dart';
import 'package:mooze_mobile/features/sync/domain/sync_state.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/delete_wallet.dart';
import 'package:mooze_mobile/infra/core/core_dto_mapper.dart';
import 'package:mooze_mobile/shared/clock/clock.dart';

import '../../features/sync/sync_harness.dart';
import '../../infra/core/core_test_fixtures.dart';
import '../../support/fake_mooze_core.dart';

class _MockBoot extends Mock implements BootOrchestrator {}

class _MockSync extends Mock implements SyncOrchestrator {}

class _MockDelete extends Mock implements DeleteWalletUseCase {}

void main() {
  late _MockDelete delete;
  late AppLifecycleControllerImpl controller;
  late List<AppState> states;

  setUp(() {
    delete = _MockDelete();
    controller = AppLifecycleControllerImpl(
      boot: _MockBoot(),
      sync: _MockSync(),
      deleteWallet: delete,
      logger: MemoryLogger(),
      clock: const SystemClock(),
    );
    states = [];
    final sub = controller.state.listen(states.add);
    addTearDown(sub.cancel);
  });

  test('a delete that left some data still removed the wallet: the app '
      'starts over, and the caller learns what is left', () async {
    final partial = DeleteWalletResult.partial(const ['core_data']);
    when(() => delete()).thenAnswer((_) async => Right(partial));

    final result = await controller.deleteWalletAndReimport();
    await Future<void>.delayed(Duration.zero);

    expect(result.getRight().toNullable(), same(partial));
    // The seed, then the start over.
    expect(
      [for (final s in states) s.phase],
      [AppPhase.uninitialized, AppPhase.uninitialized],
    );
  });

  test('a failed delete leaves the app as it was', () async {
    when(() => delete()).thenAnswer(
      (_) async => const Left(CredentialFailure('keychain refused')),
    );

    final result = await controller.deleteWalletAndReimport();
    await Future<void>.delayed(Duration.zero);

    expect(result.isLeft(), isTrue);
    // Only the seed: nothing starts over.
    expect(states, hasLength(1));
  });

  test('a sync that cannot start leaves the wallet open, and says so in '
      'the log', () async {
    final boot = _MockBoot();
    final sync = _MockSync();
    final logger = MemoryLogger();
    const ready = BootState(phase: BootPhase.ready);
    when(() => boot.start()).thenAnswer((_) async => const Right(ready));
    when(() => boot.currentState).thenReturn(ready);
    when(
      () => sync.start(),
    ).thenAnswer((_) async => throw StateError('closed'));
    final app = AppLifecycleControllerImpl(
      boot: boot,
      sync: sync,
      deleteWallet: delete,
      logger: logger,
      clock: const SystemClock(),
    );

    final r = await app.start();
    await Future<void>.delayed(Duration.zero);

    expect(r.isRight(), isTrue);
    expect(app.currentState.phase, AppPhase.ready);
    expect(
      logger.logs.where((l) => l.tag == 'app.sync.start.failed'),
      hasLength(1),
    );
  });

  /// The app over its real boot, sync and chain services, over a fake
  /// core ([SyncHarness]).
  group('over the boot and sync of the app', () {
    int logged(SyncHarness h, String tag) =>
        h.logger.logs.where((r) => r.tag == tag).length;

    test('an offline cold start opens the wallet without waiting for the '
        'network: ready, its stored transactions kept, both chains '
        'failed', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidSync, CoreErrorKind.network);
      core.fails(#bitcoinSync, CoreErrorKind.network);
      final h = SyncHarness(core: core);
      addTearDown(h.dispose);
      // The transactions of the last session.
      await h.store.upsertAll([transactionFromDto(txDto(id: 'cached-1'))]);

      final r = await h.app.start();
      await settle();

      expect(r.getRight().toNullable()?.phase, AppPhase.ready);
      expect(h.app.currentState.failure, isNull);
      expect(logged(h, 'boot.auth.degraded'), 1);
      expect(h.sync.isRunning, isTrue);
      expect(h.sync.disconnectedChains, isEmpty);
      final sync = h.sync.currentState;
      expect(sync.failedChains, {ChainId.liquid, ChainId.bitcoin});
      expect(sync.lastSuccessAt, isNull);
      expect(sync.lastError, isNotNull);
      expect(
        SyncFreshness.of(sync, h.clock.now()).level,
        SyncFreshnessLevel.failed,
      );
      expect(h.store.rows.keys, ['cached-1']);
    });

    test('ready does not wait for the first sync', () async {
      final core = FakeMoozeCore();
      final held = core.hold<SyncOutcomeDto>(#liquidSync, once: true);
      final h = SyncHarness(core: core);
      addTearDown(h.dispose);

      final r = await h.app.start();
      await held.arrived;

      expect(r.getRight().toNullable()?.phase, AppPhase.ready);
      expect(h.app.currentState.readyAt, isNotNull);
      expect(h.sync.currentState.phase, SyncPhase.running);
      expect(
        h.sync.currentState.firstSyncedChains,
        isNot(contains(ChainId.liquid)),
      );

      held.release(syncDto(ChainDto.liquid));
      await settle();
      expect(h.sync.currentState.phase, SyncPhase.cooling);
      expect(h.sync.currentState.firstSyncedChains, contains(ChainId.liquid));
    });

    test('a failed boot is not terminal: the next start boots again from the '
        'first phase and opens the wallet', () async {
      final core = FakeMoozeCore();
      core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
      core.fails(#bitcoinConnect, CoreErrorKind.storage, once: true);
      final h = SyncHarness(core: core);
      addTearDown(h.dispose);

      final failed = await h.app.start();
      expect(failed.getLeft().toNullable(), isA<BootFailure>());
      expect(h.app.currentState.phase, AppPhase.error);
      expect(h.app.currentState.failure, isA<BootFailure>());
      expect(h.sync.isRunning, isFalse);

      final r = await h.app.start();
      await settle();

      expect(r.getRight().toNullable()?.phase, AppPhase.ready);
      expect(h.app.currentState.failure, isNull);
      expect(h.boot.currentState.phase, BootPhase.ready);
      expect(h.sync.isRunning, isTrue);
      expect(logged(h, 'boot.start.enter'), 2);
      expect(core.count(#liquidConnect), 2);
      expect(core.count(#bitcoinConnect), 2);
    });

    test('without a recovery phrase it asks for the setup, and starts no '
        'sync', () async {
      final h = SyncHarness();
      addTearDown(h.dispose);
      h.credentials.credentials = WalletCredentials.absent(AppNetwork.mainnet);

      final r = await h.app.start();
      await settle();

      expect(r.getRight().toNullable()?.phase, AppPhase.needsSetup);
      expect(h.sync.isRunning, isFalse);
      expect(h.core.count(#liquidConnect), 0);
    });

    test('while the wallet of an earlier installation waits for the user\'s '
        'choice, a start opens nothing', () async {
      final h = SyncHarness();
      addTearDown(h.dispose);
      final app = AppLifecycleControllerImpl(
        boot: h.boot,
        sync: h.sync,
        deleteWallet: delete,
        logger: h.logger,
        clock: h.clock,
        awaitingWalletChoice: () => true,
      );
      addTearDown(app.dispose);

      final r = await app.start();
      await settle();

      expect(r.getRight().toNullable()?.phase, AppPhase.awaitingWalletChoice);
      expect(app.currentState.failure, isNull);
      expect(h.boot.currentState.phase, BootPhase.idle);
      expect(h.sync.isRunning, isFalse);
      expect(h.core.calls, isEmpty);
    });

    test('starts asked together share one boot', () async {
      final core = FakeMoozeCore();
      final held = core.hold<void>(#liquidConnect, once: true);
      final h = SyncHarness(core: core);
      addTearDown(h.dispose);

      final first = h.app.start();
      await held.arrived;
      final second = h.app.start();
      held.release(null);

      expect(second, same(first));
      expect((await first).isRight(), isTrue);
      expect(logged(h, 'app.start.boot_begin'), 1);
      expect(core.count(#liquidConnect), 1);
    });

    test('a start of an open wallet boots nothing again', () async {
      final h = SyncHarness();
      addTearDown(h.dispose);
      await h.app.start();
      await settle();

      final r = await h.app.start();

      expect(r.getRight().toNullable()?.phase, AppPhase.ready);
      expect(logged(h, 'app.start.boot_begin'), 1);
      expect(logged(h, 'boot.start.enter'), 1);
    });

    test('a shutdown stops the sync before the boot, and a second one does '
        'nothing', () async {
      final h = SyncHarness();
      addTearDown(h.dispose);
      await h.app.start();
      await settle();

      await h.app.shutdown();

      expect(h.app.currentState.phase, AppPhase.terminated);
      expect(h.sync.isRunning, isFalse);
      expect(h.liquid.currentState.lifecycle, ServiceLifecycle.disconnected);
      expect(h.bitcoin.currentState.lifecycle, ServiceLifecycle.disconnected);
      final tags = [for (final r in h.logger.logs) r.tag];
      expect(
        tags.indexOf('sync.stop'),
        lessThan(tags.indexOf('boot.shutdown.begin')),
      );

      await h.app.shutdown();
      expect(logged(h, 'boot.shutdown.begin'), 1);
      expect(h.core.count(#liquidDisconnect), 1);
    });
  });
}
