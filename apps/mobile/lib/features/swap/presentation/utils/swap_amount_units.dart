import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

/// The stablecoin amount of the swap screen's "you send" field as text, and
/// the base units it stands for, with no `double` in between.
///
/// The field is written the app language's way (`10,5` in pt-BR), as
/// `DecimalAmountInputFormatter` keeps it.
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
  /// balance. The swap still asks for the exact [units].
  static String formatField(BigInt units, Asset asset, MoneyLocale locale) =>
      MoneyParser.formatUnits(
        units,
        decimals: MoneyParser.decimalsOf(asset),
        locale: MoneyLocale.plain,
        minFractionDigits: shownDecimals,
        maxFractionDigits: shownDecimals,
        rounding: RoundingMode.down,
      ).replaceFirst('.', locale.decimalSeparator);
}
