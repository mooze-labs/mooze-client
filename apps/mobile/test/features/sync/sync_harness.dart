import 'dart:async';

import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/app/lifecycle/app_lifecycle_controller_impl.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/transaction.dart';
import 'package:mooze_mobile/domain/entities/wallet_credentials.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/repositories/transaction_store.dart';
import 'package:mooze_mobile/domain/services/platform_initializer.dart';
import 'package:mooze_mobile/domain/services/session_authenticator.dart';
import 'package:mooze_mobile/features/boot/data/boot_orchestrator_impl.dart';
import 'package:mooze_mobile/features/sync/data/sync_orchestrator_impl.dart';
import 'package:mooze_mobile/features/sync/data/sync_supervisor.dart';
import 'package:mooze_mobile/features/sync/domain/sync_config.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/delete_wallet.dart';
import 'package:mooze_mobile/infra/core/core_bitcoin_wallet_service.dart';
import 'package:mooze_mobile/infra/core/core_liquid_wallet_service.dart';

import '../../infra/core/core_test_fixtures.dart' show MemoryLogger;
import '../../support/fake_clock.dart';
import '../../support/fake_mooze_core.dart';
import '../../support/fake_wallet.dart' show FakeWallet, MemoryCredentialStore;

/// The credentials of the wallet under test.
const testCredentials = WalletCredentials(
  mnemonic: FakeWallet.testMnemonic,
  network: AppNetwork.mainnet,
);

/// The app from the boot to the sync, as the app wires it, over a
/// [FakeMoozeCore]: the real Core services, boot, sync, lifecycle
/// controller and supervisor. Only the native library, the database and
/// the platform are fake.
///
/// Script [core] before the first call: a member the test scripted keeps
/// its script, the rest answer as an empty wallet.
class SyncHarness {
  SyncHarness({FakeMoozeCore? core, SyncConfig config = const SyncConfig()})
    : core = core ?? FakeMoozeCore(),
      clock = FakeClock(),
      logger = MemoryLogger(),
      credentials = MemoryCredentialStore(testCredentials),
      store = MemoryTransactionStore() {
    this.core.scriptEmptyWallet();
    liquid = CoreLiquidWalletService(
      core: this.core,
      logger: logger,
      clock: clock,
    );
    bitcoin = CoreBitcoinWalletService(
      core: this.core,
      logger: logger,
      clock: clock,
    );
    sync = SyncOrchestratorImpl(
      liquid: liquid,
      bitcoin: bitcoin,
      transactionStore: store,
      config: config,
      logger: logger,
      clock: clock,
    );
    boot = BootOrchestratorImpl(
      platformInitializer: _ReadyPlatform(),
      credentialStore: credentials,
      transactionStore: store,
      liquid: liquid,
      bitcoin: bitcoin,
      session: _OfflineSession(),
      logger: logger,
      clock: clock,
    );
    app = AppLifecycleControllerImpl(
      boot: boot,
      sync: sync,
      deleteWallet: _NoDelete(),
      logger: logger,
      clock: clock,
    );
  }

  final FakeMoozeCore core;
  final FakeClock clock;
  final MemoryLogger logger;
  final MemoryCredentialStore credentials;
  final MemoryTransactionStore store;
  late final CoreLiquidWalletService liquid;
  late final CoreBitcoinWalletService bitcoin;
  late final SyncOrchestratorImpl sync;
  late final BootOrchestratorImpl boot;
  late final AppLifecycleControllerImpl app;

  /// The timers of the supervisor, moved by hand.
  final timers = ManualTimers();

  /// The supervisor of this app, on [timers]. Not started.
  SyncSupervisor supervisor({bool foreground = true}) => SyncSupervisor(
    app: app,
    sync: sync,
    credentials: credentials,
    logger: logger,
    clock: clock,
    foreground: foreground,
    startTimer: timers.start,
  );

  Future<void> dispose() async {
    await app.dispose();
    await sync.dispose();
    await liquid.dispose();
    await bitcoin.dispose();
  }
}

/// A [TransactionStore] in memory.
class MemoryTransactionStore implements TransactionStore {
  final Map<String, Transaction> rows = {};
  final _changes = StreamController<void>.broadcast();

  List<Transaction> _list(ChainFilter? filter) => [
    for (final tx in rows.values)
      if (filter == null || filter.matches(tx.chain)) tx,
  ];

  @override
  Future<Either<StorageFailure, Unit>> upsert(Transaction tx) =>
      upsertAll([tx]);

  @override
  Future<Either<StorageFailure, Unit>> upsertAll(List<Transaction> txs) async {
    for (final tx in txs) {
      rows[tx.id] = tx;
    }
    _changes.add(null);
    return const Right(unit);
  }

  @override
  Future<Either<StorageFailure, Transaction?>> findById(String id) async =>
      Right(rows[id]);

  @override
  Future<Either<StorageFailure, List<Transaction>>> list({
    ChainFilter? filter,
    int? limit,
  }) async {
    final all = _list(filter);
    return Right(limit == null ? all : all.take(limit).toList());
  }

  @override
  Stream<List<Transaction>> watch({ChainFilter? filter}) async* {
    yield _list(filter);
    await for (final _ in _changes.stream) {
      yield _list(filter);
    }
  }

  @override
  Future<Either<StorageFailure, Unit>> deleteAll() async {
    rows.clear();
    _changes.add(null);
    return const Right(unit);
  }
}

class _ReadyPlatform implements PlatformInitializer {
  @override
  Future<Either<PlatformFailure, Unit>> run() async => const Right(unit);
}

/// The API is out of reach: the boot goes on without a session.
class _OfflineSession implements SessionAuthenticator {
  @override
  Future<Either<SessionFailure, Unit>> ensure({
    required WalletCredentials credentials,
    Duration? timeout,
  }) async => const Left(SessionFailure('offline'));

  @override
  Future<void> invalidate() async {}
}

class _NoDelete extends Mock implements DeleteWalletUseCase {}

/// One-shot timers that fire only when the test moves their time on.
class ManualTimers {
  Duration _now = Duration.zero;
  final List<_ManualTimer> _timers = [];

  /// The time the test moved on, from the first timer.
  Duration get now => _now;

  /// Timers still waiting.
  int get pending => _timers.where((t) => t.isActive).length;

  Timer start(Duration delay, void Function() callback) {
    final timer = _ManualTimer(_now + delay, callback);
    _timers.add(timer);
    return timer;
  }

  /// Moves the time on by [step], firing the timers it reaches in order.
  void elapse(Duration step) {
    final target = _now + step;
    while (true) {
      final due = _timers.where((t) => t.isActive && t.at <= target).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      _now = due.first.at;
      due.first._fire();
    }
    _now = target;
  }
}

class _ManualTimer implements Timer {
  _ManualTimer(this.at, this._callback);

  final Duration at;
  final void Function() _callback;
  bool _active = true;

  void _fire() {
    _active = false;
    _callback();
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => _active ? 0 : 1;
}

/// Lets the work a test started run to its end: microtasks and the
/// zero-delay timers of a refresh.
Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
