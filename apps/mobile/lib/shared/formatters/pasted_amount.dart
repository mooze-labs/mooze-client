import 'package:flutter/services.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

/// Reads an amount pasted into an amount field.
///
/// A paste is a whole amount, never a run of keys: `950` pasted is 950,00,
/// where the same digits typed one by one fill the cents from the right to
/// 9,50, and `0.5` pasted in BTC is half a bitcoin, not 5 sats.
abstract final class PastedAmount {
  /// The text a paste puts in an amount field, for the field to read as its
  /// new amount; null when [next] puts one character or none in place of a
  /// part of [previous], as a key typed or a backspace does.
  ///
  /// A field that shows no amount yet (empty, or zero such as `0,00` or
  /// `0.00000000`) takes the pasted text alone, wherever the caret was.
  /// Otherwise the paste is read with the text around it, as the field
  /// shows it after the paste.
  static String? textOf(TextEditingValue previous, TextEditingValue next) {
    final before = previous.text;
    final after = next.text;
    final inserted = _inserted(previous, next);
    if ((inserted ?? _changed(before, after)).length <= 1) return null;
    if (!_showsNoAmount(before)) return after;
    // Without selections to say where the paste went, it went over the
    // whole text, as a value set all at once does.
    return inserted ?? after;
  }

  /// The text [next] puts in place of the selection of [previous], or null
  /// when the selections do not tell.
  ///
  /// A paste replaces the selection of [previous] and leaves the caret after
  /// the text it put.
  static String? _inserted(TextEditingValue previous, TextEditingValue next) {
    final before = previous.text;
    final after = next.text;
    final selection = previous.selection;
    final caret = next.selection;
    if (!selection.isValid ||
        !caret.isValid ||
        !caret.isCollapsed ||
        selection.end > before.length ||
        caret.baseOffset < selection.start ||
        caret.baseOffset > after.length) {
      return null;
    }
    final head = before.substring(0, selection.start);
    final tail = before.substring(selection.end);
    if (after.length != caret.baseOffset + tail.length ||
        !after.startsWith(head) ||
        !after.endsWith(tail)) {
      return null;
    }
    return after.substring(selection.start, caret.baseOffset);
  }

  /// The part of [after] between the longest head and tail it shares with
  /// [before].
  static String _changed(String before, String after) {
    final shorter = before.length < after.length ? before.length : after.length;
    var head = 0;
    while (head < shorter &&
        before.codeUnitAt(head) == after.codeUnitAt(head)) {
      head++;
    }
    var tail = 0;
    while (tail < shorter - head &&
        before.codeUnitAt(before.length - 1 - tail) ==
            after.codeUnitAt(after.length - 1 - tail)) {
      tail++;
    }
    return after.substring(head, after.length - tail);
  }

  /// [text] in base units of an amount with [decimals] decimals, or null
  /// when it is not an amount.
  ///
  /// The text is read the way the app [language] writes amounts first:
  /// `1.000` is a thousand in pt and es, and `1,000` in English. A single
  /// separator followed by exactly three digits can read either way; the
  /// language decides. Text the language does not read is then read the
  /// way the field shows amounts ([shown]), so what a field shows pastes
  /// back as the same amount: `0.29000000` in a BTC field in pt, or
  /// `1.234,56` in a reais field in English. Anything else, such as two
  /// decimal separators, badly placed groups, too many decimals, a sign or
  /// a letter, is no amount.
  static BigInt? parse(
    String text, {
    required int decimals,
    required MoneyLocale language,
    MoneyLocale? shown,
  }) {
    final read = MoneyParser.tryParseUnits(
      text,
      decimals: decimals,
      locale: language,
    );
    if (read != null || shown == null || shown == language) return read;
    return MoneyParser.tryParseUnits(text, decimals: decimals, locale: shown);
  }

  static final RegExp _nonZeroDigit = RegExp('[1-9]');

  static bool _showsNoAmount(String text) => !_nonZeroDigit.hasMatch(text);
}
