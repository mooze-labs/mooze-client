import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/formatters/cents_amount_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';

void main() {
  TextEditingValue value(String text) => TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  final ptBr = CentsAmountInputFormatter(locale: MoneyLocale.ptBr);
  final en = CentsAmountInputFormatter(locale: MoneyLocale.en);

  /// The text after each key of [keys], typed one at a time at the end.
  List<String> typeKeys(
    CentsAmountInputFormatter formatter,
    String keys, {
    String from = '',
  }) {
    final texts = <String>[];
    var current = value(from);
    for (final key in keys.split('')) {
      current = formatter.formatEditUpdate(current, value(current.text + key));
      texts.add(current.text);
    }
    return texts;
  }

  /// The text after a paste of [pasted] over the whole of [before].
  String paste(
    CentsAmountInputFormatter formatter,
    String before,
    String pasted,
  ) => formatter.formatEditUpdate(value(before), value(pasted)).text;

  group('typed digits fill the cents from the right', () {
    test('in pt-BR and Spanish, grouped by dots with the decimal comma', () {
      for (final formatter in [
        ptBr,
        CentsAmountInputFormatter(locale: MoneyLocale.of('es_ES')),
      ]) {
        expect(typeKeys(formatter, '9'), ['0,09']);
        expect(typeKeys(formatter, '950'), ['0,09', '0,95', '9,50']);
        expect(typeKeys(formatter, '123456').last, '1.234,56');
        expect(typeKeys(formatter, '100000000').last, '1.000.000,00');
      }
    });

    test('in English, grouped by commas with the decimal point', () {
      expect(typeKeys(en, '950'), ['0.09', '0.95', '9.50']);
      expect(typeKeys(en, '123456').last, '1,234.56');
    });

    test('what the field shows reads back as the digits typed, in cents', () {
      for (final keys in [
        '1',
        '29',
        '1050',
        '6435',
        '123456',
        '999999999999',
      ]) {
        for (final (formatter, locale) in [
          (ptBr, MoneyLocale.ptBr),
          (en, MoneyLocale.en),
        ]) {
          expect(
            MoneyParser.parseUnits(
              typeKeys(formatter, keys).last,
              decimals: 2,
              locale: locale,
            ),
            BigInt.parse(keys),
            reason: '$keys ${locale.name}',
          );
        }
      }
    });

    test('a leading zero leaves the field empty', () {
      expect(typeKeys(ptBr, '00'), ['', '']);
      expect(typeKeys(ptBr, '009'), ['', '', '0,09']);
    });

    test('a separator, a letter or a sign typed changes nothing', () {
      for (final key in [',', '.', 'a', '-', '+', ' ', 'e']) {
        expect(typeKeys(ptBr, key, from: '9,50'), ['9,50'], reason: key);
        expect(typeKeys(en, key, from: '9.50'), ['9.50'], reason: key);
      }
      // No half-typed amount: the comma before the 5 changes nothing.
      expect(typeKeys(ptBr, '10,5'), ['0,01', '0,10', '0,10', '1,05']);
    });

    test('backspace takes the last digit off, and zero empties the field', () {
      String backspace(String text) => ptBr
          .formatEditUpdate(
            value(text),
            value(text.substring(0, text.length - 1)),
          )
          .text;
      expect(backspace('1.234,56'), '123,45');
      expect(backspace('9,50'), '0,95');
      expect(backspace('0,09'), '');
      // Select all and delete.
      expect(ptBr.formatEditUpdate(value('9,50'), value('')).text, '');
    });

    test('at most 12 digits: a 13th is refused', () {
      final most = typeKeys(ptBr, '999999999999').last;
      expect(most, '9.999.999.999,99');
      expect(typeKeys(ptBr, '9', from: most), [most]);
      // As base units of an 8-decimal asset, it still reads.
      expect(
        MoneyParser.parseUnits(most, decimals: 8, locale: MoneyLocale.ptBr),
        BigInt.parse('999999999999000000'),
      );
    });

    test('a digit typed in the middle counts, and the caret goes to the '
        'end', () {
      final out = ptBr.formatEditUpdate(
        const TextEditingValue(
          text: '9,50',
          selection: TextSelection.collapsed(offset: 1),
        ),
        const TextEditingValue(
          text: '91,50',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      expect(out.text, '91,50');
      expect(out.selection, const TextSelection.collapsed(offset: 5));
    });
  });

  group('a paste is a whole amount, read the app language way', () {
    test('in pt-BR, with or without the dot groups', () {
      const cases = {
        '1.000,50': '1.000,50',
        '1000,50': '1.000,50',
        '1000,5': '1.000,50',
        '9,5': '9,50',
        '950': '950,00',
        '1.000': '1.000,00',
        '1.234.567,89': '1.234.567,89',
        '0,00': '',
      };
      for (final MapEntry(key: pasted, value: shown) in cases.entries) {
        expect(paste(ptBr, '7,00', pasted), shown, reason: pasted);
      }
    });

    test('in English, with or without the comma groups', () {
      const cases = {
        '1,000.50': '1,000.50',
        '1000.5': '1,000.50',
        '1,000': '1,000.00',
        '10.5': '10.50',
      };
      for (final MapEntry(key: pasted, value: shown) in cases.entries) {
        expect(paste(en, '7.00', pasted), shown, reason: pasted);
      }
    });

    test('badly grouped text, a third decimal, or anything that is not an '
        'amount in the language keeps the field as it was', () {
      const refused = [
        (
          MoneyLocale.ptBr,
          '7,00',
          [
            '1.00,5',
            '1.0000,5',
            '1,000.50', // the English way
            '10.50', // a decimal point is not Portuguese
            '1,555',
            '1.000,',
            ',5',
            '10.000.000.000,00', // 11 whole digits
            r'R$ 1,00', // no mark for this field
            '-1,00',
            '1e5',
          ],
        ),
        (
          MoneyLocale.en,
          '7.00',
          [
            '1,0000.5',
            '1,00.5',
            '1.000,50', // the Portuguese way
            '10,50',
            r'$1.00',
          ],
        ),
      ];
      for (final (locale, before, texts) in refused) {
        final formatter = CentsAmountInputFormatter(locale: locale);
        for (final text in texts) {
          expect(paste(formatter, before, text), before, reason: text);
        }
      }
    });

    test('spaces, and the marks of the asset, go', () {
      final depix = CentsAmountInputFormatter(
        locale: MoneyLocale.ptBr,
        marks: AmountMarks.depix,
      );
      expect(paste(depix, '7,00', 'R\$\u00A01.234,56'), '1.234,56');
      expect(paste(depix, '7,00', '1.234,56 DEPIX'), '1.234,56');
      expect(paste(ptBr, '7,00', ' 1,00 '), '1,00');
      final usdt = CentsAmountInputFormatter(
        locale: MoneyLocale.en,
        marks: AmountMarks.usdt,
      );
      expect(paste(usdt, '7.00', '\$1,234.56'), '1,234.56');
      expect(paste(usdt, '7.00', '10 USDT'), '10.00');
      // Reais are not dollars.
      expect(paste(usdt, '7.00', 'R\$ 10.00'), '7.00');
    });

    test('the caret goes after the amount', () {
      final out = ptBr.formatEditUpdate(value(''), value('1.000,5'));
      expect(out.text, '1.000,50');
      expect(out.selection, const TextSelection.collapsed(offset: 8));
    });
  });
}
