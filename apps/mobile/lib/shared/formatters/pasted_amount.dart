import 'package:flutter/services.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';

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

  /// The text [next] puts in place of a part of [previous]: by the
  /// selections when they tell, otherwise between the longest head and tail
  /// the two texts share. Empty for a deletion.
  static String insertedText(
    TextEditingValue previous,
    TextEditingValue next,
  ) => _inserted(previous, next) ?? _changed(previous.text, next.text);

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
  /// Spaces of any kind, the no-break ones included, go first, and so does
  /// one of [marks], the units the field is in, at the start and one at the
  /// end: `R$ 1.234,56` in a reais field reads as `1.234,56` ([bare]).
  ///
  /// The text is then read the way the app [language] writes amounts:
  /// `1.000` is a thousand in pt and es, and `1,000` in English. A single
  /// separator followed by exactly three digits can read either way; the
  /// language decides. Text the language does not read is then read the
  /// way the field shows amounts ([shown]), so what a field shows pastes
  /// back as the same amount: `0.29000000` in a BTC field in pt, or
  /// `1.234,56` in a reais field in English. Anything else, such as two
  /// decimal separators, badly placed groups, too many decimals, a sign, a
  /// letter or the mark of another unit, is no amount.
  static BigInt? parse(
    String text, {
    required int decimals,
    required MoneyLocale language,
    MoneyLocale? shown,
    Set<String> marks = const {},
  }) {
    final amount = bare(text, marks);
    final read = MoneyParser.tryParseUnits(
      amount,
      decimals: decimals,
      locale: language,
    );
    if (read != null || shown == null || shown == language) return read;
    return MoneyParser.tryParseUnits(amount, decimals: decimals, locale: shown);
  }

  /// [text] without its spaces, of any kind, and without one of [marks] at
  /// its start and one at its end, in any case: `R$ 1.234,56`, `1.234,56
  /// BRL` and `R$`, a no-break space and `1.234,56` are `1.234,56` with the marks of reais.
  ///
  /// A mark of a unit the field is not in stays, so the text is no amount:
  /// R$ 10 is not 10 BTC.
  static String bare(String text, Set<String> marks) {
    var bare = text.replaceAll(_space, '');
    // `US$` before `$`, `SATS` before `SAT`.
    final longestFirst = marks.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final mark in longestFirst) {
      if (bare.length >= mark.length &&
          bare.substring(0, mark.length).toUpperCase() == mark.toUpperCase()) {
        bare = bare.substring(mark.length);
        break;
      }
    }
    for (final mark in longestFirst) {
      final start = bare.length - mark.length;
      if (start >= 0 &&
          bare.substring(start).toUpperCase() == mark.toUpperCase()) {
        bare = bare.substring(0, start);
        break;
      }
    }
    return bare;
  }

  static final RegExp _space = RegExp(r'\s');

  static final RegExp _nonZeroDigit = RegExp('[1-9]');

  static bool _showsNoAmount(String text) => !_nonZeroDigit.hasMatch(text);
}

/// The marks a pasted amount may carry for the unit of its field: a
/// currency symbol or code, or a ticker ([PastedAmount.bare]).
abstract final class AmountMarks {
  static const Set<String> brl = {r'R$', 'BRL'};

  static const Set<String> usd = {r'US$', 'USD', r'$'};

  static const Set<String> sats = {'SATS', 'SAT'};

  static const Set<String> btc = {'BTC', '₿'};

  static const Set<String> lbtc = {'L-BTC', 'LBTC'};

  static const Set<String> usdt = {'USDT', 'USD₮', ...usd};

  static const Set<String> depix = {'DEPIX', ...brl};

  /// The marks of an amount in [currency].
  static Set<String> ofCurrency(Currency currency) => switch (currency) {
    Currency.brl => brl,
    Currency.usd => usd,
  };

  /// The marks of an amount in [asset]. A stablecoin also takes the marks
  /// of the currency it follows: Depix is a real, USDt a dollar.
  static Set<String> ofAsset(Asset asset) => switch (asset) {
    Asset.btc => btc,
    Asset.lbtc => lbtc,
    Asset.usdt => usdt,
    Asset.depix => depix,
  };
}
