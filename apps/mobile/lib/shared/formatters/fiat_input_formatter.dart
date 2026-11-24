import 'package:flutter/services.dart';
import 'package:mooze_mobile/shared/formatters/below_cent.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';

/// Writes a fiat amount as `1.234,56`, whatever the language, and fills it
/// from the right: each digit typed comes in as the last cent.
///
/// A paste is a whole amount ([PastedAmount]): `950` pasted is 950,00, and
/// `1.000,50` is a thousand and fifty cents. It is read the way the app
/// [language] writes amounts, then the way the field shows them, without
/// its spaces and the [marks] of the currency (`R$ 1.234,56`). A paste that
/// is not an amount keeps the field as it was.
class FiatInputFormatter extends TextInputFormatter {
  FiatInputFormatter({
    this.language = MoneyLocale.ptBr,
    this.marks = AmountMarks.brl,
  });

  /// How the app language writes amounts, to read a paste.
  final MoneyLocale language;

  /// The symbols and codes of the currency a paste may carry.
  final Set<String> marks;

  static const int _decimalPlaces = 2;

  /// 16 raw digits = 14 integer + 2 decimal.
  static const int _maxDigits = 16;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    // A field that shows an amount below a cent, `< 0,01`, starts over.
    final fresh = BelowCent.editOf(oldValue, newValue);
    if (fresh != null) return formatEditUpdate(TextEditingValue.empty, fresh);
    final pasted = PastedAmount.textOf(oldValue, newValue);
    if (pasted != null) {
      final cents = PastedAmount.parse(
        pasted,
        decimals: _decimalPlaces,
        language: language,
        shown: MoneyLocale.ptBr,
        marks: marks,
      );
      if (cents == null || cents.toString().length > _maxDigits) {
        return oldValue;
      }
      return _written(cents.toString());
    }

    if (newValue.text.isEmpty) {
      return const TextEditingValue(
        text: '0,00',
        selection: TextSelection.collapsed(offset: 4),
      );
    }

    String newDigits = newValue.text.replaceAll(RegExp(r'[^\d]'), '');

    if (newDigits.isEmpty) {
      return const TextEditingValue(
        text: '0,00',
        selection: TextSelection.collapsed(offset: 4),
      );
    }

    newDigits = newDigits.replaceFirst(RegExp(r'^0+'), '');
    if (newDigits.isEmpty) {
      newDigits = '0';
    }

    // 16 raw digits = 14 integer + 2 decimal, matching the BTC/sats
    // formatter caps so all three input modes share the same digit
    // budget. Per-screen tighter caps (e.g. the Pix flow) override via
    // subclass.
    if (newDigits.length > _maxDigits) {
      newDigits = newDigits.substring(0, _maxDigits);
    }

    return _written(newDigits);
  }

  /// [newDigits], the amount in cents without leading zeros, as the field
  /// writes it.
  TextEditingValue _written(String newDigits) {
    if (newDigits.length < 3) {
      newDigits = newDigits.padLeft(3, '0');
    }

    final integerPart = newDigits.substring(
      0,
      newDigits.length - _decimalPlaces,
    );
    final decimalPart = newDigits.substring(newDigits.length - _decimalPlaces);

    final formattedInteger = _formatIntegerWithThousandsSeparator(integerPart);

    final formattedText = '$formattedInteger,$decimalPart';

    return TextEditingValue(
      text: formattedText,
      selection: TextSelection.collapsed(offset: formattedText.length),
    );
  }

  String _formatIntegerWithThousandsSeparator(String integer) {
    integer = integer.replaceFirst(RegExp(r'^0+'), '');
    if (integer.isEmpty) integer = '0';

    final buffer = StringBuffer();
    final length = integer.length;

    for (int i = 0; i < length; i++) {
      if (i > 0 && (length - i) % 3 == 0) {
        buffer.write('.');
      }
      buffer.write(integer[i]);
    }

    return buffer.toString();
  }

  static double parseValue(String formattedText) {
    final normalized = formattedText.replaceAll('.', '').replaceAll(',', '.');

    return double.tryParse(normalized) ?? 0.0;
  }

  static String formatValue(double value) {
    if (value <= 0) return '0,00';
    final cents = (value * 100).round();

    final centsString = cents.toString().padLeft(3, '0');

    final integerPart = centsString.substring(0, centsString.length - 2);
    final decimalPart = centsString.substring(centsString.length - 2);

    final formatter = FiatInputFormatter();
    final formattedInteger = formatter._formatIntegerWithThousandsSeparator(
      integerPart,
    );

    return '$formattedInteger,$decimalPart';
  }
}
