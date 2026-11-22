import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/models/timed_price.dart';
import 'package:mooze_mobile/shared/prices/services/hybrid_price_service.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';

import 'fake_clock.dart';

/// The time of a [FakeClock] that starts at its default instant.
final DateTime pricesNow = FakeClock().now();

/// A price store that holds [prices] in [currency] and fetches nothing.
///
/// The quotes were fetched at [fetchedAt] (by default the start of a
/// [FakeClock]) from [origin].
Override seededPrices(
  Map<Asset, double> prices, {
  Currency currency = Currency.brl,
  DateTime? fetchedAt,
  PriceOrigin origin = PriceOrigin.live,
  bool warming = false,
}) {
  final at = fetchedAt ?? pricesNow;
  return priceQuotesProvider.overrideWith(
    (ref) => PriceQuotesNotifier.seeded(
      ref,
      PriceQuotes(
        currency: currency,
        quotes: {
          for (final e in prices.entries)
            e.key: PriceQuote(
              asset: e.key,
              currency: currency,
              price: e.value,
              fetchedAt: at,
              origin: origin,
            ),
        },
        lastSuccessAt: at,
        warming: warming,
        refreshing: false,
      ),
    ),
  );
}

/// A [PriceQuoteSource] with the prices the test sets, per asset and
/// currency. It answers live prices at the time of [clock].
class FakePriceSource implements PriceQuoteSource {
  FakePriceSource(this.clock);

  final FakeClock clock;

  /// Live prices by currency, then asset. A missing one answers `none`.
  final Map<Currency, Map<Asset, double>> live = {};

  /// The calls, as `asset/currency`.
  final List<String> calls = [];

  /// Where the answers come from; a [PriceOrigin.cache] answer carries
  /// [cachedAt] as its time.
  PriceOrigin origin = PriceOrigin.live;
  DateTime? cachedAt;

  @override
  TaskEither<String, Option<TimedPrice>> getCoinQuote(
    Asset asset, {
    Currency? optionalCurrency,
  }) {
    final currency = optionalCurrency ?? Currency.brl;
    calls.add('${asset.name}/${currency.name}');
    final price = live[currency]?[asset];
    return TaskEither.right(
      Option.fromNullable(price).map(
        (p) => TimedPrice(
          price: p,
          fetchedAt: origin == PriceOrigin.cache
              ? (cachedAt ?? clock.now())
              : clock.now(),
          origin: origin,
        ),
      ),
    );
  }
}

/// The [priceQuoteSourceProvider] override that answers from [source] in
/// every currency.
Override fakePriceSource(FakePriceSource source) =>
    priceQuoteSourceProvider.overrideWithValue((_, _) => source);
