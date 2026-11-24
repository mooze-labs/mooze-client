import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';

/// How an amount is written: its decimal separator, and the separator that
/// may group the integer digits by thousands.
enum MoneyLocale {
  /// `1.234,56`: Brazilian Portuguese, and Spanish as the app writes it.
  ptBr(decimalSeparator: ',', groupSeparator: '.'),

  /// `1,234.56`.
  en(decimalSeparator: '.', groupSeparator: ','),

  /// `1234.56`, never grouped: the `amount` of a payment URI, the BR Code
  /// amount, and the text of `BtcInputFormatter`.
  plain(decimalSeparator: '.', groupSeparator: null);

  const MoneyLocale({
    required this.decimalSeparator,
    required this.groupSeparator,
  });

  final String decimalSeparator;
  final String? groupSeparator;

  /// How the app locale [localeName] (`pt_BR`, `es_ES`, `en_US`, or a bare
  /// language code) writes amounts. Like `localeStringProvider`, any other
  /// language writes them as English does.
  static MoneyLocale of(String localeName) {
    final language = localeName.split(RegExp('[_-]')).first.toLowerCase();
    return switch (language) {
      'pt' || 'es' => MoneyLocale.ptBr,
      _ => MoneyLocale.en,
    };
  }
}

/// Where an exact quotient that falls between two integers goes.
///
/// Amounts are never negative here, so down is also toward zero.
enum RoundingMode {
  /// Never more than the exact value: what a balance can cover.
  down,

  /// Never less than the exact value.
  up,

  /// To the nearest integer; a tie goes up.
  halfUp,
}

/// Why a text is not an amount.
enum MoneyParseError {
  empty,

  /// Not digits with one decimal separator and, optionally, well-placed
  /// group separators of the locale.
  malformed,

  /// More fractional digits than the asset or currency has. They are never
  /// rounded away: the user meant an amount that cannot be sent.
  tooManyDecimals,

  /// Above [MoneyParser.maxUnits].
  tooLarge,
}

/// A text [MoneyParser] does not read as an amount, and why.
class MoneyFormatException extends FormatException {
  MoneyFormatException(this.error) : super('Not an amount: ${error.name}');

  final MoneyParseError error;
}

/// Reads typed and received amounts into integer base units or cents, and
/// writes them back, with no `double` in between.
///
/// `0.29 * 1e8` is 28999999.999… in floating point, and truncating it sends
/// one base unit less than typed. Here the decimal text maps to an integer
/// with string arithmetic only, and back.
///
/// The grammar is strict, so a misread amount fails instead of passing:
/// - the integer part is digits, or digits grouped by thousands with the
///   locale's group separator (`1.234.567` in pt-BR). A group of other than
///   three digits, or a first group starting with 0, is malformed: in pt-BR,
///   `1.5` and `0.500` carry a decimal point the user typed, not 15 or 500;
/// - the fraction, when present, follows one decimal separator and has 1 to
///   `decimals` digits (`10,` and `,5` are malformed);
/// - no sign, exponent, space or other character. Callers trim first.
///
/// `1.000` is still 1000 in pt-BR and 1 in English: the caller names the
/// locale on every call.
abstract final class MoneyParser {
  /// Decimals of [asset]. All four Mooze holds have 8: BTC, L-BTC, USDt and
  /// DePix. A new asset must state its own here.
  static int decimalsOf(Asset asset) => switch (asset) {
    Asset.btc || Asset.lbtc || Asset.usdt || Asset.depix => 8,
  };

  /// Decimals of a fiat amount in cents (BRL, USD).
  static const int centsDecimals = 2;

  /// The largest amount a parse returns. It fits a Dart `int` and a Rust
  /// `u64`, so `toInt()` on a parsed amount is exact.
  static final BigInt maxUnits = (BigInt.one << 63) - BigInt.one;

  /// [text] in base units of an asset with [decimals] decimals, written the
  /// [locale] way: `0,29` in pt-BR with 8 decimals is 29000000.
  ///
  /// Throws a [MoneyFormatException] for anything else.
  static BigInt parseUnits(
    String text, {
    required int decimals,
    required MoneyLocale locale,
  }) {
    RangeError.checkNotNegative(decimals, 'decimals');
    if (text.isEmpty) throw MoneyFormatException(MoneyParseError.empty);
    final match = _grammars[locale]!.firstMatch(text);
    if (match == null) throw MoneyFormatException(MoneyParseError.malformed);
    final fraction = match.group(2) ?? '';
    if (fraction.length > decimals) {
      throw MoneyFormatException(MoneyParseError.tooManyDecimals);
    }
    var whole = match.group(1)!;
    final group = locale.groupSeparator;
    if (group != null) whole = whole.replaceAll(group, '');
    final units = BigInt.parse('$whole${fraction.padRight(decimals, '0')}');
    if (units > maxUnits) throw MoneyFormatException(MoneyParseError.tooLarge);
    return units;
  }

  /// [parseUnits], or `null` for a text that is not an amount.
  static BigInt? tryParseUnits(
    String text, {
    required int decimals,
    required MoneyLocale locale,
  }) {
    try {
      return parseUnits(text, decimals: decimals, locale: locale);
    } on MoneyFormatException {
      return null;
    }
  }

  /// [text] in cents, with at most 2 decimals: `64,35` in pt-BR, or
  /// `64.35` in English or plain, is 6435.
  ///
  /// The fiat fields (`FiatInputFormatter`) write pt-BR whatever the
  /// currency, and a BR Code amount is plain.
  ///
  /// Throws a [MoneyFormatException] for anything else.
  static int parseCents(String text, {required MoneyLocale locale}) =>
      parseUnits(text, decimals: centsDecimals, locale: locale).toInt();

  /// [parseCents], or `null` for a text that is not an amount.
  static int? tryParseCents(String text, {required MoneyLocale locale}) =>
      tryParseUnits(text, decimals: centsDecimals, locale: locale)?.toInt();

  /// [units] of an asset with [decimals] decimals as text, the [locale] way,
  /// grouped by thousands unless [MoneyLocale.plain].
  ///
  /// The fraction shows at least [minFractionDigits] and at most
  /// [maxFractionDigits] digits (all [decimals] when null), without trailing
  /// zeros past the minimum. Digits past the maximum are cut with
  /// [rounding]: [RoundingMode.down] never shows more than [units].
  ///
  /// With the defaults, [parseUnits] reads the text back to [units].
  static String formatUnits(
    BigInt units, {
    required int decimals,
    required MoneyLocale locale,
    int minFractionDigits = 0,
    int? maxFractionDigits,
    RoundingMode rounding = RoundingMode.down,
  }) {
    RangeError.checkNotNegative(decimals, 'decimals');
    final shownDecimals = maxFractionDigits ?? decimals;
    RangeError.checkValueInInterval(
      shownDecimals,
      0,
      decimals,
      'maxFractionDigits',
    );
    RangeError.checkValueInInterval(
      minFractionDigits,
      0,
      shownDecimals,
      'minFractionDigits',
    );
    if (units.isNegative) {
      throw ArgumentError.value(units, 'units', 'must not be negative');
    }

    final shown = _divide(units, _ten.pow(decimals - shownDecimals), rounding);
    final digits = shown.toString().padLeft(shownDecimals + 1, '0');
    final point = digits.length - shownDecimals;
    var end = digits.length;
    while (end > point + minFractionDigits && digits[end - 1] == '0') {
      end--;
    }
    final whole = _group(digits.substring(0, point), locale.groupSeparator);
    final fraction = digits.substring(point, end);
    return fraction.isEmpty
        ? whole
        : '$whole${locale.decimalSeparator}$fraction';
  }

  /// [cents] as text with both decimals, the [locale] way: 123456 is
  /// `1.234,56` in pt-BR, as `FiatInputFormatter` writes it.
  static String formatCents(int cents, {required MoneyLocale locale}) =>
      formatUnits(
        BigInt.from(cents),
        decimals: centsDecimals,
        locale: locale,
        minFractionDigits: centsDecimals,
      );

  /// Base units of an asset with [assetDecimals] decimals that [fiatMinor]
  /// cents buy at [quote], rounded with [rounding].
  ///
  /// This is the one place a `double` meets an amount: the price of
  /// [quote], read once as its 8-decimal text (`toStringAsFixed(8)`) and
  /// then used as an integer. Freshness is the caller's to check
  /// (`ConversionQuote.fresh`).
  ///
  /// Throws an [ArgumentError] for negative [fiatMinor], or a price that is
  /// not finite, not positive, below 10⁻⁸ or from 10²¹ on. The result is
  /// not capped at [maxUnits].
  static BigInt fiatToBaseUnits({
    required BigInt fiatMinor,
    required PriceQuote quote,
    required int assetDecimals,
    RoundingMode rounding = RoundingMode.halfUp,
  }) => fiatToBaseUnitsAt(
    fiatMinor: fiatMinor,
    price: quote.price,
    assetDecimals: assetDecimals,
    rounding: rounding,
  );

  /// [fiatToBaseUnits] at a bare [price], one unit of the asset in the
  /// currency, for a screen that holds a price and no [PriceQuote].
  static BigInt fiatToBaseUnitsAt({
    required BigInt fiatMinor,
    required double price,
    required int assetDecimals,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (fiatMinor.isNegative) {
      throw ArgumentError.value(fiatMinor, 'fiatMinor', 'must not be negative');
    }
    RangeError.checkNotNegative(assetDecimals, 'assetDecimals');
    final scaled = _scaledPrice(price);
    // units = cents / 10^2 / (price / 10^8) * 10^assetDecimals
    return _divide(
      fiatMinor * _ten.pow(_priceDecimals + assetDecimals),
      scaled * _ten.pow(centsDecimals),
      rounding,
    );
  }

  /// Cents that [units] of an asset with [assetDecimals] decimals are worth
  /// at [quote], rounded with [rounding]: the inverse of [fiatToBaseUnits].
  ///
  /// While a cent buys at least one base unit, half-up both ways reads an
  /// amount converted from cents back to the same cents, so a fiat field
  /// redrawn from base units keeps what the user typed.
  ///
  /// Throws an [ArgumentError] as [fiatToBaseUnits] does.
  static BigInt baseUnitsToFiatMinor({
    required BigInt units,
    required PriceQuote quote,
    required int assetDecimals,
    RoundingMode rounding = RoundingMode.halfUp,
  }) => baseUnitsToFiatMinorAt(
    units: units,
    price: quote.price,
    assetDecimals: assetDecimals,
    rounding: rounding,
  );

  /// [baseUnitsToFiatMinor] at a bare [price], as [fiatToBaseUnitsAt].
  static BigInt baseUnitsToFiatMinorAt({
    required BigInt units,
    required double price,
    required int assetDecimals,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (units.isNegative) {
      throw ArgumentError.value(units, 'units', 'must not be negative');
    }
    RangeError.checkNotNegative(assetDecimals, 'assetDecimals');
    final scaled = _scaledPrice(price);
    return _divide(
      units * scaled * _ten.pow(centsDecimals),
      _ten.pow(_priceDecimals + assetDecimals),
      rounding,
    );
  }

  /// Decimals of a quote's price kept for a conversion.
  static const int _priceDecimals = 8;

  static final BigInt _ten = BigInt.from(10);

  static final Map<MoneyLocale, RegExp> _grammars = {
    for (final locale in MoneyLocale.values) locale: _grammarOf(locale),
  };

  static RegExp _grammarOf(MoneyLocale locale) {
    final point = RegExp.escape(locale.decimalSeparator);
    final group = locale.groupSeparator;
    final whole = group == null
        ? '[0-9]+'
        : '[0-9]+|[1-9][0-9]{0,2}(?:${RegExp.escape(group)}[0-9]{3})+';
    return RegExp('^($whole)(?:$point([0-9]+))?\$');
  }

  /// [price] times 10^[_priceDecimals], as an integer.
  static BigInt _scaledPrice(double price) {
    // toStringAsFixed writes an exponent from 1e21 on.
    if (!price.isFinite || price <= 0 || price >= 1e21) {
      throw ArgumentError.value(price, 'quote.price', 'not a usable price');
    }
    final fixed = price.toStringAsFixed(_priceDecimals);
    final scaled = BigInt.parse(fixed.replaceFirst('.', ''));
    if (scaled == BigInt.zero) {
      throw ArgumentError.value(price, 'quote.price', 'below 10^-8');
    }
    return scaled;
  }

  /// [n] / [d] for `n >= 0` and `d > 0`, rounded with [rounding].
  static BigInt _divide(BigInt n, BigInt d, RoundingMode rounding) {
    final quotient = n ~/ d;
    final remainder = n.remainder(d);
    if (remainder == BigInt.zero) return quotient;
    final up = switch (rounding) {
      RoundingMode.down => false,
      RoundingMode.up => true,
      RoundingMode.halfUp => remainder * BigInt.two >= d,
    };
    return up ? quotient + BigInt.one : quotient;
  }

  static String _group(String digits, String? separator) {
    if (separator == null || digits.length <= 3) return digits;
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(separator);
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }
}
