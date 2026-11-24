import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';

/// Which way the headline amount of a transaction moved money.
enum AmountDirection {
  /// Money came in: a receive, or what a swap brought in.
  incoming,

  /// Money left: a send, also when another transaction replaced it.
  outgoing,

  /// Neither: the coins stayed in the wallet, as in a redeposit or a swap
  /// that gave them back, or the amount never arrived, as in an unfinished
  /// swap, or the kind is unknown. Only fees left; the details show them as
  /// the fee.
  neutral,
}

/// How the history writes amounts: the sign of each kind of transaction,
/// and the digits of each asset. The list rows and the details share it.
///
/// Amounts are exact integer base units (8 decimals for every asset), so
/// the text never comes from a `double` and is never rounded up. The sign
/// comes from [direction] only: the digits are the size of the amount, so a
/// negative amount, which the wallet never reports, cannot fail a row.
abstract final class TransactionValueFormatter {
  /// The direction of the amount a row or the details hero shows for
  /// [transaction]:
  /// - a receive is [AmountDirection.incoming], a send
  ///   [AmountDirection.outgoing];
  /// - a swap or a peg shows what it brought in, so it is incoming; the
  ///   list also shows what it sent, as outgoing, in the other asset. It is
  ///   [AmountDirection.neutral] while it has not brought the amount in
  ///   (refundable, failed, or a side unknown), and when both sides are the
  ///   same asset: the coins came back, a refund, not money arriving;
  /// - a redeposit moves coins inside the wallet, so it is neutral, as an
  ///   unknown kind is.
  static AmountDirection direction(Transaction transaction) {
    switch (transaction.type) {
      case TransactionType.receive:
        return AmountDirection.incoming;
      case TransactionType.send:
        return AmountDirection.outgoing;
      case TransactionType.swap:
      case TransactionType.submarine:
        final from = transaction.fromAsset;
        final to = transaction.toAsset;
        final unfinished =
            transaction.status == TransactionStatus.refundable ||
            transaction.status == TransactionStatus.failed;
        if (from == null ||
            to == null ||
            transaction.receivedAmount == null ||
            from == to ||
            unfinished) {
          return AmountDirection.neutral;
        }
        return AmountDirection.incoming;
      case TransactionType.redeposit:
      case TransactionType.unknown:
        return AmountDirection.neutral;
    }
  }

  /// "+" for money in, [minus] for money out, nothing for neither.
  static String sign(Transaction transaction, {String minus = '-'}) =>
      switch (direction(transaction)) {
        AmountDirection.incoming => '+',
        AmountDirection.outgoing => minus,
        AmountDirection.neutral => '',
      };

  /// The amount of a list row with its sign: sats for BTC and L-BTC
  /// (`+1.234 sats`), the currency sign for USDt and DePix (`-R$ 5,00`),
  /// written the [locale] way.
  static String formatTransactionValue({
    required Transaction transaction,
    required MoneyLocale locale,
  }) {
    final sign = TransactionValueFormatter.sign(transaction);
    final amount = transaction.amount;
    final asset = transaction.asset;
    return switch (asset) {
      Asset.btc || Asset.lbtc =>
        '$sign${sats(amount, locale)} ${amount == BigInt.one ? 'sat' : 'sats'}',
      Asset.usdt => '$sign\$ ${shortToken(asset, amount, locale)}',
      Asset.depix => '${sign}R\$ ${shortToken(asset, amount, locale)}',
    };
  }

  /// Whole sats, grouped by thousands: `1.234.567` in pt-BR.
  static String sats(BigInt sats, MoneyLocale locale) =>
      MoneyParser.formatUnits(sats.abs(), decimals: 0, locale: locale);

  /// BTC or L-BTC in whole coins, exact: `0,00012345` for 12 345 sats and
  /// `1,50` for 150 000 000. Up to 8 decimals, so a small amount never reads
  /// as zero; at least 2.
  static String coin(BigInt sats, MoneyLocale locale) =>
      MoneyParser.formatUnits(
        sats.abs(),
        decimals: 8,
        locale: locale,
        minFractionDigits: 2,
      );

  /// A USDt or DePix amount, exact: `10,999` stays `10,999`, never `11,00`.
  static String exactToken(Asset asset, BigInt units, MoneyLocale locale) =>
      MoneyParser.formatUnits(
        units.abs(),
        decimals: MoneyParser.decimalsOf(asset),
        locale: locale,
        minFractionDigits: MoneyParser.centsDecimals,
      );

  /// A USDt or DePix amount for a list row: 2 decimals, cut, never rounded
  /// up (`10,999` is `10,99`). An amount below one cent shows its own
  /// digits, up to 8 (`0,005`), instead of `0,00`.
  static String shortToken(Asset asset, BigInt units, MoneyLocale locale) {
    final decimals = MoneyParser.decimalsOf(asset);
    final cent = BigInt.from(10).pow(decimals - MoneyParser.centsDecimals);
    final size = units.abs();
    if (size > BigInt.zero && size < cent) {
      return exactToken(asset, size, locale);
    }
    return MoneyParser.formatUnits(
      size,
      decimals: decimals,
      locale: locale,
      minFractionDigits: MoneyParser.centsDecimals,
      maxFractionDigits: MoneyParser.centsDecimals,
    );
  }

  /// The amount of a detail, without sign: sats for BTC and L-BTC, the
  /// exact amount for USDt and DePix.
  static String detailAmount(Asset asset, BigInt units, MoneyLocale locale) =>
      switch (asset) {
        Asset.btc || Asset.lbtc => sats(units, locale),
        Asset.usdt || Asset.depix => exactToken(asset, units, locale),
      };

  /// What [units] of the asset of [quote] are worth at that price, with the
  /// currency [symbol]: `R$ 45,67`, cut to the cent. A value below one cent
  /// reads `< R$ 0,01`, not zero. Null when the price is not usable.
  ///
  /// The price is the current one: the history keeps no price of the day
  /// of the transaction, so the caller labels it as the current value.
  static String? fiat({
    required BigInt units,
    required PriceQuote quote,
    required String symbol,
    required MoneyLocale locale,
  }) {
    final BigInt cents;
    try {
      cents = MoneyParser.baseUnitsToFiatMinor(
        units: units,
        quote: quote,
        assetDecimals: MoneyParser.decimalsOf(quote.asset),
        rounding: RoundingMode.down,
      );
    } on ArgumentError {
      return null;
    }
    if (cents == BigInt.zero && units > BigInt.zero) {
      return '< $symbol ${MoneyParser.formatCents(1, locale: locale)}';
    }
    return '$symbol ${MoneyParser.formatCents(cents.toInt(), locale: locale)}';
  }
}
