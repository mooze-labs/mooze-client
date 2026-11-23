import 'package:flutter/services.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

/// Keeps a typed amount in the shape [MoneyParser] reads in [locale]:
/// digits and at most one decimal separator, with at most [decimals]
/// digits after it.
///
/// The decimal key of a keyboard is `,` or `.` by the device region, not by
/// the app language, so either one typed becomes the decimal separator of
/// [locale]. The text is never grouped by thousands: `1.000` typed in pt-BR
/// shows as `1,000`, which reads as one, as it is then taken.
///
/// An edit that does not fit, such as a second separator, a letter or a
/// sign, keeps the text as it was. Half-typed text (`10,`, `,5`) fits:
/// [MoneyParser] reads it as no amount yet.
class DecimalAmountInputFormatter extends TextInputFormatter {
  DecimalAmountInputFormatter({required this.locale, required this.decimals})
    : assert(decimals >= 0 && decimals < _maxDigits),
      _shape = RegExp(
        '^[0-9]{0,${_maxDigits - decimals}}'
        '${decimals == 0 ? '' : '(?:${RegExp.escape(locale.decimalSeparator)}[0-9]{0,$decimals})?'}'
        r'$',
      );

  final MoneyLocale locale;

  /// Decimals of the asset or currency typed.
  final int decimals;

  /// Any 18 digits fit [MoneyParser.maxUnits], which has 19, so a typed
  /// amount is never too large to read.
  static const int _maxDigits = 18;

  final RegExp _shape;

  static final RegExp _anySeparator = RegExp('[.,]');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    // One character for one, so the selection stays where it was.
    final text = newValue.text.replaceAll(
      _anySeparator,
      locale.decimalSeparator,
    );
    if (!_shape.hasMatch(text)) return oldValue;
    return newValue.copyWith(text: text);
  }
}
