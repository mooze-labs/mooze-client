import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/models/cached_price_data.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/models/timed_price.dart';
import 'package:mooze_mobile/shared/prices/services/hybrid_price_service.dart';
import 'package:mooze_mobile/shared/prices/services/price_cache_service.dart';
import 'package:mooze_mobile/shared/prices/services/price_service.dart';

import '../../support/fake_clock.dart';

/// A live price source that answers what the test sets, and logs calls.
class _Live extends PriceService {
  _Live(this.name, this.log);

  final String name;
  final List<String> log;

  /// `null` answers `none`; a string fails with it.
  Object? answer;

  @override
  String get currency => 'brl';

  @override
  TaskEither<String, Option<double>> getCoinPrice(
    Asset asset, {
    Currency? optionalCurrency,
  }) {
    log.add(name);
    final a = answer;
    if (a is String) return TaskEither.left(a);
    return TaskEither.right(Option.fromNullable(a as double?));
  }
}

/// The price cache, in memory.
class _Cache extends PriceCacheService {
  _Cache(this.log);

  final List<String> log;
  final saved = <double>[];
  CachedPriceData? entry;

  @override
  TaskEither<String, Unit> cachePrice(
    Asset asset,
    double price,
    Currency currency,
  ) {
    saved.add(price);
    return TaskEither.right(unit);
  }

  @override
  TaskEither<String, Option<CachedPriceData>> getCachedPrice(
    Asset asset,
    Currency currency,
  ) {
    log.add('cache');
    return TaskEither.right(Option.fromNullable(entry));
  }
}

void main() {
  late List<String> log;
  late _Live coingecko;
  late _Live binance;
  late _Cache cache;
  late FakeClock clock;
  late HybridPriceService service;

  setUp(() {
    log = [];
    coingecko = _Live('coingecko', log);
    binance = _Live('binance', log);
    cache = _Cache(log);
    clock = FakeClock(DateTime.utc(2026, 11, 22, 12));
    service = HybridPriceService(
      Currency.brl,
      PriceSource.coingecko,
      coingecko: coingecko,
      binance: binance,
      cache: cache,
      clock: clock,
    );
  });

  Future<TimedPrice?> quote() async =>
      (await service.getCoinQuote(Asset.btc).run()).toNullable()?.toNullable();

  test('the primary live price wins, is cached, and is stamped now', () async {
    coingecko.answer = 512300.0;

    final q = await quote();

    expect(q?.price, 512300.0);
    expect(q?.origin, PriceOrigin.live);
    expect(q?.fetchedAt, clock.now());
    expect(cache.saved, [512300.0]);
    expect(log, ['coingecko']);
  });

  test('every live source is tried before the cache', () async {
    coingecko.answer = 'timeout';
    binance.answer = 511000.0;
    cache.entry = CachedPriceData(
      price: 400000,
      timestamp: DateTime.utc(2026, 11, 20),
      currency: 'brl',
      assetId: Asset.btc.id,
    );

    final q = await quote();

    expect(log, ['coingecko', 'binance']);
    expect(q?.price, 511000.0);
    expect(q?.origin, PriceOrigin.live);
  });

  test(
    'with no live source, the cached price keeps the time it was fetched',
    () async {
      coingecko.answer = 'offline';
      binance.answer = null;
      final fetched = DateTime.utc(2026, 11, 22, 11, 54);
      cache.entry = CachedPriceData(
        price: 505000,
        timestamp: fetched,
        currency: 'brl',
        assetId: Asset.btc.id,
      );

      final q = await quote();

      expect(log, ['coingecko', 'binance', 'cache']);
      expect(q?.price, 505000);
      expect(q?.origin, PriceOrigin.cache);
      expect(q?.fetchedAt, fetched);
      expect(cache.saved, isEmpty);
    },
  );

  test('a zero or broken live price counts as none', () async {
    coingecko.answer = 0.0;
    binance.answer = double.nan;

    expect(await quote(), isNull);
    expect(log, ['coingecko', 'binance', 'cache']);
  });

  test('Binance as primary is tried first', () async {
    service = HybridPriceService(
      Currency.brl,
      PriceSource.binance,
      coingecko: coingecko,
      binance: binance,
      cache: cache,
      clock: clock,
    );
    binance.answer = 1.0;
    await quote();
    expect(log, ['binance']);
  });

  test('the plain price follows the same order', () async {
    coingecko.answer = 'down';
    binance.answer = 510000.0;

    final price = await service.getCoinPrice(Asset.btc).run();

    expect(price.toNullable()?.toNullable(), 510000.0);
  });
}
