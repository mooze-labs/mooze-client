import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';

/// The text of the send amount field, and the base units it stands for,
/// with no `double` in between.
///
/// `0.29 * 1e8` is 28999999.999… in floating point, and truncating it sent
/// one base unit less than typed. Each unit here reads and writes the text
/// of its input formatter, whatever the app locale: the asset as
/// `0.29000000` (`BtcInputFormatter`) and fiat as `1.234,56`
/// (`FiatInputFormatter`).
abstract final class SendAmountUnits {
  /// Base units of [asset] that [text], typed in the asset, stands for;
  /// null for no amount yet, such as an empty or half-typed field.
  static int? parseAsset(String text, Asset asset) => MoneyParser.tryParseUnits(
    text,
    decimals: MoneyParser.decimalsOf(asset),
    locale: MoneyLocale.plain,
  )?.toInt();

  /// [units] of [asset] as the asset field writes them, with every
  /// decimal: 29000000 is `0.29000000`.
  static String formatAsset(int units, Asset asset) {
    final decimals = MoneyParser.decimalsOf(asset);
    return MoneyParser.formatUnits(
      BigInt.from(units),
      decimals: decimals,
      locale: MoneyLocale.plain,
      minFractionDigits: decimals,
    );
  }

  /// Cents that [text], typed in fiat, stands for; null for no amount yet.
  static int? parseFiat(String text) =>
      MoneyParser.tryParseCents(text, locale: MoneyLocale.ptBr);

  /// [cents] as the fiat field writes them: 123456 is `1.234,56`.
  static String formatFiat(BigInt cents) => MoneyParser.formatUnits(
    cents,
    decimals: MoneyParser.centsDecimals,
    locale: MoneyLocale.ptBr,
    minFractionDigits: MoneyParser.centsDecimals,
  );

  /// Base units of [asset] that [cents] buy at [quote], rounded half-up;
  /// null when the price of [quote] cannot convert.
  ///
  /// An amount above [MoneyParser.maxUnits], the largest `int`, is capped
  /// there: it is far above any balance, so the send is refused for the
  /// balance.
  static int? unitsFromCents(int cents, PriceQuote quote, Asset asset) {
    if (!_canConvert(quote) || cents < 0) return null;
    final units = MoneyParser.fiatToBaseUnits(
      fiatMinor: BigInt.from(cents),
      quote: quote,
      assetDecimals: MoneyParser.decimalsOf(asset),
    );
    return (units > MoneyParser.maxUnits ? MoneyParser.maxUnits : units)
        .toInt();
  }

  /// Cents that [units] of [asset] are worth at [quote], rounded with
  /// [rounding]; null when the price of [quote] cannot convert.
  static BigInt? centsFromUnits(
    int units,
    PriceQuote quote,
    Asset asset, {
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (!_canConvert(quote) || units < 0) return null;
    return MoneyParser.baseUnitsToFiatMinor(
      units: BigInt.from(units),
      quote: quote,
      assetDecimals: MoneyParser.decimalsOf(asset),
      rounding: rounding,
    );
  }

  /// The prices [MoneyParser] converts with: finite, from 10⁻⁸ and below
  /// 10²¹.
  static bool _canConvert(PriceQuote quote) {
    final price = quote.price;
    return price.isFinite && price >= 1e-8 && price < 1e21;
  }
}
