import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart' show MoozeCore;

import '../../domain/entities/asset.dart';
import '../../domain/entities/asset_catalog.dart';
import '../../domain/entities/balance.dart';
import '../../domain/entities/transaction.dart';
import '../../domain/events/transaction_event.dart';
import '../../domain/repositories/notified_tx_registry.dart';
import '../../domain/repositories/secure_credential_store.dart';
import '../../domain/repositories/transaction_store.dart';
import '../../domain/repositories/wallet_directory_guard.dart';
import '../../domain/repositories/wallet_repository.dart';
import '../../domain/services/bitcoin_wallet_service.dart';
import '../../domain/services/liquid_wallet_service.dart';
import '../../domain/services/platform_initializer.dart';
import '../../domain/services/session_authenticator.dart';
import '../../domain/services/transaction_notifier.dart';
import '../../features/boot/data/boot_orchestrator_impl.dart';
import '../env.dart';
import '../../features/boot/domain/boot_orchestrator.dart';
import '../../features/boot/domain/boot_state.dart';
import '../../features/sync/data/sync_orchestrator_impl.dart';
import '../../features/sync/domain/sync_config.dart';
import '../../features/sync/domain/sync_orchestrator.dart';
import '../../features/sync/domain/sync_state.dart';
import '../../features/wallet/data/v2/wallet_repository_impl.dart';
import '../../features/wallet/domain/usecases/delete_wallet.dart';
import '../../features/wallet/domain/usecases/import_wallet.dart';
import '../../features/wallet/domain/usecases/refresh_wallet.dart';
import '../../infra/auth/core_session_authenticator.dart';
import '../../infra/core/core_bitcoin_wallet_service.dart';
import '../../infra/core/core_bridge.dart';
import '../../infra/core/core_liquid_wallet_service.dart';
import '../../infra/core/core_platform_setup.dart';
import '../../infra/db/transaction_database.dart';
import '../../infra/fs/wallet_directory_guard_impl.dart';
import '../../infra/notification/transaction_notifier_impl.dart';
import '../../infra/platform/platform_initializer_impl.dart';
import '../../infra/storage/asset_catalog_impl.dart';
import '../../infra/storage/notified_tx_registry_impl.dart';
import '../../infra/storage/secure_credential_store_impl.dart';
import '../../infra/storage/transaction_store_impl.dart';
import '../../services/app_logger_service.dart' show AppLoggerService;
import '../../shared/clock/clock.dart';
import '../../shared/infra/db/providers/app_database_provider.dart';
import '../../shared/logging/app_logger_bridge.dart';
import '../../shared/logging/structured_logger.dart';
import '../../shared/storage/mnemonic_prefetch.dart';
import '../lifecycle/app_lifecycle_controller.dart';
import '../lifecycle/app_lifecycle_controller_impl.dart';
import '../lifecycle/app_state.dart';
import '../network/app_network.dart';
import '../session/previous_install.dart';
import 'wallet_cleanup_hooks.dart';

// ─────────────────────────────────────────── primitives

final clockProvider = Provider<Clock>((_) => const SystemClock());

final loggerProvider = Provider<StructuredLogger>((ref) {
  final logger = ConsoleStructuredLogger.forBuild();
  // The records also reach the app logger, which the support export reads.
  final bridge = bridgeToAppLogger(logger, AppLoggerService());
  ref.onDispose(bridge.cancel);
  return logger;
});

final platformInitializerProvider = Provider<PlatformInitializer>(
  (_) => PlatformInitializerImpl(),
);

final walletDirectoryGuardProvider = Provider<WalletDirectoryGuard>(
  (_) => WalletDirectoryGuardImpl(),
);

// ─────────────────────────────────────────── DB / storage

/// Owned by Riverpod. Opens the SQLite file lazily on first read and is
/// disposed when the provider is invalidated.
final transactionDatabaseProvider = FutureProvider<TransactionDatabase>(
  (ref) async {
    final db = await TransactionDatabase.open();
    ref.onDispose(db.close);
    return db;
  },
);

final transactionStoreProvider = FutureProvider<TransactionStore>((ref) async {
  final db = await ref.watch(transactionDatabaseProvider.future);
  final store = SqliteTransactionStore(db);
  ref.onDispose(store.dispose);
  return store;
});

/// Persisted dedup ledger for `V2TransactionNotifier`. Lives in the
/// same `mooze_v2.db` as the transaction store and is wiped by
/// `DeleteWalletUseCase` / `ImportWalletUseCase` alongside the
/// transactions table.
final notifiedTxRegistryProvider =
    FutureProvider<NotifiedTxRegistry>((ref) async {
  final db = await ref.watch(transactionDatabaseProvider.future);
  return SqliteNotifiedTxRegistry(db);
});

final secureCredentialStoreProvider = Provider<SecureCredentialStore>(
  (ref) => FlutterSecureCredentialStore(network: ref.read(appNetworkProvider)),
);

// ─────────────────────────────────────────── mooze-core

/// The opened mooze-core handle, after the one-time Flutter data import.
///
/// Only the Core* services read it. The services take its future, so they stay synchronous providers. The
/// boot orchestrator's `connect` call awaits the core inside the
/// connect timeout. An open failure becomes a connect failure.
final moozeCoreProvider = FutureProvider<MoozeCore>((ref) async {
  final txDb = await ref.watch(transactionDatabaseProvider.future);
  final logger = ref.read(loggerProvider);
  final core = await MoozeCoreBridge(
    logger: logger,
    // Registers secure storage, base URL and device checks before any
    // other core call.
    configure: CorePlatformSetup(logger: logger).apply,
  ).openForApp(
    // The core picks its servers, address formats and SideSwap endpoint
    // from it. A test network runs only in the test app (`TestNetworkGuard`).
    network: ref.read(appNetworkProvider),
    appDatabase: ref.read(appDatabaseProvider),
    transactionDatabase: txDb.db,
  );
  ref.onDispose(core.dispose);
  return core;
});

// ─────────────────────────────────────────── chain services

final liquidWalletServiceProvider = Provider<LiquidWalletService>((ref) {
  final s = CoreLiquidWalletService.deferred(
    core: ref.read(moozeCoreProvider.future),
    logger: ref.read(loggerProvider),
    clock: ref.read(clockProvider),
    sideswapApiKey: Env.current.sideswapApiKey,
  );
  ref.onDispose(s.dispose);
  return s;
});

final bitcoinWalletServiceProvider = Provider<BitcoinWalletService>((ref) {
  final s = CoreBitcoinWalletService.deferred(
    core: ref.read(moozeCoreProvider.future),
    logger: ref.read(loggerProvider),
    clock: ref.read(clockProvider),
  );
  ref.onDispose(s.dispose);
  return s;
});

// ─────────────────────────────────────────── session

final sessionAuthenticatorProvider = Provider<SessionAuthenticator>((ref) {
  return CoreSessionAuthenticator(
    core: () => ref.read(moozeCoreProvider.future),
    logger: ref.read(loggerProvider),
  );
});

/// Boot waits this long for the API session. The session is not needed
/// for the wallet, so an offline start must not wait long. The core call
/// continues after the timeout.
const Duration bootAuthTimeout = Duration(seconds: 3);

// ─────────────────────────────────────────── orchestrators

final syncConfigProvider = Provider<SyncConfig>((_) => const SyncConfig());

final bootOrchestratorProvider =
    FutureProvider<BootOrchestrator>((ref) async {
  final txStore = await ref.watch(transactionStoreProvider.future);
  final o = BootOrchestratorImpl(
    platformInitializer: ref.read(platformInitializerProvider),
    credentialStore: ref.read(secureCredentialStoreProvider),
    transactionStore: txStore,
    liquid: ref.read(liquidWalletServiceProvider),
    bitcoin: ref.read(bitcoinWalletServiceProvider),
    session: ref.read(sessionAuthenticatorProvider),
    logger: ref.read(loggerProvider),
    clock: ref.read(clockProvider),
    authTimeout: bootAuthTimeout,
    // The prefetched phrase lives only until the boot is done with it.
    releaseCredentials: MnemonicPrefetch.release,
  );
  ref.onDispose(o.dispose);
  return o;
});

final syncOrchestratorProvider =
    FutureProvider<SyncOrchestrator>((ref) async {
  final txStore = await ref.watch(transactionStoreProvider.future);
  final o = SyncOrchestratorImpl(
    liquid: ref.read(liquidWalletServiceProvider),
    bitcoin: ref.read(bitcoinWalletServiceProvider),
    transactionStore: txStore,
    config: ref.read(syncConfigProvider),
    logger: ref.read(loggerProvider),
    clock: ref.read(clockProvider),
  );
  ref.onDispose(o.dispose);
  return o;
});

final deleteWalletUseCaseProvider =
    FutureProvider<DeleteWalletUseCase>((ref) async {
  final boot = await ref.watch(bootOrchestratorProvider.future);
  final sync = await ref.watch(syncOrchestratorProvider.future);
  final txStore = await ref.watch(transactionStoreProvider.future);
  final notifiedReg = await ref.watch(notifiedTxRegistryProvider.future);
  return DeleteWalletUseCase(
    boot: boot,
    sync: sync,
    credentials: ref.read(secureCredentialStoreProvider),
    transactionStore: txStore,
    notifiedTxRegistry: notifiedReg,
    directoryGuard: ref.read(walletDirectoryGuardProvider),
    workingDirs: const ['lwk-db', 'breez', 'bdk-db'],
    logger: ref.read(loggerProvider),
    sessionCleanup: buildSessionCleanupHook(ref),
    pixCleanup: buildPixCleanupHook(ref),
    postDeleteHooks: [
      ...buildWalletDataCleanupSteps(ref),
      WalletCleanupStep('auth_reset', buildAuthResetHook(ref)),
      WalletCleanupStep('onboarding', buildOnboardingResetHook(ref)),
      // Last: the logs also take the lines of the steps above.
      ...buildLegacyCleanupHooks(),
    ],
  );
});

final appLifecycleControllerProvider =
    FutureProvider<AppLifecycleController>((ref) async {
  final boot = await ref.watch(bootOrchestratorProvider.future);
  final sync = await ref.watch(syncOrchestratorProvider.future);
  final delete = await ref.watch(deleteWalletUseCaseProvider.future);
  final c = AppLifecycleControllerImpl(
    boot: boot,
    sync: sync,
    deleteWallet: delete,
    logger: ref.read(loggerProvider),
    clock: ref.read(clockProvider),
    // A wallet left by an earlier installation opens only once the user
    // chose to use it.
    awaitingWalletChoice: () =>
        ref.read(previousInstallProvider).walletPending,
  );
  ref.onDispose(c.dispose);
  return c;
});

// ─────────────────────────────────────────── presentation surfaces
//
// These StreamProviders return the orchestrator's stream directly — no
// async* generator wrapping. The ReplayValueStream already replays the
// cached value on subscribe, so the StreamProvider's first emission is
// the current state. No yield/yield* overhead, no microtask churn.

final appStateProvider = StreamProvider<AppState>((ref) {
  final controllerAsync = ref.watch(appLifecycleControllerProvider);
  return controllerAsync.when(
    loading: () => const Stream<AppState>.empty(),
    error: (e, st) => Stream<AppState>.error(e, st),
    data: (c) => c.state,
  );
});

final bootStateProvider = StreamProvider<BootState>((ref) {
  final bootAsync = ref.watch(bootOrchestratorProvider);
  return bootAsync.when(
    loading: () => const Stream<BootState>.empty(),
    error: (e, st) => Stream<BootState>.error(e, st),
    data: (b) => b.state,
  );
});

final syncStateProvider = StreamProvider<SyncState>((ref) {
  final syncAsync = ref.watch(syncOrchestratorProvider);
  return syncAsync.when(
    loading: () => const Stream<SyncState>.empty(),
    error: (e, st) => Stream<SyncState>.error(e, st),
    data: (s) => s.state,
  );
});

// ─────────────────────────────────────────── wallet repository + use cases

final walletRepositoryProvider =
    FutureProvider<WalletRepository>((ref) async {
  final txStore = await ref.watch(transactionStoreProvider.future);
  // Wire the orchestrator's merged tx-event stream into the repo so
  // `watchBalanceFor` debouncedly re-emits whenever a tx changes. The repo
  // does NOT depend on the orchestrator structurally — the stream is
  // optional — so test harnesses can construct the repo without the
  // orchestrator.
  final orchestrator = await ref.watch(syncOrchestratorProvider.future);
  return WalletRepositoryImpl(
    transactionStore: txStore,
    liquid: ref.read(liquidWalletServiceProvider),
    bitcoin: ref.read(bitcoinWalletServiceProvider),
    clock: ref.read(clockProvider),
    balanceTriggerStream: orchestrator.transactions,
  );
});

final transactionsStreamProvider = StreamProvider<List<Transaction>>(
  (ref) async* {
    final repo = await ref.watch(walletRepositoryProvider.future);
    yield* repo.watchTransactions();
  },
);

final balanceProvider = FutureProvider<Balance>((ref) async {
  final repo = await ref.watch(walletRepositoryProvider.future);
  final r = await repo.aggregateBalance();
  return r.getOrElse((_) => Balance.empty());
});

final refreshWalletProvider = FutureProvider<RefreshWalletUseCase>((ref) async {
  final sync = await ref.watch(syncOrchestratorProvider.future);
  return RefreshWalletUseCase(sync);
});

final importWalletUseCaseProvider =
    FutureProvider<ImportWalletUseCase>((ref) async {
  final txStore = await ref.watch(transactionStoreProvider.future);
  final notifiedReg = await ref.watch(notifiedTxRegistryProvider.future);
  return ImportWalletUseCase(
    ref.read(secureCredentialStoreProvider),
    transactionStore: txStore,
    notifiedTxRegistry: notifiedReg,
    directoryGuard: ref.read(walletDirectoryGuardProvider),
    workingDirs: const ['lwk-db', 'breez', 'bdk-db'],
    preImportHooks: [
      for (final step in buildWalletCleanupHooks(ref)) step.call,
    ],
    logger: ref.read(loggerProvider),
  );
});

// ─────────────────────────────────────────── transaction notifier (G6)

/// V2 transaction notifier. Subscribes to the orchestrator's merged
/// transaction-event stream and emits a `TransactionStatusEvent` when a
/// previously-unseen incoming receive reaches `confirmed`. Replaces the
/// legacy `TransactionMonitorService` (which listened to legacy
/// `syncStreamProvider` + `transactionHistoryProvider`).
///
/// Dedup, baseline absorption, and home/foreground gating are all
/// implemented inside the notifier — see the abstract interface for
/// the state-machine contract.
final transactionNotifierProvider =
    FutureProvider<TransactionNotifier>((ref) async {
  final orchestrator = await ref.watch(syncOrchestratorProvider.future);
  final registry = await ref.watch(notifiedTxRegistryProvider.future);
  final txStore = await ref.watch(transactionStoreProvider.future);
  final notifier = V2TransactionNotifier(
    orchestrator: orchestrator,
    registry: registry,
    transactionStore: txStore,
    logger: ref.read(loggerProvider),
  );
  ref.onDispose(notifier.dispose);
  return notifier;
});

/// Stream of confirmation events for in-app notifications. Listened to
/// by `TransactionStatusListener`.
final transactionNotificationsStreamProvider =
    StreamProvider.autoDispose((ref) async* {
  final notifier = await ref.watch(transactionNotifierProvider.future);
  yield* notifier.notifications;
});

// ─────────────────────────────────────────── asset catalog + favourites

/// Static catalog of supported assets. Stable across boots.
final assetCatalogProvider = Provider<AssetCatalog>(
  (_) => const StaticAssetCatalog(),
);

/// `[Asset.btc, Asset.usdt, Asset.depix, Asset.lbtc]` — read by widgets that
/// render every asset row.
final allAssetsProviderV2 = Provider<List<Asset>>(
  (ref) => ref.watch(assetCatalogProvider).allAssets,
);

/// `[Asset.btc, Asset.usdt, Asset.depix]` — assets that need fast quote
/// preloads. Mirrors legacy `assetsForQuotesProvider`.
final assetsForQuotesProviderV2 = Provider<List<Asset>>(
  (ref) => ref.watch(assetCatalogProvider).assetsForQuotes,
);

/// SharedPreferences-backed favourites store.
final favouriteAssetsStoreProvider = Provider<FavouriteAssetsStore>(
  (_) => SharedPreferencesFavouriteAssetsStore(),
);

/// User-pinned favourites (max 2). Loads from disk on first read; persists
/// on every `setFavourites`. Mirrors legacy `favoriteAssetsProvider`'s
/// behaviour bit-for-bit so existing users keep their pins after migration.
final favouriteAssetsProviderV2 =
    StateNotifierProvider<FavouriteAssetsNotifier, List<Asset>>((ref) {
  return FavouriteAssetsNotifier(ref.read(favouriteAssetsStoreProvider));
});

class FavouriteAssetsNotifier extends StateNotifier<List<Asset>> {
  FavouriteAssetsNotifier(this._store) : super(const []) {
    _hydrate();
  }

  final FavouriteAssetsStore _store;

  Future<void> _hydrate() async {
    final loaded = await _store.load();
    if (mounted) state = loaded;
  }

  /// Toggle a single asset; clamps to `maxFavourites` (2 by default) using
  /// "replace-second" semantics: the first pin stays first — same as legacy.
  Future<void> toggleFavourite(Asset asset) async {
    final current = state;
    // The last pinned asset stays: the home screen shows at least one.
    if (current.contains(asset) && current.length <= 1) return;
    final next = current.contains(asset)
        ? current.where((a) => a != asset).toList()
        : (current.length < 2 ? [...current, asset] : [current[0], asset]);
    state = next;
    await _store.save(next);
  }

  Future<void> setFavourites(List<Asset> next) async {
    if (next.isEmpty) return;
    final clipped = next.take(2).toList();
    state = clipped;
    await _store.save(clipped);
  }
}

final isFavouriteAssetProviderV2 = Provider.family<bool, Asset>(
  (ref, asset) => ref.watch(favouriteAssetsProviderV2).contains(asset),
);

// ─────────────────────────────────────────── per-asset balance providers

/// Bulk per-asset balance map for ALL catalog assets. Replaces legacy
/// `allBalancesProvider`. Single fan-out per emission — services are hit at
/// most once per refresh, never N-times-per-asset.
///
/// `StreamProvider` so widgets receive updates on every orchestrator tx
/// event without manually calling refresh; debounced inside
/// `WalletRepositoryImpl.watchBalanceFor`'s machinery via the orchestrator
/// stream's natural cadence (the repo does its own debounce per asset, but
/// the bulk view here re-fans-out on every event — acceptable because each
/// fan-out is bounded and the orchestrator's tx stream is itself produced
/// only after `transactionStore.upsert` completes).
final allAssetBalancesProviderV2 =
    StreamProvider<Map<Asset, BigInt>>((ref) async* {
  final repo = await ref.watch(walletRepositoryProvider.future);
  final assets = ref.watch(allAssetsProviderV2);
  final orchestrator = await ref.watch(syncOrchestratorProvider.future);

  Future<Map<Asset, BigInt>> snapshot() async {
    final r = await repo.balanceMap(assets);
    return r.getOrElse((_) => {for (final a in assets) a: BigInt.zero});
  }

  yield await snapshot();
  // Re-emit on every orchestrator tx event. Coalesce 200ms bursts.
  final debounced = orchestrator.transactions.transform(
    _DebounceTransformer<TransactionEvent>(const Duration(milliseconds: 200)),
  );
  await for (final _ in debounced) {
    yield await snapshot();
  }
});

/// Per-asset balance stream. Backed by [WalletRepository.watchBalanceFor],
/// which debounces internally and shares the orchestrator's tx event stream.
/// Replaces legacy `balanceProvider(Asset)`.
final balanceForAssetProviderV2 =
    StreamProvider.family<BigInt, Asset>((ref, asset) async* {
  final repo = await ref.watch(walletRepositoryProvider.future);
  yield* repo.watchBalanceFor(asset);
});

// ─────────────────────────────────────────── helpers

/// Coalesces a burst of upstream events into one downstream event after the
/// burst settles. Used to throttle orchestrator tx events when fanning out
/// to all-asset balance fetches.
class _DebounceTransformer<T> extends StreamTransformerBase<T, T> {
  _DebounceTransformer(this.duration);
  final Duration duration;

  @override
  Stream<T> bind(Stream<T> source) {
    final controller = StreamController<T>();
    Timer? timer;
    T? pending;
    var hasPending = false;
    StreamSubscription<T>? sub;

    void flush() {
      if (hasPending && !controller.isClosed) {
        controller.add(pending as T);
        hasPending = false;
        pending = null;
      }
    }

    controller.onListen = () {
      sub = source.listen(
        (event) {
          pending = event;
          hasPending = true;
          timer?.cancel();
          timer = Timer(duration, flush);
        },
        onError: controller.addError,
        onDone: () {
          timer?.cancel();
          flush();
          controller.close();
        },
      );
    };
    controller.onCancel = () async {
      timer?.cancel();
      await sub?.cancel();
    };
    return controller.stream;
  }
}
