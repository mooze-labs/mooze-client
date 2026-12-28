import 'package:intl/intl.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

import 'swap_rate_format.dart';

/// How the swap screen and its confirm sheet write the amounts of a swap
/// through SideShift. [locale] is the app locale (`pt_BR`).
abstract final class SideshiftSwapFormat {
  /// [units] of [asset] with their unit: whole sats for BTC, two decimals
  /// for a stablecoin, cut the way [rounding] says. A minimum is rounded up
  /// and a maximum down, so the amount shown is always accepted.
  static String units(
    int units,
    Asset asset,
    String locale, {
    RoundingMode rounding = RoundingMode.down,
  }) {
    if (asset == Asset.btc || asset == Asset.lbtc) return _sats(units, locale);
    final text = MoneyParser.formatUnits(
      BigInt.from(units),
      decimals: MoneyParser.decimalsOf(asset),
      locale: MoneyLocale.of(locale),
      minFractionDigits: 2,
      maxFractionDigits: 2,
      rounding: rounding,
    );
    return '$text ${asset.displayUnit}';
  }

  /// The network fee of the quote's deposit: sats of BTC or L-BTC, or, for
  /// a PayJoin, the fee in the asset given, to the last base unit.
  static String fee(SideshiftSwapQuote quote, String locale) {
    final assetFee = quote.assetFeeUnits;
    if (assetFee == null) return _sats(quote.networkFeeSat, locale);
    final asset = quote.pair.from;
    final text = MoneyParser.formatUnits(
      BigInt.from(assetFee),
      decimals: MoneyParser.decimalsOf(asset),
      locale: MoneyLocale.of(locale),
      minFractionDigits: 2,
    );
    return '$text ${asset.displayUnit}';
  }

  /// What one unit given buys, every SideShift fee taken: the rate the
  /// amounts of the quote make.
  static String rate(SideshiftSwapQuote quote, String locale) {
    final rate = quote.settleUnits / quote.depositUnits;
    return formatSwapRate(rate, receive: quote.pair.to, locale: locale);
  }

  /// [left] as minutes and seconds, `14:05`.
  static String timeLeft(Duration left) {
    final seconds = left.isNegative ? 0 : left.inSeconds;
    final minutes = seconds ~/ 60;
    return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  static String _sats(int sats, String locale) =>
      '${NumberFormat('#,##0', locale).format(sats)} sats';
}
