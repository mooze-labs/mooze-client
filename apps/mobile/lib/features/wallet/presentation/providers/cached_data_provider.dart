import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

import 'fiat_price_provider.dart';
import 'balance_provider.dart';

class AssetPriceHistoryState {
  final Map<Asset, Either<String, List<double>>> priceHistory;
  final bool isLoading;
  final DateTime? lastUpdated;

  const AssetPriceHistoryState({
    this.priceHistory = const {},
    this.isLoading = false,
    this.lastUpdated,
  });

  AssetPriceHistoryState copyWith({
    Map<Asset, Either<String, List<double>>>? priceHistory,
    bool? isLoading,
    DateTime? lastUpdated,
  }) {
    return AssetPriceHistoryState(
      priceHistory: priceHistory ?? this.priceHistory,
      isLoading: isLoading ?? this.isLoading,
      lastUpdated: lastUpdated ?? this.lastUpdated,
    );
  }
}

class BalanceState {
  final Map<Asset, Either<WalletError, BigInt>> balances;
  final bool isLoading;
  final DateTime? lastUpdated;

  const BalanceState({
    this.balances = const {},
    this.isLoading = false,
    this.lastUpdated,
  });

  BalanceState copyWith({
    Map<Asset, Either<WalletError, BigInt>>? balances,
    bool? isLoading,
    DateTime? lastUpdated,
  }) {
    return BalanceState(
      balances: balances ?? this.balances,
      isLoading: isLoading ?? this.isLoading,
      lastUpdated: lastUpdated ?? this.lastUpdated,
    );
  }
}

class AssetPriceHistoryNotifier extends StateNotifier<AssetPriceHistoryState> {
  final Ref ref;

  AssetPriceHistoryNotifier(this.ref) : super(const AssetPriceHistoryState());

  /// Puts [result] in [histories]. A failure never replaces a history that
  /// loaded before, so a refresh while offline keeps the sparkline.
  static void _put(
    Map<Asset, Either<String, List<double>>> histories,
    Asset asset,
    Either<String, List<double>> result,
  ) {
    if (result.isLeft() && (histories[asset]?.isRight() ?? false)) return;
    histories[asset] = result;
  }

  /// Loads again the histories that failed, for example offline. Nothing
  /// else asks for them: a row asks only for a history it has not got.
  Future<void> retryFailed() async {
    final failed = [
      for (final MapEntry(key: asset, value: history)
          in state.priceHistory.entries)
        if (history.isLeft()) asset,
    ];
    if (failed.isEmpty) return;
    await fetchMultipleAssets(failed, forceRefresh: true);
  }

  Future<void> fetchAssetPriceHistory(
    Asset asset, {
    bool forceRefresh = false,
  }) async {
    if (!mounted) return;

    if (!forceRefresh &&
        state.priceHistory.containsKey(asset) &&
        state.lastUpdated != null &&
        DateTime.now().difference(state.lastUpdated!).inMinutes < 5) {
      return;
    }

    if (!mounted) return;

    state = state.copyWith(isLoading: true);

    try {
      // A forced refresh reloads the history once (see fetchMultipleAssets).
      final result = await (forceRefresh
          ? ref.refresh(assetPriceHistoryProvider(asset).future)
          : ref.read(assetPriceHistoryProvider(asset).future));

      if (!mounted) return;

      final updatedPriceHistory = Map<Asset, Either<String, List<double>>>.from(
        state.priceHistory,
      );
      _put(updatedPriceHistory, asset, result);

      state = state.copyWith(
        priceHistory: updatedPriceHistory,
        isLoading: false,
        lastUpdated: DateTime.now(),
      );
    } catch (e) {
      if (!mounted) return;

      final updatedPriceHistory = Map<Asset, Either<String, List<double>>>.from(
        state.priceHistory,
      );
      _put(updatedPriceHistory, asset, Left('Erro ao carregar dados: $e'));

      state = state.copyWith(
        priceHistory: updatedPriceHistory,
        isLoading: false,
      );
    }
  }

  Future<void> fetchAssetPriceHistoryInitial(Asset asset) async {
    if (!mounted) return;
    state = state.copyWith(isLoading: true);

    try {
      final result = await ref.read(assetPriceHistoryProvider(asset).future);

      if (!mounted) return;

      final updatedPriceHistory = Map<Asset, Either<String, List<double>>>.from(
        state.priceHistory,
      );
      _put(updatedPriceHistory, asset, result);

      state = state.copyWith(
        priceHistory: updatedPriceHistory,
        isLoading: false,
        lastUpdated: DateTime.now(),
      );
    } catch (e) {
      if (!mounted) return;

      final updatedPriceHistory = Map<Asset, Either<String, List<double>>>.from(
        state.priceHistory,
      );
      _put(updatedPriceHistory, asset, Left('Erro ao carregar dados: $e'));

      state = state.copyWith(
        priceHistory: updatedPriceHistory,
        isLoading: false,
      );
    }
  }

  Future<void> fetchMultipleAssets(
    List<Asset> assets, {
    bool forceRefresh = false,
  }) async {
    if (!mounted) return;

    // If forceRefresh, fetch all assets. Otherwise filter cached ones.
    final assetsToFetch =
        forceRefresh
            ? assets
            : assets.where((asset) {
              return !state.priceHistory.containsKey(asset) ||
                  state.lastUpdated == null ||
                  DateTime.now().difference(state.lastUpdated!).inMinutes >= 5;
            }).toList();

    if (assetsToFetch.isEmpty) return;

    state = state.copyWith(isLoading: true);

    try {
      // A forced refresh reloads each history once. An invalidate followed
      // by a read would rebuild a live provider twice: two requests.
      final futures = assetsToFetch.map(
        (asset) => forceRefresh
            ? ref.refresh(assetPriceHistoryProvider(asset).future)
            : ref.read(assetPriceHistoryProvider(asset).future),
      );

      final results = await Future.wait(futures);

      if (!mounted) return;

      final updatedPriceHistory = Map<Asset, Either<String, List<double>>>.from(
        state.priceHistory,
      );

      for (int i = 0; i < assetsToFetch.length; i++) {
        _put(updatedPriceHistory, assetsToFetch[i], results[i]);
      }

      state = state.copyWith(
        priceHistory: updatedPriceHistory,
        isLoading: false,
        lastUpdated: DateTime.now(),
      );
    } catch (e, st) {
      // The charts keep the histories they had.
      AppLoggerService().caught(
        'CachedData',
        'price histories not refreshed',
        e,
        stackTrace: st,
      );
      if (!mounted) return;
      state = state.copyWith(isLoading: false);
    }
  }

  Future<void> refresh(List<Asset> assets) async {
    if (!mounted) return;
    await fetchMultipleAssets(assets, forceRefresh: true);
  }

  Either<String, List<double>>? getAssetData(Asset asset) {
    return state.priceHistory[asset];
  }

  void reset() {
    if (!mounted) return;
    state = const AssetPriceHistoryState();
  }
}

class BalanceNotifier extends StateNotifier<BalanceState> {
  final Ref ref;

  BalanceNotifier(this.ref) : super(const BalanceState());

  Future<void> fetchBalance(Asset asset, {bool forceRefresh = false}) async {
    if (!mounted) return;

    if (!forceRefresh &&
        state.balances.containsKey(asset) &&
        state.lastUpdated != null &&
        DateTime.now().difference(state.lastUpdated!).inMinutes < 1) {
      return;
    }

    if (!mounted) return;

    // CRITICAL: Invalidate the FutureProvider to force fresh data fetch
    if (forceRefresh) {
      ref.invalidate(balanceProvider(asset));
    }

    state = state.copyWith(isLoading: true);

    try {
      final result = await ref.read(balanceProvider(asset).future);

      if (!mounted) return;
      final updatedBalances = Map<Asset, Either<WalletError, BigInt>>.from(
        state.balances,
      );
      updatedBalances[asset] = result;

      state = state.copyWith(
        balances: updatedBalances,
        isLoading: false,
        lastUpdated: DateTime.now(),
      );
    } catch (e) {
      if (!mounted) return;
      final updatedBalances = Map<Asset, Either<WalletError, BigInt>>.from(
        state.balances,
      );
      updatedBalances[asset] = Left(
        WalletError(WalletErrorType.networkError, 'Erro ao carregar saldo: $e'),
      );

      state = state.copyWith(balances: updatedBalances, isLoading: false);
    }
  }

  Future<void> fetchBalanceInitial(Asset asset) async {
    if (!mounted) return;
    state = state.copyWith(isLoading: true);

    try {
      final result = await ref.read(balanceProvider(asset).future);

      if (!mounted) return;
      final updatedBalances = Map<Asset, Either<WalletError, BigInt>>.from(
        state.balances,
      );
      updatedBalances[asset] = result;

      state = state.copyWith(
        balances: updatedBalances,
        isLoading: false,
        lastUpdated: DateTime.now(),
      );
    } catch (e) {
      if (!mounted) return;
      final updatedBalances = Map<Asset, Either<WalletError, BigInt>>.from(
        state.balances,
      );
      updatedBalances[asset] = Left(
        WalletError(WalletErrorType.networkError, 'Erro ao carregar saldo: $e'),
      );

      state = state.copyWith(balances: updatedBalances, isLoading: false);
    }
  }

  Future<void> fetchMultipleBalances(
    List<Asset> assets, {
    bool forceRefresh = false,
  }) async {
    if (!mounted) return;

    // If forceRefresh, fetch all assets. Otherwise filter cached ones.
    final assetsToFetch =
        forceRefresh
            ? assets
            : assets.where((asset) {
              return !state.balances.containsKey(asset) ||
                  state.lastUpdated == null ||
                  DateTime.now().difference(state.lastUpdated!).inMinutes >= 1;
            }).toList();

    if (assetsToFetch.isEmpty) return;

    // CRITICAL: Invalidate FutureProviders to force fresh data fetch
    if (forceRefresh) {
      for (final asset in assetsToFetch) {
        ref.invalidate(balanceProvider(asset));
      }
    }

    state = state.copyWith(isLoading: true);

    try {
      final futures = assetsToFetch.map(
        (asset) => ref.read(balanceProvider(asset).future),
      );

      final results = await Future.wait(futures);

      if (!mounted) return;
      final updatedBalances = Map<Asset, Either<WalletError, BigInt>>.from(
        state.balances,
      );

      for (int i = 0; i < assetsToFetch.length; i++) {
        updatedBalances[assetsToFetch[i]] = results[i];
      }

      state = state.copyWith(
        balances: updatedBalances,
        isLoading: false,
        lastUpdated: DateTime.now(),
      );
    } catch (e, st) {
      // The balances shown stay the last ones read, never zero.
      AppLoggerService().caught(
        'CachedData',
        'balances not refreshed',
        e,
        stackTrace: st,
      );
      if (!mounted) return;
      state = state.copyWith(isLoading: false);
    }
  }

  Future<void> refresh(List<Asset> assets) async {
    if (!mounted) return;
    await fetchMultipleBalances(assets, forceRefresh: true);
  }

  Either<WalletError, BigInt>? getAssetBalance(Asset asset) {
    return state.balances[asset];
  }

  void reset() {
    if (!mounted) return;
    state = const BalanceState();
  }
}

final assetPriceHistoryCacheProvider =
    StateNotifierProvider<AssetPriceHistoryNotifier, AssetPriceHistoryState>((
      ref,
    ) {
      final notifier = AssetPriceHistoryNotifier(ref);
      // The histories that failed offline load again when the network
      // returns, without a restart of the app.
      ref.listen<bool>(isOnlineProvider, (wasOnline, online) {
        if (wasOnline == false && online) notifier.retryFailed();
      });
      return notifier;
    });

final balanceCacheProvider =
    StateNotifierProvider<BalanceNotifier, BalanceState>((ref) {
      return BalanceNotifier(ref);
    });

final cachedAssetPriceHistoryProvider =
    Provider.family<Either<String, List<double>>?, Asset>((ref, asset) {
      final state = ref.watch(assetPriceHistoryCacheProvider);
      return state.priceHistory[asset];
    });

final cachedBalanceProvider =
    Provider.family<Either<WalletError, BigInt>?, Asset>((ref, asset) {
      final state = ref.watch(balanceCacheProvider);
      return state.balances[asset];
    });
