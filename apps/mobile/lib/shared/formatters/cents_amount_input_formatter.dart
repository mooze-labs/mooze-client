import 'package:flutter/services.dart';
import 'package:mooze_mobile/shared/formatters/decimal_amount_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';

/// Fills an amount from the right, as the merchant keypad does: each digit
/// typed comes in as the last cent. `9` is `0,09`, `950` is `9,50` and
/// `123456` is `1.234,56` in pt-BR, or `1,234.56` in English.
///
/// The text is the [locale] way, grouped by thousands with 2 decimals, so
/// [MoneyParser] reads it in [locale]. Any key other than a digit changes
/// nothing, so the amount is never half-typed; backspace takes the last
/// digit off. Zero leaves the text empty, for the hint to show.
///
/// A paste is a whole amount, read the [locale] way: `1.000,50` or `9,5` in
/// pt-BR, `1,000.50` in English; `950` is 950,00. Its spaces and the
/// [marks] of the asset go first (`R$ 1.234,56` in Depix). Badly grouped
/// text (`1.00,5`), a third decimal, or anything else that is not an amount
/// in [locale] keeps the text as it was.
class CentsAmountInputFormatter extends TextInputFormatter {
  CentsAmountInputFormatter({required this.locale, this.marks = const {}});

  final MoneyLocale locale;

  /// The ticker and symbols of the asset a paste may carry.
  final Set<String> marks;

  /// 10 whole digits and 2 decimals. Any amount this long fits
  /// [MoneyParser.maxUnits] in an asset with 8 decimals.
  static const int maxDigits = 12;

  static const int _decimals = 2;

  static final BigInt _maxCents = BigInt.from(10).pow(maxDigits) - BigInt.one;

  static final RegExp _notDigit = RegExp('[^0-9]');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final BigInt? cents;
    if (insertsSeveralCharacters(oldValue.text, newValue.text)) {
      cents = PastedAmount.parse(
        newValue.text,
        decimals: _decimals,
        language: locale,
        marks: marks,
      );
    } else {
      final digits = newValue.text.replaceAll(_notDigit, '');
      cents = digits.isEmpty ? BigInt.zero : BigInt.parse(digits);
    }
    if (cents == null || cents > _maxCents) return oldValue;

    final text = cents == BigInt.zero
        ? ''
        : MoneyParser.formatUnits(
            cents,
            decimals: _decimals,
            locale: locale,
            minFractionDigits: _decimals,
          );
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
