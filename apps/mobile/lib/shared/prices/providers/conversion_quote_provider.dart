import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../store/price_quote.dart';
import '../store/price_quotes_notifier.dart';
import 'currency_controller_provider.dart';

/// The quote a send converts a fiat amount with, and whether it may.
class ConversionQuote {
  const ConversionQuote({required this.quote, required this.fresh});

  /// The latest quote of the asset, of any age. Screens may show it, with
  /// its age.
  final PriceQuote? quote;

  /// [quote] is at most [maxConversionQuoteAge] old, fetched from a
  /// source, and in the current currency.
  final bool fresh;

  /// The price to convert with: only a [fresh] one.
  double? get price => fresh ? quote!.price : null;
}

/// The asset whose quote prices [asset]: L-BTC trades at the BTC price.
Asset pricedAs(Asset asset) => asset == Asset.lbtc ? Asset.btc : asset;

/// The quote of [Asset] for a send, as [ConversionQuote].
///
/// It follows the price store, which refreshes every 30 s, and the current
/// currency. It turns stale on its own when the quote passes
/// [maxConversionQuoteAge], so the amount field stops converting without
/// waiting for the next refresh.
final conversionQuoteProvider = NotifierProvider.autoDispose
    .family<ConversionQuoteNotifier, ConversionQuote, Asset>(
      ConversionQuoteNotifier.new,
    );

class ConversionQuoteNotifier
    extends AutoDisposeFamilyNotifier<ConversionQuote, Asset> {
  Timer? _expiry;

  @override
  ConversionQuote build(Asset arg) {
    final quote = ref.watch(
      priceQuotesProvider.select((q) => q.quoteFor(pricedAs(arg))),
    );
    final currency = ref.watch(currencyControllerProvider);
    final now = ref.read(clockProvider).now();
    final fresh = quote != null && quote.isFreshFor(currency, now);

    _expiry?.cancel();
    ref.onDispose(() => _expiry?.cancel());
    final left = fresh
        ? quote.fetchedAt.add(maxConversionQuoteAge).difference(now)
        : Duration.zero;
    // Armed only with time left: a timer due now would rebuild this at
    // once, again and again.
    if (left > Duration.zero) {
      _expiry = Timer(
        left + const Duration(milliseconds: 1),
        ref.invalidateSelf,
      );
    }
    return ConversionQuote(quote: quote, fresh: fresh);
  }
}

/// Base units (sats) of [fiat] at [price] per whole coin, truncated.
int satsFromFiat(double fiat, double price) {
  if (!fiat.isFinite || fiat <= 0 || !price.isFinite || price <= 0) return 0;
  return ((fiat / price) * 100000000).toInt();
}

/// The fiat value of [sats] base units at [price] per whole coin.
double fiatFromSats(int sats, double price) => (sats / 100000000) * price;

/// The latest price of [Asset], of any age, for showing the fiat value of
/// an amount already built. A send shows it with its time
/// (see the review's quote line); it never converts with it.
final displayPriceProvider = Provider.autoDispose
    .family<AsyncValue<double>, Asset>((ref, asset) {
      final quote = ref.watch(conversionQuoteProvider(asset)).quote;
      if (quote != null) return AsyncValue.data(quote.price);
      final warming = ref.watch(priceQuotesProvider.select((q) => q.warming));
      return warming
          ? const AsyncValue.loading()
          : AsyncValue.error('price unavailable', StackTrace.empty);
    });
