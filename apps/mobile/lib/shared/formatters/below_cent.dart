import 'package:flutter/services.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';

/// An amount above zero that shows as zero with 2 decimals, such as Max on
/// a balance of 0,004: it shows as `< 0,01`, never as `0,00`, which reads as
/// nothing. The amount used is still the exact one.
abstract final class BelowCent {
  /// `< 0,01` the [locale] way, with [symbol] before the digits when given:
  /// `< R$0,01`.
  static String text(MoneyLocale locale, {String symbol = ''}) =>
      '< $symbol${MoneyParser.formatCents(1, locale: locale)}';

  /// Whether a field shows [text] for an amount below a cent.
  static bool shows(String text) => text.startsWith('<');

  /// The edit [next] of a field that showed `< 0,01` in [previous], as an
  /// edit of an empty field: the key typed or the text pasted, alone. A
  /// deletion empties the field. Null when [previous] shows an amount.
  static TextEditingValue? editOf(
    TextEditingValue previous,
    TextEditingValue next,
  ) {
    if (!shows(previous.text)) return null;
    final typed = PastedAmount.insertedText(previous, next);
    return TextEditingValue(
      text: typed,
      selection: TextSelection.collapsed(offset: typed.length),
    );
  }
}
