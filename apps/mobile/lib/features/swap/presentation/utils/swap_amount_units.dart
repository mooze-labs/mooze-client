import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/below_cent.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

/// The stablecoin amount of the swap screen's "you send" field as text, and
/// the base units it stands for, with no `double` in between.
///
/// The field is written the app language's way (`10,5` in pt-BR), as
/// `DecimalAmountInputFormatter` keeps it. In the fiat mode, the field
/// holds cents, and the amount asked stays in base units: an amount shown
/// in fiat is cut down, never rounded up.
abstract final class SwapAmountUnits {
  /// Decimals the field shows for an amount the screen writes, such as Max:
  /// the 2 the screen shows stablecoins with.
  static const int shownDecimals = 2;

  /// Base units of [asset] that [text] in the field stands for, read the
  /// [locale] way (`1.000,5` is a thousand and a half in pt-BR); null for no
  /// amount yet, such as an empty or half-typed field (`10,`).
  static BigInt? parseField(String text, Asset asset, MoneyLocale locale) =>
      MoneyParser.tryParseUnits(
        text,
        decimals: MoneyParser.decimalsOf(asset),
        locale: locale,
      );

  /// [units] of [asset] as the screen writes them in the field, the
  /// [locale] way and never grouped, with [shownDecimals] decimals cut
  /// down: Max on 10.999 USDt shows `10,99` in pt-BR, never more than the
  /// balance, and Max on 0.004 shows `< 0,01`. The swap still asks for the
  /// exact [units].
  static String formatField(BigInt units, Asset asset, MoneyLocale locale) {
    if (_belowCent(units, asset)) return BelowCent.text(locale);
    return MoneyParser.formatUnits(
      units,
      decimals: MoneyParser.decimalsOf(asset),
      locale: MoneyLocale.plain,
      minFractionDigits: shownDecimals,
      maxFractionDigits: shownDecimals,
      rounding: RoundingMode.down,
    ).replaceFirst('.', locale.decimalSeparator);
  }

  /// Base units of [asset] that [cents] typed in fiat ask for at [price],
  /// one unit of [asset] in the currency: the fewest worth at least
  /// [cents]. Cut down to cents again ([centsFromUnits]), they show the
  /// cents typed while a base unit is worth less than a cent. Null when
  /// [price] cannot convert.
  static BigInt? unitsFromCents(BigInt cents, Asset asset, double price) {
    if (!canConvert(price) || cents.isNegative) return null;
    return MoneyParser.fiatToBaseUnitsAt(
      fiatMinor: cents,
      price: price,
      assetDecimals: MoneyParser.decimalsOf(asset),
      rounding: RoundingMode.up,
    );
  }

  /// Cents that [units] of [asset] are worth at [price], cut down: never
  /// more than they are worth, so Max and the balance never show more than
  /// the balance. Null when [price] cannot convert.
  static BigInt? centsFromUnits(BigInt units, Asset asset, double price) {
    if (!canConvert(price) || units.isNegative) return null;
    return MoneyParser.baseUnitsToFiatMinorAt(
      units: units,
      price: price,
      assetDecimals: MoneyParser.decimalsOf(asset),
      rounding: RoundingMode.down,
    );
  }

  /// Whether [price] converts: finite, from 10⁻⁸ and below 10²¹.
  static bool canConvert(double? price) =>
      price != null && price.isFinite && price >= 1e-8 && price < 1e21;

  /// [units] of a stablecoin [asset] as the screen shows them next to the
  /// field and in the balance, the [locale] way, grouped, with 2 decimals
  /// cut down; `< 0,01` above zero and below a cent.
  static String formatShown(BigInt units, Asset asset, MoneyLocale locale) {
    if (_belowCent(units, asset)) return BelowCent.text(locale);
    return MoneyParser.formatUnits(
      units,
      decimals: MoneyParser.decimalsOf(asset),
      locale: locale,
      minFractionDigits: shownDecimals,
      maxFractionDigits: shownDecimals,
      rounding: RoundingMode.down,
    );
  }

  /// Whether [units] of [asset] are above zero and show as zero with
  /// [shownDecimals] decimals.
  static bool _belowCent(BigInt units, Asset asset) =>
      units > BigInt.zero &&
      units <
          BigInt.from(10).pow(MoneyParser.decimalsOf(asset) - shownDecimals);
}
