import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/formatters/decimal_amount_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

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
      expect(edit(formatter, '', '1.000'), '1,000');
    });

    test('keeps the text as it was for an edit that does not fit', () {
      for (final text in [
        '1,123456789', // a ninth decimal
        '1,1,2',
        '1.000,50', // grouped
        '1,000.5',
        '-1',
        '+1',
        '1e5',
        '1a',
        ' 1',
        '1 0',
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
  });
}
