import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

/// The amount of a receive request as text, and the base units it stands
/// for, with no `double` in between.
///
/// Two texts carry it. The stablecoin field shows cents the app locale's
/// way, grouped by thousands (`1.234,50` in pt-BR, as
/// `CentsAmountInputFormatter` writes it). `receiveAmountProvider` and the
/// payment URI hold it plain (`1234.5`), whatever the locale.
abstract final class ReceiveAmountUnits {
  /// Decimals the stablecoin field shows.
  static const int fieldDecimals = 2;

  /// Base units of [asset] that [text], typed in the asset field the
  /// [locale] way, stands for; null for an empty field or any text that is
  /// not an amount.
  static BigInt? parseField(String text, Asset asset, MoneyLocale locale) =>
      MoneyParser.tryParseUnits(
        text,
        decimals: MoneyParser.decimalsOf(asset),
        locale: locale,
      );

  /// [units] of [asset] as the asset field writes them, the [locale] way
  /// with 2 decimals: 123450000000 USDt is `1.234,50` in pt-BR. An amount
  /// between two cents shows the nearest one.
  static String formatField(BigInt units, Asset asset, MoneyLocale locale) =>
      MoneyParser.formatUnits(
        units,
        decimals: MoneyParser.decimalsOf(asset),
        locale: locale,
        minFractionDigits: fieldDecimals,
        maxFractionDigits: fieldDecimals,
        rounding: RoundingMode.halfUp,
      );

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
