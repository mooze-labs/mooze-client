import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/providers/conversion_quote_provider.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_clock.dart';
import '../../support/fake_prices.dart';

void main() {
  late FakeClock clock;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clock = FakeClock();
  });

  ProviderContainer container(List<Override> overrides) {
    final c = ProviderContainer(
      overrides: [clockProvider.overrideWithValue(clock), ...overrides],
    );
    addTearDown(c.dispose);
    return c;
  }

  ConversionQuote quoteOf(ProviderContainer c, Asset asset) {
    c.listen(conversionQuoteProvider(asset), (_, _) {});
    return c.read(conversionQuoteProvider(asset));
  }

  group('freshness', () {
    test('a quote five minutes old converts; six minutes old does not', () {
      var c = container([
        seededPrices({
          Asset.btc: 500000,
        }, fetchedAt: clock.now().subtract(const Duration(minutes: 5))),
      ]);
      expect(quoteOf(c, Asset.btc).price, 500000);

      c = container([
        seededPrices({
          Asset.btc: 500000,
        }, fetchedAt: clock.now().subtract(const Duration(minutes: 6))),
      ]);
      final stale = quoteOf(c, Asset.btc);
      expect(stale.fresh, isFalse);
      expect(stale.price, isNull);
      expect(stale.quote?.price, 500000, reason: 'still shown, with its age');
    });

    test('a cached quote converts only by the time it was fetched', () {
      final c = container([
        seededPrices(
          {Asset.btc: 500000},
          fetchedAt: clock.now().subtract(const Duration(minutes: 2)),
          origin: PriceOrigin.cache,
        ),
      ]);
      expect(quoteOf(c, Asset.btc).fresh, isTrue);
    });

    test('a quote derived from another currency never converts', () {
      final c = container([
        seededPrices({Asset.btc: 100000}, origin: PriceOrigin.converted),
      ]);
      expect(quoteOf(c, Asset.btc).fresh, isFalse);
    });

    test('a quote in another currency than the current one never converts', () {
      final c = container([
        seededPrices({Asset.btc: 100000}, currency: Currency.usd),
      ]);
      expect(quoteOf(c, Asset.btc).fresh, isFalse);
    });

    test('L-BTC converts at the BTC quote', () {
      final c = container([
        seededPrices({Asset.btc: 500000}),
      ]);
      expect(quoteOf(c, Asset.lbtc).price, 500000);
    });

    test('no quote, no conversion', () {
      final c = container([seededPrices({})]);
      expect(quoteOf(c, Asset.usdt).price, isNull);
    });
  });

  testWidgets('a fresh quote turns stale by itself when it passes five '
      'minutes', (tester) async {
    final c = container([
      seededPrices({Asset.btc: 500000}),
    ]);
    final seen = <bool>[];
    c.listen(
      conversionQuoteProvider(Asset.btc),
      (_, next) => seen.add(next.fresh),
      fireImmediately: true,
    );

    clock.advance(const Duration(minutes: 4, seconds: 59));
    await tester.pump(const Duration(minutes: 4, seconds: 59));
    expect(c.read(conversionQuoteProvider(Asset.btc)).fresh, isTrue);

    clock.advance(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(c.read(conversionQuoteProvider(Asset.btc)).fresh, isFalse);
    expect(seen, [true, false]);
  });

  group('the price store', () {
    late FakePriceSource source;

    setUp(() {
      source = FakePriceSource(clock)
        ..live[Currency.brl] = {Asset.btc: 500000, Asset.depix: 1}
        ..live[Currency.usd] = {Asset.btc: 100000, Asset.usdt: 1};
    });

    Future<ProviderContainer> started() async {
      final c = container([
        fakePriceSource(source),
        // A currency switch reloads the price histories, which ask for the
        // network state; the platform plugin is not in tests.
        isOnlineProvider.overrideWithValue(true),
      ]);
      c.read(priceQuotesProvider);
      await c.read(priceQuotesProvider.notifier).waitFirstReady();
      await c.read(priceQuotesProvider.notifier).refresh();
      return c;
    }

    test('a currency switch never converts with the old currency; the next '
        'price in the new one does', () async {
      final c = await started();
      expect(quoteOf(c, Asset.btc).price, 500000);

      await c
          .read(currencyControllerProvider.notifier)
          .setCurrency(Currency.usd);
      final during = c.read(conversionQuoteProvider(Asset.btc));
      expect(during.price, isNot(500000));

      await c.read(priceQuotesProvider.notifier).refresh();
      final after = c.read(conversionQuoteProvider(Asset.btc));
      expect(after.price, 100000);
      expect(after.quote?.currency, Currency.usd);
    });

    test('after a currency switch, the quotes derived through the stablecoin '
        'show but never convert', () async {
      source.live[Currency.brl] = {Asset.btc: 500000, Asset.usdt: 5};
      source.live.remove(Currency.usd);
      final c = await started();

      await c
          .read(currencyControllerProvider.notifier)
          .setCurrency(Currency.usd);
      await c.read(priceQuotesProvider.notifier).refresh();

      final derived = quoteOf(c, Asset.btc);
      expect(derived.quote?.price, 100000, reason: '500 000 BRL / 5');
      expect(derived.quote?.currency, Currency.usd);
      expect(derived.fresh, isFalse);
    });

    test('a price read back from the cache keeps its age and never replaces a '
        'newer one', () async {
      final c = await started();
      final live = c.read(priceQuotesProvider).quoteFor(Asset.btc)!;

      clock.advance(const Duration(minutes: 10));
      source
        ..origin = PriceOrigin.cache
        ..cachedAt = live.fetchedAt.subtract(const Duration(hours: 1))
        ..live[Currency.brl] = {Asset.btc: 300000};
      await c.read(priceQuotesProvider.notifier).refresh();

      final kept = c.read(priceQuotesProvider).quoteFor(Asset.btc)!;
      expect(kept.price, 500000);
      expect(kept.fetchedAt, live.fetchedAt);
      expect(quoteOf(c, Asset.btc).fresh, isFalse, reason: '10 minutes old');
    });
  });

  group('conversion', () {
    const cases = [
      // fiat, price per coin, sats
      (100.0, 500000.0, 20000),
      (0.01, 500000.0, 2),
      (1.0, 3.0, 33333333),
      (0.0, 500000.0, 0),
      (-5.0, 500000.0, 0),
      (100.0, 0.0, 0),
      (100.0, double.nan, 0),
    ];
    for (final (fiat, price, sats) in cases) {
      test('$fiat at $price is $sats sats', () {
        expect(satsFromFiat(fiat, price), sats);
      });
    }

    test('sats back to fiat', () {
      expect(fiatFromSats(20000, 500000), 100);
      expect(fiatFromSats(0, 500000), 0);
    });
  });
}
