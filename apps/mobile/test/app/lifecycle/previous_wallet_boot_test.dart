import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/di/wallet_cleanup_hooks.dart';
import 'package:mooze_mobile/app/lifecycle/app_lifecycle_controller.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/repositories/notified_tx_registry.dart';
import 'package:mooze_mobile/domain/repositories/wallet_directory_guard.dart';
import 'package:mooze_mobile/domain/services/platform_initializer.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/setup/di/providers/pin_setup_repository_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/verify_pin_screen.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/previous_wallet/previous_wallet_screen.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/wallet_import_loading/wallet_import_loading_screen.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/features/swap/data/repositories/core_peg_orchestrator.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/di/providers/swap_repository_provider.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/peg_follow_up_provider.dart';
import 'package:mooze_mobile/features/sync/presentation/providers/sync_supervisor_provider.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/delete_wallet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';

import '../../features/sync/sync_harness.dart'
    show MemoryTransactionStore, testCredentials;
import '../../infra/core/core_test_fixtures.dart' show MemoryLogger;
import '../../shared/authentication/fake_biometrics.dart';
import '../../support/fake_mooze_core.dart';
import '../../support/fake_pin_kdf.dart';
import '../../support/fake_wallet.dart' show FakeWallet, MemoryCredentialStore;
import '../../support/memory_key_store.dart';
import '../../support/pump_app.dart';

const _pin = '111111';
const _wrong = '222222';

/// The core calls that open a wallet: its connect with the recovery
/// phrase, its sync, its API session and its pegs.
const _opening = [
  #liquidConnect,
  #bitcoinConnect,
  #liquidSync,
  #bitcoinSync,
  #authEnsureSession,
  #sideswapConnect,
  #pegRestore,
];

/// A core whose wallet connects, syncs, signs in and has no peg.
FakeMoozeCore _core() {
  final core = FakeMoozeCore()..scriptEmptyWallet();
  core.returns<AuthEnsureDto>(
    #authEnsureSession,
    const AuthEnsureDto(kind: AuthEnsureKind.ready),
  );
  core.answer<void>(#authInvalidate, (_) {});
  core.answer<void>(#authReset, (_) {});
  core.answer<void>(#sideswapConnect, (_) {});
  core.returns<List<TrackedPegDto>>(#pegRestore, const []);
  core.returns<PegRefreshDto>(
    #pegRefreshDue,
    PegRefreshDto(pegs: const [], changed: const [], finished: const []),
  );
  core.returns<List<PegRecordDto>>(#pegList, const []);
  return core;
}

class _ReadyPlatform implements PlatformInitializer {
  @override
  Future<Either<PlatformFailure, Unit>> run() async => const Right(unit);
}

class _NoNotifications implements NotifiedTxRegistry {
  @override
  Future<Either<StorageFailure, bool>> markIfNew({
    required ChainId chain,
    required String txId,
  }) async => const Right(true);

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
      const Right(null);

  @override
  Future<Either<StorageFailure, Unit>> setImportedAtMs(
    int millisSinceEpoch,
  ) async => const Right(unit);

  @override
  Future<Either<StorageFailure, Unit>> clear() async => const Right(unit);
}

class _NoDirectories implements WalletDirectoryGuard {
  @override
  Future<Either<StorageFailure, String>> acquire(String relativePath) async =>
      Right(relativePath);

  @override
  Future<void> release(String relativePath) async {}

  @override
  Future<Either<StorageFailure, Unit>> wipe(String relativePath) async =>
      const Right(unit);
}

/// The removal route of the app: the wallet deletion.
GoRoute get _removingRoute => setupRoutes.whereType<GoRoute>().singleWhere(
  (route) => route.path == '/setup/previous-wallet/removing',
);

final _verifyRoute = GoRoute(
  path: '/setup/pin/verify',
  builder: (_, state) {
    final args = state.extra! as VerifyPinArgs;
    return VerifyPinScreen(
      onPinConfirmed: args.onPinConfirmed!,
      forceAuth: args.forceAuth ?? false,
    );
  },
);

/// The question about a wallet left by an earlier installation, over the
/// boot of the app as the app wires it: the lifecycle controller, boot,
/// sync, chain services, API session, sync supervisor and peg follow-up
/// are real, over a [FakeMoozeCore]. Only the native library, the stores
/// and the platform are fake.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late FakeMoozeCore core;
  late MemoryLogger logger;
  late MemoryCredentialStore credentials;
  late MemoryKeyStore storage;
  late FakePinKdf kdf;
  late AppAuthState auth;

  setUp(() {
    core = _core();
    logger = MemoryLogger();
    credentials = MemoryCredentialStore(testCredentials);
    storage = MemoryKeyStore();
    kdf = FakePinKdf();
    // The splash found the wallet: it is locked.
    auth = AppAuthState()..lock();
  });

  /// The PIN of the earlier installation, as its onboarding created it.
  Future<void> givenPin() async {
    final setup = ProviderContainer(
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
      ],
    );
    addTearDown(setup.dispose);
    final r = await setup
        .read(pinSetupRepositoryProvider)
        .createPin(_pin, authorization: const InitialPinSetup())
        .run();
    expect(r.isRight(), isTrue);
  }

  Future<TestApp> open(
    WidgetTester tester, {
    Widget home = const PreviousWalletScreen(),
  }) async {
    final store = MemoryTransactionStore();
    final registry = _NoNotifications();
    final directories = _NoDirectories();
    final app = await pumpApp(
      tester,
      home: home,
      routes: [
        _verifyRoute,
        _removingRoute,
        GoRoute(
          path: '/setup/wallet-import-loading',
          builder: (_, _) => const WalletImportLoadingScreen(),
        ),
      ],
      stubs: const [
        '/home',
        '/setup/pin/new',
        '/setup/onboarding',
        '/setup/first-access',
      ],
      preferences: {
        PreviousInstall.installIdKey: 'install-1',
        PreviousInstall.walletPendingKey: true,
      },
      overrides: [
        moozeCoreProvider.overrideWith((ref) async => core),
        loggerProvider.overrideWithValue(logger),
        platformInitializerProvider.overrideWithValue(_ReadyPlatform()),
        transactionStoreProvider.overrideWith((ref) async => store),
        notifiedTxRegistryProvider.overrideWith((ref) async => registry),
        secureCredentialStoreProvider.overrideWithValue(credentials),
        walletDirectoryGuardProvider.overrideWithValue(directories),
        // The deletion of the app, without the stores of the device.
        deleteWalletUseCaseProvider.overrideWith(
          (ref) async => DeleteWalletUseCase(
            boot: await ref.watch(bootOrchestratorProvider.future),
            sync: await ref.watch(syncOrchestratorProvider.future),
            credentials: ref.read(secureCredentialStoreProvider),
            transactionStore: store,
            notifiedTxRegistry: registry,
            directoryGuard: directories,
            workingDirs: const ['lwk-db'],
            logger: ref.read(loggerProvider),
            sessionCleanup: buildSessionCleanupHook(ref),
            postDeleteHooks: [
              WalletCleanupStep('previous_install', () async {
                await ref.read(previousInstallProvider).resolve();
              }),
            ],
          ),
        ),
        walletIdProvider.overrideWith((ref) async => 'wallet-1'),
        // The real orchestrator, without the audit database.
        pegOrchestratorProvider.overrideWith(
          (ref) => CorePegOrchestrator(
            session: ref.watch(coreSideswapSessionProvider),
            walletId: ref.watch(walletIdProvider.future),
          ),
        ),
        isOnlineProvider.overrideWith((ref) => true),
        keyStoreProvider.overrideWithValue(storage),
        pinKdfProvider.overrideWithValue(kdf),
        biometricServiceProvider.overrideWithValue(
          FakeBiometrics(passcodeDevice),
        ),
        appAuthStateProvider.overrideWithValue(auth),
      ],
    );
    await app.settle(tester);
    return app;
  }

  /// Starts the app as `MyApp` does on its first build: the lifecycle
  /// controller starts, and the root keeps the peg follow-up and the sync
  /// supervisor alive.
  Future<AppLifecycleController> launch(
    WidgetTester tester,
    TestApp app,
  ) async {
    app.container.listen(pegFollowUpProvider, (_, _) {});
    app.container.listen(syncSupervisorProvider, (_, _) {});
    final controller = await app.read(appLifecycleControllerProvider.future);
    unawaited(controller.start());
    await app.settle(tester);
    return controller;
  }

  int logged(String tag) => logger.logs.where((r) => r.tag == tag).length;

  void expectClosed() {
    for (final member in _opening) {
      expect(core.count(member), 0, reason: '${symbolName(member)} ran');
    }
  }

  Future<void> enterPin(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.text(digit).last);
      await tester.pump();
    }
    await tester.tap(find.text(t.common_continue));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('while the question is pending the wallet opens nothing: no '
      'connect with its phrase, no sync, no API session, no peg restore; '
      'the supervisor does not retry it, and time changes nothing', (
    tester,
  ) async {
    await givenPin();
    final app = await open(tester);
    final controller = await launch(tester, app);

    expect(controller.currentState.phase, AppPhase.awaitingWalletChoice);
    expectClosed();
    expect(logged('boot.start.enter'), 0);

    final supervisor = app.read(syncSupervisorProvider)!;
    expect(supervisor.isScheduled, isFalse);
    // Every trigger of the supervisor: the device back online, a manual
    // retry, and half an hour of periodic checks.
    supervisor.onConnectivityRegained();
    await supervisor.retryNow();
    await tester.pump(const Duration(minutes: 30));

    expectClosed();
    expect(logged('boot.start.enter'), 0);
    // The one start of the launch; the supervisor asked for no other.
    expect(logged('app.start.awaiting_wallet_choice'), 1);
    expect(logged('sync.supervisor.boot_retry'), 0);
    expect(supervisor.failures, 0);
    expect(controller.currentState.phase, AppPhase.awaitingWalletChoice);
    expect(core.unscripted, isEmpty);
    await app.close(tester);
  });

  testWidgets('using it boots the wallet once its PIN is confirmed: a wrong '
      'PIN opens nothing, the right one connects, syncs, signs in and '
      'restores the pegs, once', (tester) async {
    await givenPin();
    final app = await open(tester);
    final controller = await launch(tester, app);

    await tester.tap(find.text(t.previous_wallet_use));
    await app.settle(tester);
    await enterPin(tester, _wrong);
    await app.settle(tester);
    expectClosed();

    await enterPin(tester, _pin);
    await app.settle(tester, frames: 30);
    // The wallet opens as a new one does: the loading of the wallet shows
    // while it connects and syncs, then the home.
    expect(find.byType(WalletImportLoadingScreen), findsOneWidget);
    expect(app.stubs.locations, isNot(contains('/home')));
    for (var i = 0; i < 300 && app.stubs.last != '/home'; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(app.stubs.last, '/home');
    expect(auth.finishingOnboarding, isFalse);
    expect(controller.currentState.phase, AppPhase.ready);
    expect(
      core.callsTo(#liquidConnect).single.arg<String>('mnemonic'),
      FakeWallet.testMnemonic,
    );
    expect(core.count(#bitcoinConnect), 1);
    expect(core.count(#authEnsureSession), 1);
    expect(core.count(#pegRestore), 1);
    expect(core.count(#liquidSync), greaterThan(0));

    // Once: the supervisor finds the wallet up and boots nothing more.
    await tester.pump(const Duration(minutes: 3));
    expect(logged('boot.start.enter'), 1);
    expect(core.count(#liquidConnect), 1);
    expect(core.count(#bitcoinConnect), 1);
    expect(core.count(#authEnsureSession), 1);
    expect(core.count(#pegRestore), 1);
    expect(core.unscripted, isEmpty);
    await app.close(tester);
  });

  testWidgets('using a wallet whose setup never set a PIN starts its boot, '
      'on the way to a new PIN', (tester) async {
    final app = await open(tester);
    final controller = await launch(tester, app);
    expectClosed();

    await tester.tap(find.text(t.previous_wallet_use));
    await app.settle(tester);

    expect(app.stubs.last, '/setup/pin/new');
    expect(controller.currentState.phase, AppPhase.ready);
    expect(core.count(#liquidConnect), 1);
    expect(core.count(#authEnsureSession), 1);
    await app.close(tester);
  });

  testWidgets('removing it never opens it: through its PIN, the deletion and '
      'the onboarding after it, nothing connects, syncs or signs in', (
    tester,
  ) async {
    await givenPin();
    final app = await open(tester);
    final controller = await launch(tester, app);

    await tester.tap(find.text(t.previous_wallet_remove));
    await app.settle(tester);
    await tester.enterText(
      find.byType(TextField),
      t.previous_wallet_remove_word,
    );
    await tester.pump();
    await tester.tap(find.text(t.previous_wallet_remove_confirm));
    await app.settle(tester);
    await enterPin(tester, _pin);
    for (var i = 0; i < 600 && app.stubs.last == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(app.stubs.last, '/setup/onboarding');
    expect(credentials.credentials, isNull);
    expect(app.read(previousInstallProvider).walletPending, isFalse);
    await tester.pump(const Duration(minutes: 30));

    expectClosed();
    expect(logged('boot.start.enter'), 0);
    expect(controller.currentState.phase, AppPhase.uninitialized);
    expect(core.unscripted, isEmpty);
    await app.close(tester);
  });

  testWidgets('the end of the setup settles a question left open, and the '
      'wallet it set up opens', (tester) async {
    // A splash that could not read the Keychain left the question open,
    // and the user set up a wallet.
    final app = await open(tester, home: const Scaffold());
    final controller = await launch(tester, app);
    expect(controller.currentState.phase, AppPhase.awaitingWalletChoice);

    app.router.go('/setup/wallet-import-loading');
    for (var i = 0; i < 300 && app.stubs.last != '/home'; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(app.stubs.last, '/home');
    expect(app.read(previousInstallProvider).walletPending, isFalse);
    expect(controller.currentState.phase, AppPhase.ready);
    expect(core.count(#liquidConnect), 1);
    await app.close(tester);
  });
}
