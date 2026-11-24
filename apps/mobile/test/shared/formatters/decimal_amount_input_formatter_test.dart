import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/formatters/decimal_amount_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';

void main() {
  TextEditingValue value(String text) => TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  /// The text after [typed] replaces [before].
  String edit(
    DecimalAmountInputFormatter formatter,
    String before,
    String typed,
  ) => formatter.formatEditUpdate(value(before), value(typed)).text;

  group('pt-BR, 8 decimals', () {
    final formatter = DecimalAmountInputFormatter(
      locale: MoneyLocale.ptBr,
      decimals: 8,
    );

    test('keeps digits and the decimal comma', () {
      for (final text in ['', '0', '10', '10,', '10,5', '10,50', ',5']) {
        expect(edit(formatter, '', text), text);
      }
      expect(edit(formatter, '', '1,12345678'), '1,12345678');
    });

    test('a dot typed is the decimal comma', () {
      expect(edit(formatter, '10', '10.'), '10,');
      expect(edit(formatter, '', '10.50'), '10,50');
      // Never a thousands group: what the field shows is what is read.
      var typed = '';
      for (final key in '1.000'.split('')) {
        typed = edit(formatter, typed, typed + key);
      }
      expect(typed, '1,000');
    });

    test('keeps the text as it was for an edit that does not fit', () {
      for (final text in [
        '1,123456789', // a ninth decimal
        '1,1,2',
        '1,000.5', // grouped the English way
        '1.00,5', // badly grouped
        '-1',
        '+1',
        '1e5',
        '1a',
        '١',
      ]) {
        expect(edit(formatter, '7,5', text), '7,5', reason: text);
      }
    });

    test('at most 10 whole digits, so 18 digits in all fit a parse', () {
      expect(edit(formatter, '', '9999999999'), '9999999999');
      expect(edit(formatter, '9999999999', '99999999999'), '9999999999');
      final most = edit(formatter, '', '9999999999,99999999');
      expect(most, '9999999999,99999999');
      expect(
        MoneyParser.parseUnits(most, decimals: 8, locale: MoneyLocale.ptBr),
        BigInt.parse('999999999999999999'),
      );
    });

    test('keeps the selection of the edit', () {
      final out = formatter.formatEditUpdate(
        value('15'),
        const TextEditingValue(
          text: '1.5',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      expect(out.text, '1,5');
      expect(out.selection, const TextSelection.collapsed(offset: 2));
    });

    test('everything it keeps parses, or is half-typed', () {
      for (final text in ['10,50', '0,29', '64,35', '1,000']) {
        final kept = edit(formatter, '', text);
        expect(
          MoneyParser.tryParseUnits(
            kept,
            decimals: 8,
            locale: MoneyLocale.ptBr,
          ),
          isNotNull,
          reason: kept,
        );
      }
    });
  });

  group('English, 8 decimals', () {
    final formatter = DecimalAmountInputFormatter(
      locale: MoneyLocale.en,
      decimals: 8,
    );

    test('a comma typed is the decimal point', () {
      expect(edit(formatter, '', '10,50'), '10.50');
      expect(edit(formatter, '', '10.50'), '10.50');
      expect(edit(formatter, '10.5', '10.5,'), '10.5');
    });
  });

  group('a pasted amount grouped by thousands', () {
    /// [pasted] read the [locale] way and as the field keeps it: the same
    /// base units either way.
    void expectKept(MoneyLocale locale, String pasted, String kept) {
      final formatter = DecimalAmountInputFormatter(
        locale: locale,
        decimals: 8,
      );
      expect(edit(formatter, '7', pasted), kept, reason: pasted);
      expect(
        MoneyParser.parseUnits(kept, decimals: 8, locale: locale),
        MoneyParser.parseUnits(pasted, decimals: 8, locale: locale),
        reason: pasted,
      );
    }

    test('pt-BR and Spanish read dot groups and the decimal comma, and the '
        'field drops the groups, as typed', () {
      for (final locale in [MoneyLocale.ptBr, MoneyLocale.of('es_ES')]) {
        expectKept(locale, '1.000,50', '1000,50');
        expectKept(locale, '1.000.000', '1000000');
        expectKept(locale, '12.345,6789', '12345,6789');
        expectKept(locale, '1.234.567,12345678', '1234567,12345678');
        expectKept(locale, '9.999.999.999,99999999', '9999999999,99999999');
      }
    });

    test('English reads comma groups and the decimal point', () {
      expectKept(MoneyLocale.en, '1,000.50', '1000.50');
      expectKept(MoneyLocale.en, '1,000,000', '1000000');
      expectKept(MoneyLocale.en, '12,345.6789', '12345.6789');
    });

    test('a single separator before three digits groups thousands the '
        'language way: 1.000 in pt and es, 1,000 in English', () {
      for (final (locale, pasted) in [
        (MoneyLocale.ptBr, '1.000'),
        (MoneyLocale.of('es_ES'), '1.000'),
        (MoneyLocale.en, '1,000'),
      ]) {
        expectKept(locale, pasted, '1000');
        expect(
          MoneyParser.parseUnits('1000', decimals: 8, locale: locale),
          BigInt.from(100000000000),
        );
      }
      // The other separator is the decimal one: one.
      expectKept(MoneyLocale.ptBr, '1,000', '1,000');
      expectKept(MoneyLocale.en, '1.000', '1.000');
    });

    test('a paste the language does not read follows the rule for typing', () {
      final ptBr = DecimalAmountInputFormatter(
        locale: MoneyLocale.ptBr,
        decimals: 8,
      );
      expect(edit(ptBr, '7', '10.50'), '10,50');
      expect(edit(ptBr, '7', '0.500'), '0,500');
      final en = DecimalAmountInputFormatter(
        locale: MoneyLocale.en,
        decimals: 8,
      );
      expect(edit(en, '7', '10,50'), '10.50');
    });

    test('badly grouped text, or text that is not an amount in the '
        'language, keeps the field as it was', () {
      const refused = {
        MoneyLocale.ptBr: [
          '1.00,5',
          '1.0000,5',
          '0.000,5',
          '1.000.00',
          '1,000.50', // the English way
          '1.000,', // half-typed
          '1.000,123456789', // a ninth decimal
          '10.000.000.000', // 11 whole digits
          '1.000,5,0',
          r'R$ 1.000,50', // no mark for this field
          '-1.000,50',
        ],
        MoneyLocale.en: [
          '1,0000.5',
          '1,00.5',
          '1.000,50', // the Portuguese way
          '1,000.',
          '10,000,000,000',
          r'$1,000.50',
        ],
      };
      for (final MapEntry(key: locale, value: texts) in refused.entries) {
        final formatter = DecimalAmountInputFormatter(
          locale: locale,
          decimals: 8,
        );
        for (final text in texts) {
          expect(edit(formatter, '7', text), '7', reason: text);
        }
      }
    });

    test('spaces, and the marks of the asset, go', () {
      final depix = DecimalAmountInputFormatter(
        locale: MoneyLocale.ptBr,
        decimals: 8,
        marks: AmountMarks.depix,
      );
      expect(edit(depix, '7', 'R\$\u00A01.234,56'), '1234,56');
      expect(edit(depix, '7', ' 1.000 DEPIX'), '1000');
      expect(edit(depix, '7', 'US\$ 10'), '7');
      final plain = DecimalAmountInputFormatter(
        locale: MoneyLocale.ptBr,
        decimals: 8,
      );
      expect(edit(plain, '7', ' 1.000,50 '), '1000,50');
    });

    test('the caret stays after the pasted text, the groups taken out', () {
      final formatter = DecimalAmountInputFormatter(
        locale: MoneyLocale.ptBr,
        decimals: 8,
      );
      // `1.000,5` pasted before the `9` of the field.
      final out = formatter.formatEditUpdate(
        const TextEditingValue(
          text: '9',
          selection: TextSelection.collapsed(offset: 0),
        ),
        const TextEditingValue(
          text: '1.000,59',
          selection: TextSelection.collapsed(offset: 7),
        ),
      );
      expect(out.text, '1000,59');
      expect(out.selection, const TextSelection.collapsed(offset: 6));

      final whole = formatter.formatEditUpdate(value('7,5'), value('1.000,50'));
      expect(whole.text, '1000,50');
      expect(whole.selection, const TextSelection.collapsed(offset: 7));
    });

    test('a key typed into the field gives exactly what it gave before', () {
      for (final locale in [MoneyLocale.ptBr, MoneyLocale.en]) {
        final formatter = DecimalAmountInputFormatter(
          locale: locale,
          decimals: 8,
        );
        final point = locale.decimalSeparator;
        // The rule for typing: either separator is the decimal one, and an
        // edit that does not fit keeps the field as it was.
        final shape = RegExp(
          '^[0-9]{0,10}(?:${RegExp.escape(point)}[0-9]{0,8})?\$',
        );
        TextEditingValue typed(TextEditingValue old, TextEditingValue next) {
          final text = next.text.replaceAll(RegExp('[.,]'), point);
          return shape.hasMatch(text) ? next.copyWith(text: text) : old;
        }

        final fields = [
          '',
          '0',
          '7',
          '1000',
          '1000${point}5',
          '10$point',
          '${point}5',
          '1${point}12345678',
          '9999999999',
          '123456${point}78',
          '1000000',
        ];
        for (final field in fields) {
          for (var start = 0; start <= field.length; start++) {
            for (var end = start; end <= field.length; end++) {
              final old = TextEditingValue(
                text: field,
                selection: TextSelection(baseOffset: start, extentOffset: end),
              );
              final head = field.substring(0, start);
              final tail = field.substring(end);
              final edits = [
                for (final key in '0123456789.,a-'.split(''))
                  TextEditingValue(
                    text: '$head$key$tail',
                    selection: TextSelection.collapsed(offset: start + 1),
                  ),
                // Backspace.
                if (start < end)
                  TextEditingValue(
                    text: '$head$tail',
                    selection: TextSelection.collapsed(offset: start),
                  )
                else if (start > 0)
                  TextEditingValue(
                    text: '${field.substring(0, start - 1)}$tail',
                    selection: TextSelection.collapsed(offset: start - 1),
                  ),
              ];
              for (final next in edits) {
                expect(
                  formatter.formatEditUpdate(old, next),
                  typed(old, next),
                  reason: '${locale.name}: "$field" to "${next.text}"',
                );
              }
            }
          }
        }
      }
    });
  });

  test('with 2 decimals, a third is refused', () {
    final formatter = DecimalAmountInputFormatter(
      locale: MoneyLocale.ptBr,
      decimals: 2,
    );
    expect(edit(formatter, '', '64,35'), '64,35');
    expect(edit(formatter, '64,35', '64,351'), '64,35');
  });

  test('with no decimals, no separator', () {
    final formatter = DecimalAmountInputFormatter(
      locale: MoneyLocale.ptBr,
      decimals: 0,
    );
    expect(edit(formatter, '', '150'), '150');
    expect(edit(formatter, '150', '150,'), '150');
    // With no decimal to take, a separator pasted can only group.
    expect(edit(formatter, '', '1.000'), '1000');
    expect(edit(formatter, '', '1.000,5'), '');
  });
}
