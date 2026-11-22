/// Where a price came from.
enum PriceOrigin {
  /// Fetched from a price source just now.
  live,

  /// Read back from the local cache; its time is when it was fetched.
  cache,

  /// Derived from a quote in another currency, after a currency switch.
  converted,
}

/// A price with the time it was fetched and where it came from.
class TimedPrice {
  const TimedPrice({
    required this.price,
    required this.fetchedAt,
    required this.origin,
  });

  final double price;
  final DateTime fetchedAt;
  final PriceOrigin origin;
}
