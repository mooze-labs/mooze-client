import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/transaction.dart';
import 'package:mooze_mobile/domain/entities/wallet_credentials.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/repositories/transaction_store.dart';
import 'package:mooze_mobile/domain/services/platform_initializer.dart';
import 'package:mooze_mobile/domain/services/service_state.dart';
import 'package:mooze_mobile/features/boot/data/boot_orchestrator_impl.dart';
import 'package:mooze_mobile/features/boot/domain/boot_state.dart';
import 'package:mooze_mobile/infra/auth/core_session_authenticator.dart';

import '../../support/fake_mooze_core.dart';
import '../../support/fake_time.dart';
import '../../support/fake_wallet.dart' show FakeWallet, MemoryCredentialStore;
import '../sync/sync_harness.dart';

/// The wait for the API session, as the app sets it.
const _authTimeout = Duration(seconds: 3);

const _ms = Duration(milliseconds: 1);

/// A platform whose setup answers [result], or throws [error].
class _Platform implements PlatformInitializer {
  _Platform({this.result = const Right(unit), this.error});

  final Either<PlatformFailure, Unit> result;
  final Object? error;
  int runs = 0;

  @override
  Future<Either<PlatformFailure, Unit>> run() async {
    runs++;
    if (error != null) throw error!;
    return result;
  }
}

/// A store whose database does not open: its first read throws.
class _ClosedStore extends MemoryTransactionStore {
  @override
  Future<Either<StorageFailure, List<Transaction>>> list({
    ChainFilter? filter,
    int? limit,
  }) => throw StateError('database is locked');
}

/// The Keychain of the wallet, which counts its reads.
class _Keychain extends MemoryCredentialStore {
  _Keychain([super.credentials]);

  int loads = 0;
  Either<CredentialFailure, WalletCredentials>? answer;

  @override
  Future<Either<CredentialFailure, WalletCredentials>> load() {
    loads++;
    final scripted = answer;
    return scripted != null ? Future.value(scripted) : super.load();
  }
}

/// The boot as the app wires it, over the fake core of a [SyncHarness]:
/// the real chain services and API session. Only the native library, the
/// platform, the database and the Keychain are fake.
class _World {
  _World({
    _Platform? platform,
    TransactionStore? store,
    Duration connectTimeout = const Duration(seconds: 45),
  }) : platform = platform ?? _Platform() {
    h.core.returns<AuthEnsureDto>(
      #authEnsureSession,
      const AuthEnsureDto(kind: AuthEnsureKind.ready),
    );
    boot = BootOrchestratorImpl(
      platformInitializer: this.platform,
      credentialStore: keychain,
      transactionStore: store ?? h.store,
      liquid: h.liquid,
      bitcoin: h.bitcoin,
      session: CoreSessionAuthenticator(
        core: () async => h.core,
        logger: h.logger,
      ),
      logger: h.logger,
      clock: h.clock,
      connectTimeout: connectTimeout,
      authTimeout: _authTimeout,
      releaseCredentials: () => released++,
    );
    boot.state.listen((s) => phases.add(s.phase));
  }

  final h = SyncHarness();
  final _Platform platform;
  final keychain = _Keychain(testCredentials);
  late final BootOrchestratorImpl boot;
  final phases = <BootPhase>[];
  int released = 0;

  FakeMoozeCore get core => h.core;

  /// The log records of [tag].
  List<Map<String, Object?>> logged(String tag) => [
    for (final r in h.logger.logs)
      if (r.tag == tag) r.fields,
  ];

  Future<void> dispose() async {
    await boot.dispose();
    await h.dispose();
  }
}

/// Disposes [w] on the fake time of [tester].
Future<void> _dispose(WidgetTester tester, _World w) async {
  var done = false;
  final disposed = w.dispose().whenComplete(() => done = true);
  await settleFakeTime(tester);
  expect(done, isTrue, reason: 'the disposal waits for nothing');
  await disposed;
}

void main() {
  group('a cold start', () {
    test('goes through every phase in order, connects both chains with the '
        'recovery phrase and opens the API session', () async {
      final w = _World();
      addTearDown(w.dispose);

      final r = await w.boot.start();
      await settle();

      expect(r.getRight().toNullable()?.phase, BootPhase.ready);
      expect(w.boot.currentState.failure, isNull);
      expect(w.boot.currentState.completedAt, isNotNull);
      expect(w.phases.toSet().toList(), [
        BootPhase.idle,
        BootPhase.initializingPlatform,
        BootPhase.initializingDatabase,
        BootPhase.loadingCredentials,
        BootPhase.connectingServices,
        BootPhase.authenticatingSession,
        BootPhase.ready,
      ]);
      expect(
        w.core.callsTo(#liquidConnect).single.arg<String>('mnemonic'),
        FakeWallet.testMnemonic,
      );
      expect(
        w.core.callsTo(#bitcoinConnect).single.arg<String>('mnemonic'),
        FakeWallet.testMnemonic,
      );
      expect(w.core.count(#authEnsureSession), 1);
      expect(w.h.liquid.currentState.isOperational, isTrue);
      expect(w.h.bitcoin.currentState.isOperational, isTrue);
      expect(w.core.unscripted, isEmpty);
    });

    test('offline, with the API out of reach, it still opens the wallet: '
        'the session is not needed for it', () async {
      final w = _World();
      addTearDown(w.dispose);
      w.core.fails(#authEnsureSession, CoreErrorKind.network);

      final r = await w.boot.start();

      expect(r.isRight(), isTrue);
      expect(w.boot.currentState.phase, BootPhase.ready);
      expect(w.boot.currentState.failure, isNull);
      expect(w.logged('boot.auth.degraded'), hasLength(1));
    });

    testWidgets('an API that does not answer holds it for the auth timeout '
        'only', (tester) async {
      final w = _World();
      final held = w.core.hold<AuthEnsureDto>(#authEnsureSession);
      var done = false;
      final start = w.boot.start().whenComplete(() => done = true);
      await settleFakeTime(tester);
      await held.arrived;

      await tester.pump(_authTimeout - _ms);
      expect(done, isFalse);
      expect(w.boot.currentState.phase, BootPhase.authenticatingSession);

      await tester.pump(_ms);
      expect(done, isTrue);
      expect((await start).isRight(), isTrue);
      expect(w.boot.currentState.phase, BootPhase.ready);
      expect(w.logged('boot.auth.degraded'), hasLength(1));

      held.release(const AuthEnsureDto(kind: AuthEnsureKind.ready));
      await _dispose(tester, w);
    });

    test('a second start of an open wallet connects nothing again', () async {
      final w = _World();
      addTearDown(w.dispose);
      await w.boot.start();

      final r = await w.boot.start();

      expect(r.getRight().toNullable()?.phase, BootPhase.ready);
      expect(w.core.count(#liquidConnect), 1);
      expect(w.core.count(#bitcoinConnect), 1);
      expect(w.core.count(#authEnsureSession), 1);
      expect(w.platform.runs, 1);
    });

    test('starts asked at the same time share one boot', () async {
      final w = _World();
      addTearDown(w.dispose);
      final held = w.core.hold<void>(#liquidConnect, once: true);

      final first = w.boot.start();
      await held.arrived;
      final second = w.boot.start();
      held.release(null);
      final results = await Future.wait([first, second]);

      expect(results.every((r) => r.isRight()), isTrue);
      expect(w.platform.runs, 1);
      expect(w.keychain.loads, 1);
      expect(w.core.count(#liquidConnect), 1);
      expect(w.core.count(#authEnsureSession), 1);
    });

    test('without a recovery phrase it waits for the setup: nothing connects, '
        'and it is no failure', () async {
      final w = _World();
      addTearDown(w.dispose);
      w.keychain.credentials = WalletCredentials.absent(AppNetwork.mainnet);

      final r = await w.boot.start();

      expect(r.isRight(), isTrue);
      expect(w.boot.currentState.phase, BootPhase.needsSetup);
      expect(w.boot.currentState.failure, isNull);
      expect(w.boot.currentState.completedAt, isNotNull);
      expect(w.core.count(#liquidConnect), 0);
      expect(w.core.count(#bitcoinConnect), 0);
      expect(w.core.count(#authEnsureSession), 0);
    });

    test('lets the phrase go once it is done with it, after the API session, '
        'whatever the outcome', () async {
      final w = _World();
      addTearDown(w.dispose);
      final held = w.core.hold<AuthEnsureDto>(#authEnsureSession, once: true);

      final start = w.boot.start();
      await held.arrived;
      expect(w.released, 0, reason: 'the session still reads the phrase');
      held.release(const AuthEnsureDto(kind: AuthEnsureKind.ready));
      await start;
      expect(w.released, 1);

      // A failed boot and a boot that waits for the setup let it go too.
      await w.boot.shutdown();
      w.keychain.answer = const Left(CredentialFailure('keychain locked'));
      expect((await w.boot.start()).isLeft(), isTrue);
      expect(w.released, 2);
      w.keychain
        ..answer = null
        ..credentials = WalletCredentials.absent(AppNetwork.mainnet);
      await w.boot.start();
      expect(w.boot.currentState.phase, BootPhase.needsSetup);
      expect(w.released, 3);
    });
  });

  group('a failed boot', () {
    test('a platform that fails stops it at the first phase, before the '
        'database and the phrase', () async {
      final w = _World(
        platform: _Platform(
          result: const Left(PlatformFailure('rust library did not load')),
        ),
      );
      addTearDown(w.dispose);

      final r = await w.boot.start();

      final f = r.getLeft().toNullable()!;
      expect(f.phase, 'platform');
      expect(f.message, contains('rust library did not load'));
      expect(w.boot.currentState.phase, BootPhase.error);
      expect(w.boot.currentState.failure, same(f));
      expect(w.phases, isNot(contains(BootPhase.initializingDatabase)));
      expect(w.keychain.loads, 0);
      expect(w.core.count(#liquidConnect), 0);
    });

    test('a platform that throws fails it with a typed failure: the boot '
        'never throws', () async {
      final w = _World(platform: _Platform(error: StateError('no plugin')));
      addTearDown(w.dispose);

      final r = await w.boot.start();

      final f = r.getLeft().toNullable()!;
      expect(f.phase, 'platform');
      expect(f.message, contains('no plugin'));
      expect(w.boot.currentState.phase, BootPhase.error);
      expect(w.keychain.loads, 0);
    });

    test('a database that does not open stops it before the phrase is '
        'read', () async {
      final w = _World(store: _ClosedStore());
      addTearDown(w.dispose);

      final r = await w.boot.start();

      final f = r.getLeft().toNullable()!;
      expect(f.phase, 'database');
      expect(f.message, contains('database is locked'));
      expect(w.boot.currentState.phase, BootPhase.error);
      expect(w.keychain.loads, 0);
      expect(w.core.count(#liquidConnect), 0);
    });

    test('a Keychain that cannot be read is a failure, never a new '
        'wallet', () async {
      final w = _World();
      addTearDown(w.dispose);
      w.keychain.answer = const Left(CredentialFailure('keychain locked'));

      final r = await w.boot.start();

      final f = r.getLeft().toNullable()!;
      expect(f.phase, 'loadingCredentials');
      expect(w.boot.currentState.phase, BootPhase.error);
      expect(w.phases, isNot(contains(BootPhase.needsSetup)));
      expect(w.core.count(#liquidConnect), 0);
    });

    test('both chains failing to connect fails it, with the reason', () async {
      final w = _World();
      addTearDown(w.dispose);
      w.core.fails(#liquidConnect, CoreErrorKind.storage);
      w.core.fails(#bitcoinConnect, CoreErrorKind.storage);

      final r = await w.boot.start();

      final f = r.getLeft().toNullable()!;
      expect(f.phase, 'connectingServices');
      expect(f.message, contains('all chain services failed'));
      expect(w.boot.currentState.phase, BootPhase.error);
      expect(w.core.count(#authEnsureSession), 0);
    });

    test(
      'one chain down is no failure: the wallet opens on the other',
      () async {
        final w = _World();
        addTearDown(w.dispose);
        w.core.fails(#bitcoinConnect, CoreErrorKind.storage);

        final r = await w.boot.start();

        expect(r.isRight(), isTrue);
        expect(w.boot.currentState.phase, BootPhase.ready);
        expect(w.h.liquid.currentState.isOperational, isTrue);
        expect(w.h.bitcoin.currentState.lifecycle, ServiceLifecycle.errored);
        expect(w.logged('boot.connect.partial').single['chain'], 'bitcoin');
      },
    );

    test('runs again from the first phase, and opens the wallet', () async {
      final w = _World();
      addTearDown(w.dispose);
      w.core.fails(#liquidConnect, CoreErrorKind.storage, once: true);
      w.core.fails(#bitcoinConnect, CoreErrorKind.storage, once: true);
      expect((await w.boot.start()).isLeft(), isTrue);
      expect(w.boot.currentState.phase, BootPhase.error);

      final r = await w.boot.start();

      expect(r.isRight(), isTrue);
      expect(w.boot.currentState.phase, BootPhase.ready);
      expect(w.boot.currentState.failure, isNull);
      expect(w.platform.runs, 2);
      expect(w.keychain.loads, 2);
      expect(w.core.count(#liquidConnect), 2);
      expect(w.core.count(#bitcoinConnect), 2);
    });
  });

  group('the connect timeout', () {
    testWidgets('a chain whose connect does not answer is given up after '
        '45 s; the wallet opens on the other', (tester) async {
      final w = _World();
      final held = w.core.hold<void>(#liquidConnect, once: true);
      var done = false;
      final start = w.boot.start().whenComplete(() => done = true);
      await settleFakeTime(tester);
      await held.arrived;

      await tester.pump(const Duration(seconds: 45) - _ms);
      expect(done, isFalse);
      expect(w.boot.currentState.phase, BootPhase.connectingServices);

      await tester.pump(_ms);
      expect(done, isTrue);
      expect((await start).isRight(), isTrue);
      expect(w.boot.currentState.phase, BootPhase.ready);
      expect(w.h.bitcoin.currentState.isOperational, isTrue);
      expect(
        w.logged('boot.connect.service_timeout').single['chain'],
        'liquid',
      );
      expect(w.logged('boot.connect.partial').single['chain'], 'liquid');
      // The connect itself goes on, and lands on its own.
      expect(w.h.liquid.currentState.lifecycle, ServiceLifecycle.connecting);
      held.release(null);
      await settleFakeTime(tester);
      expect(w.h.liquid.currentState.isOperational, isTrue);

      await _dispose(tester, w);
    });

    testWidgets('a Bitcoin connect that does not answer is logged as '
        'Bitcoin\'s, not Liquid\'s', (tester) async {
      final w = _World();
      final held = w.core.hold<void>(#bitcoinConnect, once: true);
      final start = w.boot.start();
      await settleFakeTime(tester);
      await held.arrived;

      await tester.pump(const Duration(seconds: 45));
      await settleFakeTime(tester);

      expect((await start).isRight(), isTrue);
      expect(
        w.logged('boot.connect.service_timeout').single['chain'],
        'bitcoin',
      );
      expect(w.logged('boot.connect.partial').single['chain'], 'bitcoin');
      held.release(null);
      await _dispose(tester, w);
    });

    testWidgets('both chains silent: it fails at 45 s instead of hanging, and '
        'a later start opens the wallet', (tester) async {
      final w = _World();
      final liquid = w.core.hold<void>(#liquidConnect, once: true);
      final bitcoin = w.core.hold<void>(#bitcoinConnect, once: true);
      final start = w.boot.start();
      await settleFakeTime(tester);
      await liquid.arrived;
      await bitcoin.arrived;

      await tester.pump(const Duration(seconds: 45));

      final f = (await start).getLeft().toNullable()!;
      expect(f.phase, 'connectingServices');
      expect(f.message, contains('connect timeout'));
      expect(w.boot.currentState.phase, BootPhase.error);
      expect(w.core.count(#authEnsureSession), 0);

      // The network answers late; the next start finds both chains up.
      liquid.release(null);
      bitcoin.release(null);
      await settleFakeTime(tester);
      final retry = w.boot.start();
      await settleFakeTime(tester);
      expect((await retry).isRight(), isTrue);
      expect(w.boot.currentState.phase, BootPhase.ready);
      expect(w.core.count(#liquidConnect), 1, reason: 'already connected');

      await _dispose(tester, w);
    });
  });

  group('a shutdown', () {
    test('disconnects both chains, and a later start boots again', () async {
      final w = _World();
      addTearDown(w.dispose);
      await w.boot.start();

      await w.boot.shutdown();

      expect(w.boot.currentState.phase, BootPhase.idle);
      expect(w.h.liquid.currentState.lifecycle, ServiceLifecycle.disconnected);
      expect(w.h.bitcoin.currentState.lifecycle, ServiceLifecycle.disconnected);

      expect((await w.boot.start()).isRight(), isTrue);
      expect(w.core.count(#liquidConnect), 2);
      expect(w.core.count(#bitcoinConnect), 2);
    });

    testWidgets('a disconnect that does not answer is given up after 5 s, and '
        'the shutdown still ends', (tester) async {
      final w = _World();
      final start = w.boot.start();
      await settleFakeTime(tester);
      await start;
      final held = w.core.hold<void>(#liquidDisconnect, once: true);
      var done = false;
      final shutdown = w.boot.shutdown().whenComplete(() => done = true);
      await settleFakeTime(tester);
      await held.arrived;

      await tester.pump(const Duration(seconds: 5) - _ms);
      expect(done, isFalse);

      await tester.pump(_ms);
      expect(done, isTrue);
      await shutdown;
      expect(w.boot.currentState.phase, BootPhase.idle);
      expect(w.logged('liquid.disconnect'), hasLength(1));
      expect(w.h.bitcoin.currentState.lifecycle, ServiceLifecycle.disconnected);

      held.release(null);
      await _dispose(tester, w);
    });
  });
}
