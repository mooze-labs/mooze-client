import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/portfolio_total.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/wallet_total_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../../support/fake_prices.dart';

/// Base units of [coins] whole coins: every asset has 8 decimals.
BigInt units(double coins) => BigInt.from((coins * 100000000).round());

const double btcBrl = 500000;
const double usdtBrl = 5;
const double depixBrl = 1;

/// A wallet that holds [balances] while the price store holds [prices].
Future<ProviderContainer> wallet(
  Map<Asset, BigInt> balances,
  Map<Asset, double> prices,
) async {
  final container = ProviderContainer(
    overrides: [
      allBalancesProvider.overrideWith((ref) async => balances),
      seededPrices(prices),
    ],
  );
  addTearDown(container.dispose);
  await container.read(allBalancesProvider.future);
  return container;
}

PortfolioTotal<T> totalOf<T extends Object>(
  ProviderContainer container,
  ProviderListenable<AsyncValue<Either<String, PortfolioTotal<T>>>> provider,
) => container.read(provider).requireValue.getOrElse((error) => fail(error));

void main() {
  group('Fiat total', () {
    PortfolioTotal<double> fiat(ProviderContainer c) =>
        totalOf(c, totalWalletValueProvider);

    test('with every held asset priced, it is the full sum', () async {
      final c = await wallet(
        {Asset.btc: units(1), Asset.usdt: units(1000), Asset.lbtc: units(0.5)},
        {Asset.btc: btcBrl, Asset.usdt: usdtBrl, Asset.lbtc: btcBrl},
      );

      final total = fiat(c);
      expect(total.value, closeTo(500000 + 5000 + 250000, 1e-6));
      expect(total.isPartial, isFalse);
      expect(total.missingAssets, isEmpty);
    });

    test('a held asset without a price is left out and named', () async {
      final c = await wallet(
        {Asset.btc: units(1), Asset.usdt: units(1000)},
        {Asset.btc: btcBrl},
      );

      final total = fiat(c);
      expect(total.value, closeTo(500000, 1e-6));
      expect(total.isPartial, isTrue);
      expect(total.missingAssets, [Asset.usdt]);
    });

    test('without the BTC price, the total names BTC instead of counting it '
        'as zero', () async {
      final c = await wallet(
        {Asset.btc: units(1), Asset.usdt: units(1000)},
        {Asset.usdt: usdtBrl},
      );

      final total = fiat(c);
      expect(total.value, closeTo(5000, 1e-6));
      expect(total.missingAssets, [Asset.btc]);
    });

    test(
      'names every unpriced asset, in the order of the asset list',
      () async {
        final c = await wallet(
          {
            Asset.btc: units(1),
            Asset.usdt: units(1000),
            Asset.depix: units(200),
            Asset.lbtc: units(0.5),
          },
          {Asset.lbtc: btcBrl},
        );

        final total = fiat(c);
        expect(total.value, closeTo(250000, 1e-6));
        expect(total.missingAssets, [Asset.btc, Asset.usdt, Asset.depix]);
      },
    );

    test('with no held asset priced, there is no figure at all', () async {
      final c = await wallet({Asset.btc: units(1)}, {});

      final total = fiat(c);
      expect(total.value, isNull);
      expect(total.missingAssets, [Asset.btc]);
    });

    test('an asset the wallet does not hold needs no price', () async {
      final c = await wallet(
        {Asset.btc: units(1), Asset.usdt: BigInt.zero},
        {Asset.btc: btcBrl},
      );

      final total = fiat(c);
      expect(total.value, closeTo(500000, 1e-6));
      expect(total.isPartial, isFalse);
    });

    for (final (name, price) in [
      ('a zero', 0.0),
      ('a negative', -5.0),
      ('a NaN', double.nan),
      ('an infinite', double.infinity),
    ]) {
      test('$name price is no price', () async {
        final c = await wallet(
          {Asset.btc: units(1), Asset.usdt: units(1000)},
          {Asset.btc: btcBrl, Asset.usdt: price},
        );

        final total = fiat(c);
        expect(total.value, closeTo(500000, 1e-6));
        expect(total.missingAssets, [Asset.usdt]);
      });
    }

    test('an empty wallet is a complete zero', () async {
      final c = await wallet({}, {});

      expect(fiat(c), const PortfolioTotal<double>(0.0));
    });

    test('loads while the balances load', () {
      final container = ProviderContainer(
        overrides: [
          allBalancesProvider.overrideWith(
            (ref) => Completer<Map<Asset, BigInt>>().future,
          ),
          seededPrices({Asset.btc: btcBrl}),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(totalWalletValueProvider).isLoading, isTrue);
    });
  });

  group('BTC total', () {
    PortfolioTotal<double> bitcoin(ProviderContainer c) =>
        totalOf(c, totalWalletBitcoinProvider);

    test('BTC and L-BTC count without any price', () async {
      final c = await wallet({Asset.btc: units(1), Asset.lbtc: units(0.5)}, {});

      final total = bitcoin(c);
      expect(total.value, closeTo(1.5, 1e-12));
      expect(total.isPartial, isFalse);
    });

    test('without the BTC price, the BTC still counts and the stablecoins it '
        'cannot convert are named', () async {
      final c = await wallet(
        {Asset.btc: units(1), Asset.usdt: units(1000), Asset.depix: units(50)},
        {Asset.usdt: usdtBrl, Asset.depix: depixBrl},
      );

      final total = bitcoin(c);
      expect(total.value, closeTo(1, 1e-12));
      expect(total.missingAssets, [Asset.usdt, Asset.depix]);
    });

    test('a stablecoin converts through the BTC price', () async {
      final c = await wallet(
        {Asset.btc: units(1), Asset.usdt: units(1000)},
        {Asset.btc: btcBrl, Asset.usdt: usdtBrl},
      );

      final total = bitcoin(c);
      expect(total.value, closeTo(1.01, 1e-12));
      expect(total.isPartial, isFalse);
    });

    test('a stablecoin without its own price is left out and named', () async {
      final c = await wallet(
        {Asset.btc: units(1), Asset.usdt: units(1000)},
        {Asset.btc: btcBrl},
      );

      final total = bitcoin(c);
      expect(total.value, closeTo(1, 1e-12));
      expect(total.missingAssets, [Asset.usdt]);
    });

    test('with only stablecoins and no BTC price, there is no figure, not '
        '0 BTC', () async {
      final c = await wallet({Asset.usdt: units(1000)}, {Asset.usdt: usdtBrl});

      final total = bitcoin(c);
      expect(total.value, isNull);
      expect(total.missingAssets, [Asset.usdt]);
    });
  });

  group('Sats total', () {
    PortfolioTotal<BigInt> sats(ProviderContainer c) =>
        totalOf(c, totalWalletSatoshisProvider);

    test('is the BTC total in whole sats', () async {
      final c = await wallet(
        {Asset.btc: units(1), Asset.usdt: units(1000)},
        {Asset.btc: btcBrl, Asset.usdt: usdtBrl},
      );

      expect(sats(c), PortfolioTotal(BigInt.from(101000000)));
    });

    test('keeps the assets the BTC total leaves out', () async {
      final c = await wallet(
        {Asset.btc: units(1), Asset.usdt: units(1000)},
        {Asset.usdt: usdtBrl},
      );

      expect(
        sats(c),
        PortfolioTotal(BigInt.from(100000000), missingAssets: [Asset.usdt]),
      );
    });

    test('has no figure when the BTC total has none', () async {
      final c = await wallet({Asset.usdt: units(1000)}, {});

      expect(
        sats(c),
        const PortfolioTotal<BigInt>(null, missingAssets: [Asset.usdt]),
      );
    });
  });
}
