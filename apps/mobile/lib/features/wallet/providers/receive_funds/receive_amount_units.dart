import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

/// The amount of a receive request as text, and the base units it stands
/// for, with no `double` in between.
///
/// Two texts carry it. The stablecoin field shows the app locale's decimal
/// separator, never grouped (`10,5` in pt-BR, as
/// `DecimalAmountInputFormatter` keeps it). `receiveAmountProvider` and the
/// payment URI hold it plain (`10.5`), whatever the locale.
abstract final class ReceiveAmountUnits {
  /// Base units of [asset] that [text], typed in the asset field the
  /// [locale] way, stands for; null for no amount yet, such as an empty or
  /// half-typed field (`10,`).
  static BigInt? parseField(String text, Asset asset, MoneyLocale locale) =>
      MoneyParser.tryParseUnits(
        text,
        decimals: MoneyParser.decimalsOf(asset),
        locale: locale,
      );

  /// [units] of [asset] as the asset field writes them, the [locale] way
  /// and never grouped: 1050000000 USDt is `10,5` in pt-BR.
  static String formatField(BigInt units, Asset asset, MoneyLocale locale) =>
      formatPlain(units, asset).replaceFirst('.', locale.decimalSeparator);

  /// Base units of [asset] that the plain [text] (`10.5`) stands for; null
  /// for any other text.
  static BigInt? parsePlain(String text, Asset asset) =>
      MoneyParser.tryParseUnits(
        text,
        decimals: MoneyParser.decimalsOf(asset),
        locale: MoneyLocale.plain,
      );

  /// [units] of [asset] as plain text: 1050000000 USDt is `10.5`.
  static String formatPlain(BigInt units, Asset asset) =>
      MoneyParser.formatUnits(
        units,
        decimals: MoneyParser.decimalsOf(asset),
        locale: MoneyLocale.plain,
      );
}
