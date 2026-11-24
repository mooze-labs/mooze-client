import 'package:intl/intl.dart';
import 'package:mooze_mobile/domain/entities/liquid_asset_ids.dart';

const btcAssetId = 'btc-native-blockchain';
// L-BTC and USDt of the network of the build: mainnet in every release.
const lbtcAssetId = buildLbtcAssetId;
const usdtAssetId = buildUsdtAssetId;
const depixAssetId =
    '02f22f8d9c76ab41661a2729e4752e2c5d1a263012141b86ea98af5472df5189';

// Unified bitcoin values - no distinction between BTC and LBTC
enum Asset {
  btc,
  lbtc,
  depix,
  usdt;

  /// The asset with exactly this id, or `null`.
  ///
  /// The wallet reports transfers of any Liquid asset, including ones Mooze
  /// does not support. An unknown id must never read as BTC or any other
  /// asset: it would show, value and notify money that is not there.
  static Asset? tryFromId(String id) {
    return switch (id) {
      btcAssetId => Asset.btc,
      lbtcAssetId => Asset.lbtc,
      usdtAssetId => Asset.usdt,
      depixAssetId => Asset.depix,
      _ => null,
    };
  }

  static String? toId(Asset asset) {
    return switch (asset) {
      Asset.btc => btcAssetId,
      Asset.lbtc => lbtcAssetId,
      Asset.usdt => usdtAssetId,
      Asset.depix => depixAssetId,
    };
  }

  String get ticker {
    return switch (this) {
      Asset.usdt => "USDT",
      Asset.depix => "Depix",
      Asset.lbtc => "L-BTC",
      Asset.btc => "BTC",
    };
  }

  String get name {
    return switch (this) {
      Asset.usdt => "USDt",
      Asset.depix => "Decentralized Pix",
      Asset.lbtc => "Liquid Bitcoin",
      Asset.btc => "Bitcoin",
    };
  }

  String get id {
    return switch (this) {
      Asset.btc => btcAssetId,
      Asset.lbtc => lbtcAssetId,
      Asset.usdt => usdtAssetId,
      Asset.depix => depixAssetId,
    };
  }

  String get iconPath {
    return switch (this) {
      Asset.usdt => 'assets/icons/asset/usdt.svg',
      Asset.depix => 'assets/icons/asset/depix.svg',
      Asset.btc => 'assets/icons/asset/bitcoin.svg',
      Asset.lbtc => 'assets/icons/asset/lbtc.svg',
    };
  }

  /// Formats asset balance according to its specific rules
  String formatBalance(BigInt balanceInSats) {
    return switch (this) {
      Asset.btc => _formatBitcoinBalance(balanceInSats),
      Asset.lbtc => _formatBitcoinBalance(balanceInSats),
      Asset.usdt => _formatTokenBalance(balanceInSats, "USDT"),
      Asset.depix => _formatTokenBalance(balanceInSats, "DEPIX"),
    };
  }

  /// Converts satoshis to asset's natural unit
  double fromSatoshis(BigInt satoshis) {
    return switch (this) {
      Asset.btc ||
      Asset.lbtc => satoshis.toDouble(), // Bitcoin remains in satoshis
      Asset.usdt ||
      Asset.depix => satoshis.toDouble() / 100000000, // Tokens divide by 100M
    };
  }

  /// Converts asset's natural unit to satoshis
  BigInt toSatoshis(double amount) {
    return switch (this) {
      Asset.btc || Asset.lbtc => BigInt.from(
        (amount * 100000000).round(),
      ), // Bitcoin: BTC -> sats
      Asset.usdt || Asset.depix => BigInt.from(
        (amount * 100000000).round(),
      ), // Tokens multiply by 100M
    };
  }

  /// Converts satoshis from this asset to another asset using USD prices
  BigInt convertToAsset(
    BigInt amountInSats,
    Asset targetAsset,
    double fromPriceUsd,
    double toPriceUsd,
  ) {
    if (this == targetAsset) return amountInSats;

    // Convert to USD value
    final double fromAmount = fromSatoshis(amountInSats);
    final double usdValue = fromAmount * fromPriceUsd;

    // Convert USD to target asset
    final double targetAmount = usdValue / toPriceUsd;

    return targetAsset.toSatoshis(targetAmount);
  }

  /// Converts asset value to USD
  double toUsd(BigInt amountInSats, double priceUsd) {
    if ((this == Asset.btc) || (this == Asset.lbtc)) {
      // For Bitcoin: convert satoshis to BTC then to USD
      final double btcAmount = amountInSats.toDouble() / 100000000;
      return btcAmount * priceUsd;
    } else {
      // For other assets: use fromSatoshis directly
      final double amount = fromSatoshis(amountInSats);
      return amount * priceUsd;
    }
  }

  /// Converts USD value to asset
  BigInt fromUsd(double usdAmount, double priceUsd) {
    final double amount = usdAmount / priceUsd;
    return toSatoshis(amount);
  }

  String formatAsFiat(
    BigInt amountInSats,
    double priceUsd,
    String currencySymbol,
  ) {
    final usdValue = toUsd(amountInSats, priceUsd);
    return "$currencySymbol ${usdValue.toStringAsFixed(2)}";
  }

  String formatAsAsset(BigInt amountInSats) {
    if (this == Asset.btc) {
      final btcAmount = fromSatoshis(amountInSats) / 100000000;
      return "${btcAmount.toStringAsFixed(8)} BTC";
    } else {
      final amount = fromSatoshis(amountInSats);
      return "${amount.toStringAsFixed(8)} $ticker";
    }
  }

  /// Formats value in satoshis (Bitcoin and Liquid Bitcoin)
  String formatAsSatoshis(BigInt amountInSats) {
    if (this == Asset.btc || this == Asset.lbtc) {
      final sats = amountInSats.toInt();
      final satText = sats == 1 ? 'sat' : 'sats';
      return "$sats $satText";
    } else {
      return formatAsAsset(amountInSats);
    }
  }

  /// Numeric-only display amount in the asset's natural display unit, with
  /// locale-aware thousands separators. **Does not include the unit string**
  /// — pair with [displayUnit] when rendering, e.g.:
  ///
  /// ```dart
  /// final locale = Localizations.localeOf(context).toString();
  /// final n = asset.formatAmount(sats, locale: locale);   // "4,080,401"
  /// final u = asset.displayUnit;                           // "SATS"
  /// // → "4,080,401 SATS"
  /// ```
  ///
  /// Display semantics:
  /// - BTC / LBTC → integer sats, no decimal point (e.g. `4,080,401`)
  /// - USDT / DEPIX → 2 decimals of the natural unit (e.g. `3,120.96`)
  ///
  /// Pass [locale] as a BCP-47-ish underscore string (e.g. `pt_BR`,
  /// `en_US`) — typically `Localizations.localeOf(context).toString()`.
  String formatAmount(int sats, {required String locale}) {
    return switch (this) {
      Asset.btc ||
      Asset.lbtc => NumberFormat('#,##0', locale).format(sats),
      Asset.usdt ||
      Asset.depix => NumberFormat(
          '#,##0.00',
          locale,
        ).format(sats / 100000000.0),
    };
  }

  /// The unit suffix to render next to a bare amount from [formatAmount].
  /// - BTC / LBTC → `SATS` (the amount is already in sats)
  /// - USDT / DEPIX → uppercase ticker (`USDT`, `DEPIX`)
  String get displayUnit {
    return switch (this) {
      Asset.btc || Asset.lbtc => 'SATS',
      Asset.usdt || Asset.depix => ticker.toUpperCase(),
    };
  }

  /// Formats a quote-calculated amount (BRL / BRL-per-asset) for display.
  /// BTC/LBTC: converts to satoshis and labels sat/sats.
  /// DEPIX: 2 decimal places. USDT: 8 decimal places.
  ///
  /// [locale] controls thousands-separator grouping for the sats display
  /// (e.g. `pt_BR` → `1.234.567`, `en_US` → `1,234,567`). When null, the
  /// system default locale is used.
  String formatQuoteAmount(double amount, {String? locale}) {
    return switch (this) {
      Asset.btc || Asset.lbtc => () {
        final sats = (amount * 100000000).round();
        final formattedSats = NumberFormat('#,##0', locale).format(sats);
        return "≈ $formattedSats ${sats == 1 ? 'sat' : 'sats'}";
      }(),
      Asset.depix => "${amount.toStringAsFixed(2)} ${ticker.toUpperCase()}",
      Asset.usdt => "${amount.toStringAsFixed(8)} ${ticker.toUpperCase()}",
    };
  }

  /// Formats Bitcoin balance in SATs
  static String _formatBitcoinBalance(BigInt balanceInSats) {
    if (balanceInSats == BigInt.zero) {
      return "0 SATS";
    }

    if (balanceInSats == BigInt.one) {
      return "1 SAT";
    }

    return "${balanceInSats.toString()} SATS";
  }

  /// Formats token balance (USDT/DEPIX) converting from satoshis to whole units
  static String _formatTokenBalance(BigInt balanceInSats, String ticker) {
    if (balanceInSats == BigInt.zero) {
      return "0 $ticker";
    }

    // Convert from satoshis to whole units (divide by 100,000,000)
    final BigInt satoshisPerUnit = BigInt.from(100000000);
    final BigInt wholePart = balanceInSats ~/ satoshisPerUnit;
    final BigInt remainder = balanceInSats % satoshisPerUnit;

    if (remainder == BigInt.zero) {
      // Whole value
      return "${wholePart.toString()} $ticker";
    } else {
      // Decimal value - show up to 8 decimal places and remove trailing zeros
      final double value =
          balanceInSats.toDouble() / satoshisPerUnit.toDouble();
      final String formatted = value
          .toStringAsFixed(8)
          .replaceAll(RegExp(r'0+$'), '')
          .replaceAll(RegExp(r'\.$'), '');
      return "$formatted $ticker";
    }
  }
}

extension AssetDisplayName on Asset {
  String get displayName {
    switch (this) {
      case Asset.btc:
        return 'Bitcoin';
      case Asset.lbtc:
        return 'Liquid Bitcoin';
      case Asset.usdt:
        return 'USDT';
      case Asset.depix:
        return 'DEPIX';
    }
  }
}
