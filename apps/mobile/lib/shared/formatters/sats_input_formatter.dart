import 'package:flutter/services.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';

/// Writes a whole number of sats grouped by dots, as `1.234.567`, whatever
/// the language.
///
/// A paste is a whole amount ([PastedAmount]), read the way the app
/// [language] writes amounts, then the way the field shows them, without
/// its spaces and a `sats` mark. A sat has no decimals: a paste with any,
/// or that is not an amount, keeps the field as it was.
class SatsInputFormatter extends TextInputFormatter {
  SatsInputFormatter({this.language = MoneyLocale.ptBr});

  /// How the app language writes amounts, to read a paste.
  final MoneyLocale language;

  static const int _maxDigits = 16;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final pasted = PastedAmount.textOf(oldValue, newValue);
    if (pasted != null) {
      final sats = PastedAmount.parse(
        pasted,
        decimals: 0,
        language: language,
        shown: MoneyLocale.ptBr,
        marks: AmountMarks.sats,
      );
      if (sats == null || sats.toString().length > _maxDigits) {
        return oldValue;
      }
      return _written(sats.toString());
    }

    if (newValue.text.isEmpty) {
      return const TextEditingValue(
        text: '0',
        selection: TextSelection.collapsed(offset: 1),
      );
    }

    String newDigits = newValue.text.replaceAll(RegExp(r'[^\d]'), '');

    if (newDigits.isEmpty) {
      return const TextEditingValue(
        text: '0',
        selection: TextSelection.collapsed(offset: 1),
      );
    }

    newDigits = newDigits.replaceFirst(RegExp(r'^0+'), '');
    if (newDigits.isEmpty) {
      newDigits = '0';
    }

    // 16 raw digits matches the max BTC supply in sats
    // (2,100,000,000,000,000) and aligns with the BTC/fiat formatter
    // caps so all three input modes share the same digit budget.
    if (newDigits.length > _maxDigits) {
      newDigits = newDigits.substring(0, _maxDigits);
    }

    return _written(newDigits);
  }

  /// [newDigits], the sats without leading zeros, as the field writes them.
  TextEditingValue _written(String newDigits) {
    final formattedText = _formatWithThousandsSeparator(newDigits);

    return TextEditingValue(
      text: formattedText,
      selection: TextSelection.collapsed(offset: formattedText.length),
    );
  }

  String _formatWithThousandsSeparator(String digits) {
    final buffer = StringBuffer();
    final length = digits.length;

    for (int i = 0; i < length; i++) {
      if (i > 0 && (length - i) % 3 == 0) {
        buffer.write('.');
      }
      buffer.write(digits[i]);
    }

    return buffer.toString();
  }

  static int parseValue(String formattedText) {
    final digitsOnly = formattedText.replaceAll('.', '');

    return int.tryParse(digitsOnly) ?? 0;
  }

  static String formatValue(int value) {
    if (value <= 0) return '0';

    final formatter = SatsInputFormatter();
    return formatter._formatWithThousandsSeparator(value.toString());
  }
}
