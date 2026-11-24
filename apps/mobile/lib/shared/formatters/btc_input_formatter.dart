import 'package:flutter/services.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';

/// Writes an amount of an asset with 8 decimals as `0.29000000`, whatever
/// the language, and fills it from the right: each digit typed comes in as
/// the last base unit.
///
/// A paste is a whole amount ([PastedAmount]): `0.5` pasted is half a
/// bitcoin, and `950` is 950. It is read the way the app [language] writes
/// amounts, then the way the field shows them, without its spaces and the
/// [marks] of the asset (`0.5 BTC`). A paste that is not an amount keeps
/// the field as it was.
class BtcInputFormatter extends TextInputFormatter {
  BtcInputFormatter({
    this.language = MoneyLocale.plain,
    this.marks = AmountMarks.btc,
  });

  /// How the app language writes amounts, to read a paste.
  final MoneyLocale language;

  /// The ticker and symbols of the asset a paste may carry.
  final Set<String> marks;

  static const int _decimalPlaces = 8;

  static const int _maxDigits = 16;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final pasted = PastedAmount.textOf(oldValue, newValue);
    if (pasted != null) {
      final units = PastedAmount.parse(
        pasted,
        decimals: _decimalPlaces,
        language: language,
        shown: MoneyLocale.plain,
        marks: marks,
      );
      if (units == null || units.toString().length > _maxDigits) {
        return oldValue;
      }
      return _written(units.toString());
    }

    if (newValue.text.isEmpty) {
      return const TextEditingValue(
        text: '0.00000000',
        selection: TextSelection.collapsed(offset: 10),
      );
    }

    String newDigits = newValue.text.replaceAll(RegExp(r'[^\d]'), '');

    if (newDigits.isEmpty) {
      return const TextEditingValue(
        text: '0.00000000',
        selection: TextSelection.collapsed(offset: 10),
      );
    }

    newDigits = newDigits.replaceFirst(RegExp(r'^0+'), '');
    if (newDigits.isEmpty) {
      newDigits = '0';
    }

    if (newDigits.length > _maxDigits) {
      newDigits = newDigits.substring(0, _maxDigits);
    }

    return _written(newDigits);
  }

  /// [newDigits], the amount in base units without leading zeros, as the
  /// field writes it.
  TextEditingValue _written(String newDigits) {
    String formattedText;

    if (newDigits.length <= _decimalPlaces) {
      newDigits = newDigits.padLeft(_decimalPlaces, '0');
      formattedText = '0.$newDigits';
    } else {
      final integerPart = newDigits.substring(
        0,
        newDigits.length - _decimalPlaces,
      );
      final decimalPart = newDigits.substring(
        newDigits.length - _decimalPlaces,
      );
      formattedText = '$integerPart.$decimalPart';
    }

    return TextEditingValue(
      text: formattedText,
      selection: TextSelection.collapsed(offset: formattedText.length),
    );
  }

  static double parseValue(String formattedText) {
    final cleanText = formattedText.replaceAll(RegExp(r'[^\d]'), '');
    if (cleanText.isEmpty) return 0.0;

    final trimmed = cleanText.replaceFirst(RegExp(r'^0+'), '');
    if (trimmed.isEmpty) return 0.0;

    if (trimmed.length <= _decimalPlaces) {
      final paddedDigits = trimmed.padLeft(_decimalPlaces, '0');
      return double.parse('0.$paddedDigits');
    } else {
      final integerPart = trimmed.substring(0, trimmed.length - _decimalPlaces);
      final decimalPart = trimmed.substring(trimmed.length - _decimalPlaces);
      return double.parse('$integerPart.$decimalPart');
    }
  }

  static String formatValue(double value) {
    if (value <= 0) return '0.00000000';

    return value.toStringAsFixed(_decimalPlaces);
  }
}
