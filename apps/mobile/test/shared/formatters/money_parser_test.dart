import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/btc_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/fiat_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/sats_input_formatter.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';

const _pt = MoneyLocale.ptBr;
const _en = MoneyLocale.en;
const _plain = MoneyLocale.plain;

/// 21 million coins of 10^8 base units.
final _maxSupply = BigInt.from(2100000000000000);

BigInt _parse(String text, MoneyLocale locale, {int decimals = 8}) =>
    MoneyParser.parseUnits(text, decimals: decimals, locale: locale);

String _format(BigInt units, MoneyLocale locale, {int decimals = 8}) =>
    MoneyParser.formatUnits(units, decimals: decimals, locale: locale);

Matcher _rejects(MoneyParseError error) =>
    throwsA(isA<MoneyFormatException>().having((e) => e.error, 'error', error));

PriceQuote _quote(double price) => PriceQuote(
  asset: Asset.btc,
  currency: Currency.brl,
  price: price,
  fetchedAt: DateTime.utc(2026, 11, 23),
);

BigInt _toUnits(int cents, double price, {RoundingMode? rounding}) =>
    MoneyParser.fiatToBaseUnits(
      fiatMinor: BigInt.from(cents),
      quote: _quote(price),
      assetDecimals: 8,
      rounding: rounding ?? RoundingMode.halfUp,
    );

BigInt _toCents(BigInt units, double price, {RoundingMode? rounding}) =>
    MoneyParser.baseUnitsToFiatMinor(
      units: units,
      quote: _quote(price),
      assetDecimals: 8,
      rounding: rounding ?? RoundingMode.halfUp,
    );

/// An amount from 0 to [max]: half uniform, half with a uniform number of
/// digits, so small amounts are drawn as often as large ones.
BigInt _randomUnits(Random random, BigInt max) {
  if (random.nextBool()) {
    final wide =
        (BigInt.from(random.nextInt(1 << 32)) << 32) |
        BigInt.from(random.nextInt(1 << 32));
    return wide % (max + BigInt.one);
  }
  final length = 1 + random.nextInt(max.toString().length);
  final value = BigInt.parse(
    List.generate(length, (_) => random.nextInt(10)).join(),
  );
  return value > max ? value % (max + BigInt.one) : value;
}

/// The text a formatter writes after the user typed [digits], one key at a
/// time.
String _typed(TextInputFormatter formatter, String digits) {
  var value = TextEditingValue.empty;
  for (var i = 0; i < digits.length; i++) {
    value = formatter.formatEditUpdate(
      value,
      TextEditingValue(text: value.text + digits[i]),
    );
  }
  return value.text;
}

/// [text] with no group separator, no leading zero in the integer part and
/// no trailing zero in the fraction: what an accepted text must mean.
String _canonical(String text, MoneyLocale locale) {
  final group = locale.groupSeparator;
  final ungrouped = group == null ? text : text.replaceAll(group, '');
  final parts = ungrouped.split(locale.decimalSeparator);
  final whole = parts[0].replaceFirst(RegExp('^0+'), '');
  final fraction = parts.length > 1
      ? parts[1].replaceFirst(RegExp(r'0+$'), '')
      : '';
  final integer = whole.isEmpty ? '0' : whole;
  return fraction.isEmpty
      ? integer
      : '$integer${locale.decimalSeparator}$fraction';
}

void main() {
  group('parseUnits', () {
    final cases = <(String, MoneyLocale, int, int)>[
      // text, locale, decimals, base units
      ('0,29', _pt, 8, 29000000),
      ('1,15', _pt, 8, 115000000),
      ('2,01', _pt, 8, 201000000),
      ('64,35', _pt, 8, 6435000000),
      ('20,06', _pt, 8, 2006000000),
      ('10,50', _pt, 8, 1050000000),
      ('10,5', _pt, 8, 1050000000),
      ('1.000', _pt, 8, 100000000000),
      ('1.000,50', _pt, 8, 100050000000),
      ('1000,50', _pt, 8, 100050000000),
      ('1.234.567,89', _pt, 8, 123456789000000),
      ('21.000.000', _pt, 8, 2100000000000000),
      ('0,00000001', _pt, 8, 1),
      ('0', _pt, 8, 0),
      ('007', _pt, 8, 700000000),
      ('1,000.50', _en, 8, 100050000000),
      ('1.000', _en, 8, 100000000),
      ('0.29', _en, 8, 29000000),
      ('64.35', _en, 8, 6435000000),
      ('1,234,567.89', _en, 8, 123456789000000),
      ('0.29', _plain, 8, 29000000),
      ('10.5', _plain, 8, 1050000000),
      ('21000000.00000000', _plain, 8, 2100000000000000),
      // The sats field groups with dots; the swap BTC field with commas.
      ('1.234.567', _pt, 0, 1234567),
      ('1,253,048', _en, 0, 1253048),
      ('64,35', _pt, 2, 6435),
    ];
    for (final (text, locale, decimals, units) in cases) {
      test('"$text" (${locale.name}, $decimals decimals) is $units', () {
        expect(_parse(text, locale, decimals: decimals), BigInt.from(units));
        expect(
          MoneyParser.tryParseUnits(text, decimals: decimals, locale: locale),
          BigInt.from(units),
        );
      });
    }

    final invalid = <(String, MoneyLocale, int, MoneyParseError)>[
      ('', _pt, 8, MoneyParseError.empty),
      (' ', _pt, 8, MoneyParseError.malformed),
      (' 1', _pt, 8, MoneyParseError.malformed),
      ('1 ', _pt, 8, MoneyParseError.malformed),
      ('1\n', _pt, 8, MoneyParseError.malformed),
      ('-1', _pt, 8, MoneyParseError.malformed),
      ('+1', _en, 8, MoneyParseError.malformed),
      ('1e8', _en, 8, MoneyParseError.malformed),
      ('1E-3', _plain, 8, MoneyParseError.malformed),
      ('NaN', _en, 8, MoneyParseError.malformed),
      ('Infinity', _en, 8, MoneyParseError.malformed),
      ('0x10', _plain, 8, MoneyParseError.malformed),
      ('abc', _pt, 8, MoneyParseError.malformed),
      ('R\$ 10,00', _pt, 8, MoneyParseError.malformed),
      ('10,00 BRL', _pt, 8, MoneyParseError.malformed),
      ('١٢', _pt, 8, MoneyParseError.malformed),
      ('１２', _pt, 8, MoneyParseError.malformed),
      (',', _pt, 8, MoneyParseError.malformed),
      ('.', _en, 8, MoneyParseError.malformed),
      // A field holding a half-typed amount has no amount yet.
      (',5', _pt, 8, MoneyParseError.malformed),
      ('5,', _pt, 8, MoneyParseError.malformed),
      ('.5', _plain, 8, MoneyParseError.malformed),
      ('5.', _plain, 8, MoneyParseError.malformed),
      ('1,2,3', _pt, 8, MoneyParseError.malformed),
      ('1..000', _pt, 8, MoneyParseError.malformed),
      // A decimal point typed in pt-BR is not a thousands separator.
      ('1.5', _pt, 8, MoneyParseError.malformed),
      ('10.50', _pt, 8, MoneyParseError.malformed),
      ('0.29', _pt, 8, MoneyParseError.malformed),
      ('0.500', _pt, 8, MoneyParseError.malformed),
      ('1,5', _en, 8, MoneyParseError.malformed),
      ('0,500', _en, 8, MoneyParseError.malformed),
      ('1.00', _pt, 8, MoneyParseError.malformed),
      ('1.0000', _pt, 8, MoneyParseError.malformed),
      ('1.000.00', _pt, 8, MoneyParseError.malformed),
      ('1000.000', _pt, 8, MoneyParseError.malformed),
      ('.100', _pt, 8, MoneyParseError.malformed),
      ('1.000.', _pt, 8, MoneyParseError.malformed),
      ('1 000', _pt, 8, MoneyParseError.malformed),
      ('1.000,50', _en, 8, MoneyParseError.malformed),
      ('1,000.50', _pt, 8, MoneyParseError.malformed),
      ('1,000', _plain, 8, MoneyParseError.malformed),
      ('0,5', _plain, 8, MoneyParseError.malformed),
      ('1.000,50', _plain, 8, MoneyParseError.malformed),
      ('0,000000001', _pt, 8, MoneyParseError.tooManyDecimals),
      ('0.123456789', _plain, 8, MoneyParseError.tooManyDecimals),
      ('0,290000000', _pt, 8, MoneyParseError.tooManyDecimals),
      ('10,505', _pt, 2, MoneyParseError.tooManyDecimals),
      ('1,0', _pt, 0, MoneyParseError.tooManyDecimals),
      ('9223372036854775808', _plain, 0, MoneyParseError.tooLarge),
      ('92233720368.54775808', _plain, 8, MoneyParseError.tooLarge),
      ('92.233.720.368,54775808', _pt, 8, MoneyParseError.tooLarge),
    ];
    for (final (text, locale, decimals, error) in invalid) {
      test('"$text" (${locale.name}, $decimals decimals) is ${error.name}', () {
        expect(() => _parse(text, locale, decimals: decimals), _rejects(error));
        expect(
          MoneyParser.tryParseUnits(text, decimals: decimals, locale: locale),
          isNull,
        );
      });
    }

    test('the largest amount fits an int exactly', () {
      final max = _parse('9223372036854775807', _plain, decimals: 0);
      expect(max, MoneyParser.maxUnits);
      expect(max.toInt(), 9223372036854775807);
      expect(_parse('92233720368.54775807', _plain), MoneyParser.maxUnits);
    });

    test('negative decimals are a programming error', () {
      expect(() => _parse('1', _pt, decimals: -1), throwsRangeError);
    });
  });

  group('parseCents', () {
    final cases = <(String, MoneyLocale, int)>[
      ('0,01', _pt, 1),
      ('0,29', _pt, 29),
      ('64,35', _pt, 6435),
      ('20,06', _pt, 2006),
      ('10,50', _pt, 1050),
      ('10,5', _pt, 1050),
      ('10', _pt, 1000),
      ('1.000', _pt, 100000),
      ('1.000,50', _pt, 100050),
      ('5.000,00', _pt, 500000),
      ('1,000.50', _en, 100050),
      ('1.00', _en, 100),
      ('64.35', _plain, 6435),
    ];
    for (final (text, locale, cents) in cases) {
      test('"$text" (${locale.name}) is $cents cents', () {
        expect(MoneyParser.parseCents(text, locale: locale), cents);
        expect(MoneyParser.tryParseCents(text, locale: locale), cents);
      });
    }

    test('rejects a third decimal and what is not an amount', () {
      expect(
        () => MoneyParser.parseCents('64,355', locale: _pt),
        _rejects(MoneyParseError.tooManyDecimals),
      );
      expect(
        () => MoneyParser.parseCents('64.35', locale: _pt),
        _rejects(MoneyParseError.malformed),
      );
      expect(MoneyParser.tryParseCents('', locale: _pt), isNull);
      expect(MoneyParser.tryParseCents('1,001', locale: _pt), isNull);
      // Three decimals in English, not one thousand.
      expect(MoneyParser.tryParseCents('1.000', locale: _en), isNull);
      expect(MoneyParser.tryParseCents('-1,00', locale: _pt), isNull);
    });
  });

  group('formatUnits', () {
    final cases = <(int, int, MoneyLocale, int, int?, RoundingMode, String)>[
      // units, decimals, locale, min and max fraction digits, rounding, text
      (29000000, 8, _pt, 0, null, RoundingMode.down, '0,29'),
      (100050000000, 8, _pt, 0, null, RoundingMode.down, '1.000,5'),
      (100050000000, 8, _en, 0, null, RoundingMode.down, '1,000.5'),
      (100050000000, 8, _plain, 0, null, RoundingMode.down, '1000.5'),
      // "10,50" typed goes into a payment URI as amount=10.5.
      (1050000000, 8, _plain, 0, null, RoundingMode.down, '10.5'),
      (0, 8, _pt, 0, null, RoundingMode.down, '0'),
      (0, 8, _pt, 2, null, RoundingMode.down, '0,00'),
      (1, 8, _pt, 0, null, RoundingMode.down, '0,00000001'),
      (100000000, 8, _pt, 2, null, RoundingMode.down, '1,00'),
      (29000000, 8, _plain, 8, null, RoundingMode.down, '0.29000000'),
      (2100000000000000, 8, _en, 0, null, RoundingMode.down, '21,000,000'),
      (123, 0, _pt, 0, null, RoundingMode.down, '123'),
      (1234, 0, _pt, 0, null, RoundingMode.down, '1.234'),
      (123456789, 0, _pt, 0, null, RoundingMode.down, '123.456.789'),
      (123456789, 0, _plain, 0, null, RoundingMode.down, '123456789'),
      // MAX of 10.999 USDt shows what the balance covers.
      (1099900000, 8, _en, 2, 2, RoundingMode.down, '10.99'),
      (1099900000, 8, _en, 2, 2, RoundingMode.halfUp, '11.00'),
      (1099900000, 8, _en, 2, 2, RoundingMode.up, '11.00'),
      (1099000000, 8, _en, 2, 2, RoundingMode.up, '10.99'),
      (1099500000, 8, _en, 2, 2, RoundingMode.halfUp, '11.00'),
      (1099499999, 8, _en, 2, 2, RoundingMode.halfUp, '10.99'),
      (1099000001, 8, _en, 2, 2, RoundingMode.up, '11.00'),
      (1099000001, 8, _en, 0, 2, RoundingMode.down, '10.99'),
      (1000000001, 8, _en, 0, 2, RoundingMode.down, '10'),
      (99999999, 8, _pt, 0, 0, RoundingMode.down, '0'),
      (99999999, 8, _pt, 0, 0, RoundingMode.halfUp, '1'),
      (99999999999, 8, _pt, 0, 0, RoundingMode.halfUp, '1.000'),
    ];
    for (final (units, decimals, locale, min, max, rounding, text) in cases) {
      test('$units (${locale.name}, $min..${max ?? decimals} digits, '
          '${rounding.name}) is "$text"', () {
        expect(
          MoneyParser.formatUnits(
            BigInt.from(units),
            decimals: decimals,
            locale: locale,
            minFractionDigits: min,
            maxFractionDigits: max,
            rounding: rounding,
          ),
          text,
        );
      });
    }

    test('formatCents writes both decimals', () {
      expect(MoneyParser.formatCents(0, locale: _pt), '0,00');
      expect(MoneyParser.formatCents(1, locale: _pt), '0,01');
      expect(MoneyParser.formatCents(6435, locale: _pt), '64,35');
      expect(MoneyParser.formatCents(100050, locale: _pt), '1.000,50');
      expect(MoneyParser.formatCents(123456789, locale: _pt), '1.234.567,89');
      expect(MoneyParser.formatCents(123456789, locale: _en), '1,234,567.89');
      expect(MoneyParser.formatCents(123456789, locale: _plain), '1234567.89');
    });

    test('rejects a negative amount and impossible digit counts', () {
      expect(() => _format(BigInt.from(-1), _pt), throwsArgumentError);
      expect(
        () => MoneyParser.formatCents(-1, locale: _pt),
        throwsArgumentError,
      );
      expect(() => _format(BigInt.one, _pt, decimals: -1), throwsRangeError);
      expect(
        () => MoneyParser.formatUnits(
          BigInt.one,
          decimals: 2,
          locale: _pt,
          maxFractionDigits: 3,
        ),
        throwsRangeError,
      );
      expect(
        () => MoneyParser.formatUnits(
          BigInt.one,
          decimals: 8,
          locale: _pt,
          minFractionDigits: 3,
          maxFractionDigits: 2,
        ),
        throwsRangeError,
      );
    });
  });

  group('round trips', () {
    test('every cents value from R\$0,01 to R\$5.000,00 (500,000 cases)', () {
      final wrong = <int>[];
      for (var cents = 1; cents <= 500000; cents++) {
        for (final locale in MoneyLocale.values) {
          final text = MoneyParser.formatCents(cents, locale: locale);
          if (MoneyParser.parseCents(text, locale: locale) != cents) {
            wrong.add(cents);
          }
        }
      }
      expect(wrong, isEmpty);
    });

    test('reads what FiatInputFormatter writes, from R\$0,01 to '
        'R\$5.000,00', () {
      final formatter = FiatInputFormatter();
      final wrong = <String>[];
      for (var cents = 1; cents <= 500000; cents++) {
        final text = _typed(formatter, '$cents');
        if (MoneyParser.parseCents(text, locale: _pt) != cents ||
            MoneyParser.formatCents(cents, locale: _pt) != text) {
          wrong.add(text);
        }
      }
      expect(wrong, isEmpty);
    });

    test('reads what FiatInputFormatter writes, up to its 16 digits', () {
      final formatter = FiatInputFormatter();
      final random = Random(1);
      final max = BigInt.parse('9' * 16);
      for (var i = 0; i < 20000; i++) {
        final cents = _randomUnits(random, max);
        final text = _typed(formatter, '$cents');
        expect(MoneyParser.parseCents(text, locale: _pt), cents.toInt());
        expect(MoneyParser.formatCents(cents.toInt(), locale: _pt), text);
      }
    });

    test('parse(format(x)) == x for random amounts up to 2.1e15 base '
        'units', () {
      final random = Random(20261123);
      final amounts = [
        BigInt.zero,
        BigInt.one,
        _maxSupply,
        for (var e = 0; e <= 15; e++) BigInt.from(10).pow(e),
        for (var e = 1; e <= 15; e++) BigInt.from(10).pow(e) - BigInt.one,
        for (var i = 0; i < 20000; i++) _randomUnits(random, _maxSupply),
      ];
      for (final units in amounts) {
        for (final locale in MoneyLocale.values) {
          for (final decimals in const [0, 2, 8]) {
            final text = _format(units, locale, decimals: decimals);
            expect(
              _parse(text, locale, decimals: decimals),
              units,
              reason: text,
            );
            final padded = MoneyParser.formatUnits(
              units,
              decimals: decimals,
              locale: locale,
              minFractionDigits: decimals,
            );
            expect(_parse(padded, locale, decimals: decimals), units);
            final group = locale.groupSeparator;
            if (group != null) {
              final ungrouped = text.replaceAll(group, '');
              expect(_parse(ungrouped, locale, decimals: decimals), units);
            }
          }
        }
      }
    });

    test('reads what BtcInputFormatter writes, for the first 100,000 base '
        'units', () {
      final formatter = BtcInputFormatter();
      final wrong = <String>[];
      for (var units = 0; units < 100000; units++) {
        final text = _typed(formatter, '$units');
        final exact = BigInt.from(units);
        if (_parse(text, _plain) != exact ||
            MoneyParser.formatUnits(
                  exact,
                  decimals: 8,
                  locale: _plain,
                  minFractionDigits: 8,
                ) !=
                text) {
          wrong.add(text);
        }
      }
      expect(wrong, isEmpty);
    });

    test('reads what BtcInputFormatter writes, up to its 16 digits', () {
      final formatter = BtcInputFormatter();
      final random = Random(2);
      final max = BigInt.parse('9' * 16);
      for (var i = 0; i < 20000; i++) {
        final units = _randomUnits(random, max);
        expect(_parse(_typed(formatter, '$units'), _plain), units);
      }
    });

    test('reads what SatsInputFormatter writes', () {
      final formatter = SatsInputFormatter();
      final random = Random(3);
      final max = BigInt.parse('9' * 16);
      for (var i = 0; i < 20000; i++) {
        final sats = _randomUnits(random, max);
        final text = _typed(formatter, '$sats');
        expect(_parse(text, _pt, decimals: 0), sats, reason: text);
        expect(_format(sats, _pt, decimals: 0), text);
      }
    });

    test('an accepted text means its own digits', () {
      final random = Random(4);
      const alphabet = '0123456789.,';
      for (final locale in MoneyLocale.values) {
        var accepted = 0;
        for (var i = 0; i < 50000; i++) {
          final length = 1 + random.nextInt(12);
          final text = List.generate(
            length,
            (_) => alphabet[random.nextInt(alphabet.length)],
          ).join();
          final units = MoneyParser.tryParseUnits(
            text,
            decimals: 8,
            locale: locale,
          );
          if (units == null) continue;
          accepted++;
          final group = locale.groupSeparator;
          final back = _format(units, locale);
          expect(
            group == null ? back : back.replaceAll(group, ''),
            _canonical(text, locale),
            reason: text,
          );
        }
        expect(accepted, greaterThan(1000), reason: locale.name);
      }
    });
  });

  group('payment URI amounts', () {
    test('plain reads what parseDecimalAmount reads, and caps the size', () {
      final random = Random(5);
      const alphabet = '0123456789.,-+e ';
      final texts = [
        '0.001',
        '1',
        '0.00000001',
        '12.5',
        '0.29',
        '21000000.00000000',
        '0',
        '007',
        '0.123456789',
        '1e-3',
        '-1',
        '0,5',
        '',
        '.5',
        '5.',
        ' 1',
        '1.2.3',
        for (var i = 0; i < 50000; i++)
          List.generate(
            random.nextInt(14),
            (_) => alphabet[random.nextInt(alphabet.length)],
          ).join(),
      ];
      for (final text in texts) {
        final expected = parseDecimalAmount(text);
        expect(
          MoneyParser.tryParseUnits(text, decimals: 8, locale: _plain),
          expected != null && expected <= MoneyParser.maxUnits
              ? expected
              : null,
          reason: text,
        );
      }
    });
  });

  group('fiatToBaseUnits', () {
    test('DePix R\$64,35 at 1.0 is 6,435,000,000 base units', () {
      expect(_toUnits(6435, 1.0), BigInt.from(6435000000));
    });

    test('every cents value of DePix from R\$0,01 to R\$5.000,00 at 1.0', () {
      final wrong = <int>[];
      for (var cents = 1; cents <= 500000; cents++) {
        if (_toUnits(cents, 1.0) != BigInt.from(cents * 1000000)) {
          wrong.add(cents);
        }
      }
      expect(wrong, isEmpty);
    });

    final cases = <(int, double, RoundingMode, int)>[
      // cents, price per coin, rounding, base units
      (10000, 500000.0, RoundingMode.halfUp, 20000),
      (1, 500000.0, RoundingMode.halfUp, 2),
      (0, 500000.0, RoundingMode.halfUp, 0),
      (100, 3.0, RoundingMode.halfUp, 33333333),
      (100, 3.0, RoundingMode.down, 33333333),
      (100, 3.0, RoundingMode.up, 33333334),
      (200, 3.0, RoundingMode.halfUp, 66666667),
      (200, 3.0, RoundingMode.down, 66666666),
      (200, 3.0, RoundingMode.up, 66666667),
      // Exactly half a base unit.
      (1, 400000.0, RoundingMode.halfUp, 3),
      (1, 400000.0, RoundingMode.down, 2),
      (1, 400000.0, RoundingMode.up, 3),
      // The price counts to 8 decimals: 5.123456789 is 5.12345679.
      (100, 5.123456789, RoundingMode.down, 19518072),
      (100, 5.12345679, RoundingMode.down, 19518072),
      // The smallest usable price.
      (1, 0.00000001, RoundingMode.halfUp, 100000000000000),
    ];
    for (final (cents, price, rounding, units) in cases) {
      test('$cents cents at $price, ${rounding.name}, is $units', () {
        expect(_toUnits(cents, price, rounding: rounding), BigInt.from(units));
      });
    }

    test('half-up is the default', () {
      expect(
        MoneyParser.fiatToBaseUnits(
          fiatMinor: BigInt.one,
          quote: _quote(400000.0),
          assetDecimals: 8,
        ),
        BigInt.from(3),
      );
    });

    test('rejects a negative amount and an unusable price', () {
      expect(() => _toUnits(-1, 1.0), throwsArgumentError);
      for (final price in [
        0.0,
        -1.0,
        double.nan,
        double.infinity,
        1e21,
        0.000000001,
      ]) {
        expect(
          () => _toUnits(100, price),
          throwsArgumentError,
          reason: '$price',
        );
        expect(
          () => _toCents(BigInt.one, price),
          throwsArgumentError,
          reason: '$price',
        );
      }
      expect(
        () => MoneyParser.fiatToBaseUnits(
          fiatMinor: BigInt.one,
          quote: _quote(1.0),
          assetDecimals: -1,
        ),
        throwsRangeError,
      );
    });
  });

  group('baseUnitsToFiatMinor', () {
    final cases = <(int, double, RoundingMode, int)>[
      // base units, price per coin, rounding, cents
      (20000, 500000.0, RoundingMode.halfUp, 10000),
      (6435000000, 1.0, RoundingMode.halfUp, 6435),
      (0, 500000.0, RoundingMode.halfUp, 0),
      // Half a cent.
      (1, 500000.0, RoundingMode.halfUp, 1),
      (1, 500000.0, RoundingMode.down, 0),
      (1, 500000.0, RoundingMode.up, 1),
      (3, 500000.0, RoundingMode.halfUp, 2),
      (100000000, 512345.67, RoundingMode.halfUp, 51234567),
    ];
    for (final (units, price, rounding, cents) in cases) {
      test('$units at $price, ${rounding.name}, is $cents cents', () {
        expect(
          _toCents(BigInt.from(units), price, rounding: rounding),
          BigInt.from(cents),
        );
      });
    }

    test('rejects a negative amount', () {
      expect(() => _toCents(BigInt.from(-1), 1.0), throwsArgumentError);
      expect(
        () => MoneyParser.baseUnitsToFiatMinor(
          units: BigInt.one,
          quote: _quote(1.0),
          assetDecimals: -1,
        ),
        throwsRangeError,
      );
    });

    test('cents to base units and back keep the cents, every cents value '
        'from R\$0,01 to R\$5.000,00 at three prices', () {
      final wrong = <String>[];
      for (final price in const [1.0, 5.4321, 512345.67]) {
        for (var cents = 1; cents <= 500000; cents++) {
          final back = _toCents(_toUnits(cents, price), price);
          if (back != BigInt.from(cents)) wrong.add('$cents at $price');
        }
      }
      expect(wrong, isEmpty);
    });

    test('cents to base units and back keep the cents while a cent buys '
        'a base unit', () {
      final random = Random(6);
      for (var i = 0; i < 20000; i++) {
        // From 10^-2 to 10^6 per coin: a cent buys 10^8 to 1 base units.
        final price = pow(10, random.nextDouble() * 8 - 2).toDouble();
        final cents = _randomUnits(random, BigInt.from(10).pow(14)).toInt();
        expect(
          _toCents(_toUnits(cents, price), price),
          BigInt.from(cents),
          reason: '$cents at $price',
        );
      }
    });
  });

  group('MoneyLocale', () {
    test('of an app locale', () {
      expect(MoneyLocale.of('pt_BR'), _pt);
      expect(MoneyLocale.of('pt-BR'), _pt);
      expect(MoneyLocale.of('pt'), _pt);
      expect(MoneyLocale.of('es_ES'), _pt);
      expect(MoneyLocale.of('es'), _pt);
      expect(MoneyLocale.of('en_US'), _en);
      expect(MoneyLocale.of('EN'), _en);
      expect(MoneyLocale.of('fr_FR'), _en);
      expect(MoneyLocale.of(''), _en);
    });

    test('separators', () {
      expect((_pt.decimalSeparator, _pt.groupSeparator), (',', '.'));
      expect((_en.decimalSeparator, _en.groupSeparator), ('.', ','));
      expect((_plain.decimalSeparator, _plain.groupSeparator), ('.', null));
    });
  });

  test('every asset has 8 decimals, and cents 2', () {
    for (final asset in Asset.values) {
      expect(MoneyParser.decimalsOf(asset), 8, reason: asset.name);
    }
    expect(MoneyParser.centsDecimals, 2);
  });
}
