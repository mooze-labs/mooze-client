import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:mooze_mobile/shared/formatters/below_cent.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';

/// Keeps a typed amount in the shape [MoneyParser] reads in [locale]:
/// digits and at most one decimal separator, with at most [decimals]
/// digits after it.
///
/// The decimal key of a keyboard is `,` or `.` by the device region, not by
/// the app language, so either one typed becomes the decimal separator of
/// [locale]. The text is never grouped by thousands: `1.000` typed in pt-BR
/// shows as `1,000`, which reads as one, as it is then taken.
///
/// A paste is a whole amount, read the [locale] way first, as the receive
/// field reads it, and kept without its groups: `1.000` pasted in pt-BR or
/// Spanish is a thousand and shows as `1000`, `1.000,50` shows as
/// `1000,50`, and `1,000` in English as `1000`. A single separator followed
/// by exactly three digits can read either way; the language decides. A
/// paste the language does not read follows the rule for typing (`10.50`
/// pasted in pt-BR is `10,50`). Its spaces and the [marks] of the asset
/// go first (`R$ 1.234,56` in Depix). Badly grouped text (`1.00,5`) is
/// still refused.
///
/// An edit that does not fit, such as a second separator, a letter or a
/// sign, keeps the text as it was. Half-typed text (`10,`, `,5`) fits:
/// [MoneyParser] reads it as no amount yet.
class DecimalAmountInputFormatter extends TextInputFormatter {
  DecimalAmountInputFormatter({
    required this.locale,
    required this.decimals,
    this.marks = const {},
  }) : assert(decimals >= 0 && decimals < _maxDigits),
       _shape = RegExp(
         '^[0-9]{0,${_maxDigits - decimals}}'
         '${decimals == 0 ? '' : '(?:${RegExp.escape(locale.decimalSeparator)}[0-9]{0,$decimals})?'}'
         r'$',
       );

  final MoneyLocale locale;

  /// Decimals of the asset or currency typed.
  final int decimals;

  /// The ticker and symbols of the asset a paste may carry.
  final Set<String> marks;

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
    // A field that shows an amount below a cent, `< 0,01`, starts over.
    final fresh = BelowCent.editOf(oldValue, newValue);
    if (fresh != null) return formatEditUpdate(TextEditingValue.empty, fresh);
    // A key typed keeps the rule below. A paste is read the language's way
    // first, with its groups.
    if (insertsSeveralCharacters(oldValue.text, newValue.text)) {
      final bare = PastedAmount.bare(newValue.text, marks);
      if (bare != newValue.text) {
        newValue = TextEditingValue(
          text: bare,
          selection: TextSelection.collapsed(offset: bare.length),
        );
      }
      final read = _withoutGroups(newValue);
      if (read != null) return read;
    }
    // One character for one, so the selection stays where it was.
    final text = newValue.text.replaceAll(
      _anySeparator,
      locale.decimalSeparator,
    );
    if (_shape.hasMatch(text)) return newValue.copyWith(text: text);
    return oldValue;
  }

  /// [value] without its group separators, when [MoneyParser] reads its
  /// text the [locale] way and the digits left fit the field; otherwise
  /// null.
  TextEditingValue? _withoutGroups(TextEditingValue value) {
    final group = locale.groupSeparator;
    if (group == null) return null;
    final amount = MoneyParser.tryParseUnits(
      value.text,
      decimals: decimals,
      locale: locale,
    );
    if (amount == null) return null;
    final text = value.text.replaceAll(group, '');
    if (!_shape.hasMatch(text)) return null;

    // Each group separator before an offset moves it one to the left.
    int ungrouped(int offset) {
      var groups = 0;
      for (var i = 0; i < offset && i < value.text.length; i++) {
        if (value.text[i] == group) groups++;
      }
      return offset - groups;
    }

    final selection = value.selection;
    return TextEditingValue(
      text: text,
      selection: selection.copyWith(
        baseOffset: ungrouped(selection.baseOffset),
        extentOffset: ungrouped(selection.extentOffset),
      ),
    );
  }
}

/// Whether [next] puts more than one character in place of a part of
/// [previous], as a paste does. A key, also typed over a selection, puts
/// one.
bool insertsSeveralCharacters(String previous, String next) {
  final shorter = math.min(previous.length, next.length);
  var head = 0;
  while (head < shorter && previous.codeUnitAt(head) == next.codeUnitAt(head)) {
    head++;
  }
  var tail = 0;
  while (tail < shorter - head &&
      previous.codeUnitAt(previous.length - 1 - tail) ==
          next.codeUnitAt(next.length - 1 - tail)) {
    tail++;
  }
  return next.length - head - tail > 1;
}
