import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/clock/clock.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../connectivity/providers/connectivity_provider.dart';
import '../models/price_service_config.dart';
import '../models/timed_price.dart';
import 'binance_price_service.dart';
import 'coingecko_price_service_impl.dart';
import 'price_cache_service.dart';
import 'price_service.dart';

/// A source of prices with the time they were fetched.
abstract interface class PriceQuoteSource {
  /// The price of [asset] in [optionalCurrency] (or the source's own),
  /// with when it was fetched and where it came from. `none` when no
  /// source and no cache has one.
  TaskEither<String, Option<TimedPrice>> getCoinQuote(
    Asset asset, {
    Currency? optionalCurrency,
  });
}

/// Prices from CoinGecko and Binance, with a local cache as the last
/// resort.
///
/// Every live source is tried, primary first, before the cache. A live
/// price is cached; a cached price keeps the time it was fetched, so a
/// caller can tell how old it is.
class HybridPriceService extends PriceService implements PriceQuoteSource {
  HybridPriceService(
    Currency currency,
    PriceSource primarySource, {
    PriceService? binance,
    PriceService? coingecko,
    PriceCacheService? cache,
    Clock clock = const SystemClock(),
  }) : _defaultCurrency = currency,
       _primarySource = primarySource,
       _binance = binance ?? BinancePriceService(currency),
       _coingecko = coingecko ?? CoingeckoPriceServiceImpl(currency),
       _cache = cache ?? PriceCacheService(),
       _clock = clock;

  final Currency _defaultCurrency;
  final PriceSource _primarySource;
  final PriceService _binance;
  final PriceService _coingecko;
  final PriceCacheService _cache;
  final Clock _clock;

  @override
  String get currency => _defaultCurrency.name;

  /// The live sources, primary first.
  List<PriceService> get _liveSources => switch (_primarySource) {
    PriceSource.binance => [_binance, _coingecko],
    PriceSource.coingecko => [_coingecko, _binance],
  };

  @override
  TaskEither<String, Option<TimedPrice>> getCoinQuote(
    Asset asset, {
    Currency? optionalCurrency,
  }) {
    final target = optionalCurrency ?? _defaultCurrency;
    return TaskEither(() async {
      for (final source in _liveSources) {
        final live = await source
            .getCoinPrice(asset, optionalCurrency: target)
            .run();
        final price = live.toOption().flatMap((p) => p).toNullable();
        if (price == null || !price.isFinite || price <= 0) continue;
        // Best effort: a failed cache write does not lose the live price.
        await _cache.cachePrice(asset, price, target).run();
        return Right(
          Some(
            TimedPrice(
              price: price,
              fetchedAt: _clock.now(),
              origin: PriceOrigin.live,
            ),
          ),
        );
      }
      final cached = await _cache.getCachedPrice(asset, target).run();
      return Right(
        cached
            .toOption()
            .flatMap((c) => c)
            .map(
              (c) => TimedPrice(
                price: c.price,
                fetchedAt: c.timestamp,
                origin: PriceOrigin.cache,
              ),
            ),
      );
    });
  }

  @override
  TaskEither<String, Option<double>> getCoinPrice(
    Asset asset, {
    Currency? optionalCurrency,
  }) => getCoinQuote(
    asset,
    optionalCurrency: optionalCurrency,
  ).map((quote) => quote.map((q) => q.price));

  TaskEither<String, Unit> cleanExpiredCache() => _cache.cleanExpiredCache();

  TaskEither<String, bool> hasCachedPrice(
    Asset asset, {
    Currency? optionalCurrency,
  }) => _cache
      .getCachedPrice(asset, optionalCurrency ?? _defaultCurrency)
      .map((cached) => cached.isSome());

  TaskEither<String, Option<int>> getCacheAgeInMinutes(
    Asset asset, {
    Currency? optionalCurrency,
  }) => _cache
      .getCachedPrice(asset, optionalCurrency ?? _defaultCurrency)
      .map(
        (cached) => cached.map(
          (c) => _clock.now().difference(c.timestamp).inMinutes,
        ),
      );

  TaskEither<String, Option<double>> getCoinPriceWithConnectivityUpdate(
    Asset asset, {
    Currency? optionalCurrency,
    Ref? ref,
  }) {
    return getCoinQuote(asset, optionalCurrency: optionalCurrency).map((
      quote,
    ) {
      if (ref != null) {
        final live = quote.toNullable()?.origin == PriceOrigin.live;
        if (live) {
          ref.read(connectivityProvider.notifier).markOnline();
        } else if (quote.isSome()) {
          ref.read(connectivityProvider.notifier).markOffline();
        }
      }
      return quote.map((q) => q.price);
    });
  }
}
