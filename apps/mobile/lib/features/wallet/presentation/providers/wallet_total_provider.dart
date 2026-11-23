import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/portfolio_total.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/fiat_price_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';

const int _satsPerBtc = 100000000;

// Synchronous providers: when priceQuotesProvider emits new prices, these
// recompute immediately using the last-known balance snapshot (valueOrNull)
// instead of awaiting an async future. This eliminates the AsyncLoading state
// during price updates, preventing the header shimmer and layout shifts.

/// The total in the fiat currency of the price store. A held asset without
/// a price is named in [PortfolioTotal.missingAssets] instead of counting
/// as zero.
final totalWalletValueProvider =
    Provider<AsyncValue<Either<String, PortfolioTotal<double>>>>((ref) {
  final allAssets = ref.watch(allAssetsProvider);
  final allBalancesAsync = ref.watch(allBalancesProvider);
  final quotes = ref.watch(priceQuotesProvider);

  final allBalances = allBalancesAsync.valueOrNull;
  if (allBalances == null) return const AsyncValue.loading();

  final total = _TotalBuilder();
  for (final asset in allAssets) {
    final balance = allBalances[asset] ?? BigInt.zero;
    if (balance <= BigInt.zero) continue;
    final price = _usablePrice(quotes, asset);
    if (price == null) {
      total.leaveOut(asset);
      continue;
    }
    total.add((balance.toDouble() / _satsPerBtc) * price);
  }
  return AsyncValue.data(Right(total.build()));
});

/// The total in BTC. BTC and L-BTC count as they are, with no price, so a
/// missing BTC price only leaves out the assets that need it to convert.
final totalWalletBitcoinProvider =
    Provider<AsyncValue<Either<String, PortfolioTotal<double>>>>((ref) {
  final allAssets = ref.watch(allAssetsProvider);
  final allBalancesAsync = ref.watch(allBalancesProvider);
  final quotes = ref.watch(priceQuotesProvider);

  final allBalances = allBalancesAsync.valueOrNull;
  if (allBalances == null) return const AsyncValue.loading();

  final btcPrice = _usablePrice(quotes, Asset.btc);
  final total = _TotalBuilder();
  for (final asset in allAssets) {
    final balance = allBalances[asset] ?? BigInt.zero;
    if (balance <= BigInt.zero) continue;

    if (asset == Asset.btc || asset == Asset.lbtc) {
      total.add(balance.toDouble() / _satsPerBtc);
      continue;
    }

    final price = _usablePrice(quotes, asset);
    if (price == null || btcPrice == null) {
      total.leaveOut(asset);
      continue;
    }
    final fiatValue = (balance.toDouble() / _satsPerBtc) * price;
    total.add(fiatValue / btcPrice);
  }
  return AsyncValue.data(Right(total.build()));
});

final totalWalletSatoshisProvider =
    Provider<AsyncValue<Either<String, PortfolioTotal<BigInt>>>>((ref) {
  final bitcoinValue = ref.watch(totalWalletBitcoinProvider);

  return bitcoinValue.when(
    data: (either) => AsyncValue.data(
      either.map((total) {
        final btcValue = total.value;
        final satoshis = btcValue == null
            ? null
            : BigInt.from((btcValue * _satsPerBtc).round());
        return PortfolioTotal(satoshis, missingAssets: total.missingAssets);
      }),
    ),
    loading: () => const AsyncValue.loading(),
    error: (error, stack) => AsyncValue.error(error, stack),
  );
});

/// The price of [asset] if it can value a balance: known, finite and
/// positive.
double? _usablePrice(PriceQuotes quotes, Asset asset) {
  final price = quotes.priceFor(asset);
  if (price == null || !price.isFinite || price <= 0) return null;
  return price;
}

/// Sums the valued assets and keeps the held ones left out.
class _TotalBuilder {
  double _sum = 0.0;
  bool _valuedAny = false;
  final List<Asset> _missing = [];

  void add(double value) {
    _sum += value;
    _valuedAny = true;
  }

  void leaveOut(Asset asset) => _missing.add(asset);

  /// With every held asset left out, the sum is not a total: no figure.
  PortfolioTotal<double> build() => PortfolioTotal(
        _valuedAny || _missing.isEmpty ? _sum : null,
        missingAssets: List.unmodifiable(_missing),
      );
}

// Variation is kept as a synchronous Provider that watches the per-asset
// variation providers directly (instead of awaiting their futures), so price
// updates recompute instantly with the last-known variation values.
final totalWalletVariationProvider =
    Provider<AsyncValue<Either<String, double>>>((ref) {
  final allAssets = ref.watch(allAssetsProvider);
  final allBalancesAsync = ref.watch(allBalancesProvider);
  final quotes = ref.watch(priceQuotesProvider);

  final allBalances = allBalancesAsync.valueOrNull;
  if (allBalances == null) return const AsyncValue.loading();

  double totalCurrentValue = 0.0;
  double totalVariation = 0.0;

  for (final asset in allAssets) {
    final balance = allBalances[asset] ?? BigInt.zero;
    if (balance <= BigInt.zero) continue;

    final price = quotes.priceFor(asset);
    if (price == null || price <= 0) continue;
    final assetValue = (balance.toDouble() / _satsPerBtc) * price;
    if (assetValue <= 0) continue;

    final variationAsync = ref.watch(assetPercentageVariationProvider(asset));
    final variationResult = variationAsync.valueOrNull;
    if (variationResult == null) continue;

    variationResult.fold((_) => null, (variation) {
      totalCurrentValue += assetValue;
      totalVariation += variation * assetValue;
    });
  }

  if (totalCurrentValue == 0) return const AsyncValue.data(Right(0.0));
  return AsyncValue.data(Right(totalVariation / totalCurrentValue));
});
