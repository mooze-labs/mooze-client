import 'package:mooze_mobile/shared/entities/asset.dart';

import '../models/price_service_config.dart';
import '../models/timed_price.dart';

export '../models/timed_price.dart' show PriceOrigin;

/// The oldest a quote may be to convert a fiat amount into a send.
const Duration maxConversionQuoteAge = Duration(minutes: 5);

class PriceQuote {
  final Asset asset;
  final Currency currency;
  final double price;
  final DateTime fetchedAt;

  /// A [PriceOrigin.cache] quote carries the time it was fetched, not when
  /// it was read back.
  final PriceOrigin origin;

  const PriceQuote({
    required this.asset,
    required this.currency,
    required this.price,
    required this.fetchedAt,
    this.origin = PriceOrigin.live,
  });

  Duration get age => DateTime.now().difference(fetchedAt);

  /// Whether this quote may convert a fiat amount into a send at [now]:
  /// fetched from a source (not derived from another currency), in
  /// [current], at most [maxConversionQuoteAge] old, and not from the
  /// future beyond a small clock skew.
  bool isFreshFor(Currency current, DateTime now) {
    if (origin == PriceOrigin.converted) return false;
    if (currency != current || !price.isFinite || price <= 0) return false;
    final age = now.difference(fetchedAt);
    return age <= maxConversionQuoteAge && age >= -const Duration(minutes: 1);
  }
}

class PriceQuotes {
  final Currency currency;
  final Map<Asset, PriceQuote> quotes;
  final DateTime? lastSuccessAt;
  final bool warming;
  final bool refreshing;

  const PriceQuotes({
    required this.currency,
    required this.quotes,
    required this.lastSuccessAt,
    required this.warming,
    required this.refreshing,
  });

  factory PriceQuotes.initial(Currency currency) => PriceQuotes(
        currency: currency,
        quotes: const {},
        lastSuccessAt: null,
        warming: true,
        refreshing: false,
      );

  double? priceFor(Asset asset) => quotes[asset]?.price;

  PriceQuote? quoteFor(Asset asset) => quotes[asset];

  PriceQuotes copyWith({
    Currency? currency,
    Map<Asset, PriceQuote>? quotes,
    DateTime? lastSuccessAt,
    bool? warming,
    bool? refreshing,
  }) =>
      PriceQuotes(
        currency: currency ?? this.currency,
        quotes: quotes ?? this.quotes,
        lastSuccessAt: lastSuccessAt ?? this.lastSuccessAt,
        warming: warming ?? this.warming,
        refreshing: refreshing ?? this.refreshing,
      );
}
