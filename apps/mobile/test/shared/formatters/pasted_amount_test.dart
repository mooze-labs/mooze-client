import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/formatters/below_cent.dart';
import 'package:mooze_mobile/shared/formatters/btc_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/decimal_amount_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/fiat_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';
import 'package:mooze_mobile/shared/formatters/sats_input_formatter.dart';

void main() {
  group('PastedAmount.textOf', () {
    /// [text] with the caret at [caret], or after its last character.
    TextEditingValue at(String text, [int? caret]) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret ?? text.length),
    );

    test('a key typed or a backspace is no paste', () {
      expect(PastedAmount.textOf(at('9,50'), at('9,505')), isNull);
      expect(PastedAmount.textOf(at('9,50'), at('9,5')), isNull);
      expect(PastedAmount.textOf(at(''), at('9')), isNull);
      // A key over the whole text.
      expect(
        PastedAmount.textOf(
          const TextEditingValue(
            text: '9,50',
            selection: TextSelection(baseOffset: 0, extentOffset: 4),
          ),
          at('7'),
        ),
        isNull,
      );
    });

    test('a field with no amount takes the pasted text alone, wherever the '
        'caret was', () {
      expect(PastedAmount.textOf(at(''), at('950')), '950');
      expect(PastedAmount.textOf(at('0,00'), at('0,00950')), '950');
      expect(PastedAmount.textOf(at('0,00', 0), at('9500,00', 3)), '950');
      expect(PastedAmount.textOf(at('0,00', 2), at('0,95000', 5)), '950');
      // The text the paste lands next to looks like its own end.
      expect(PastedAmount.textOf(at('0,00', 0), at('0,50,00', 3)), '0,5');
      expect(PastedAmount.textOf(at('0.00000000'), at('0.000000000.5')), '0.5');
      expect(PastedAmount.textOf(at('0'), at('01.000')), '1.000');
    });

    test('without selections, a paste is the whole text', () {
      String? paste(String before, String after) => PastedAmount.textOf(
        TextEditingValue(text: before),
        TextEditingValue(text: after),
      );
      expect(paste('0,00', '100,00'), '100,00');
      expect(paste('0.00000000', '0.29000000'), '0.29000000');
      expect(paste('', '950'), '950');
      expect(paste('9,50', '9,505'), isNull);
    });

    test('a field with an amount reads the paste with the text around it', () {
      expect(PastedAmount.textOf(at('7'), at('7950')), '7950');
      expect(PastedAmount.textOf(at('12,34'), at('12,3456')), '12,3456');
      // Over the whole text, the paste alone.
      expect(
        PastedAmount.textOf(
          const TextEditingValue(
            text: '12,34',
            selection: TextSelection(baseOffset: 0, extentOffset: 5),
          ),
          at('950'),
        ),
        '950',
      );
    });
  });

  group('PastedAmount.parse', () {
    BigInt? cents(String text, MoneyLocale language, [MoneyLocale? shown]) =>
        PastedAmount.parse(text, decimals: 2, language: language, shown: shown);

    test('reads a whole amount, never keys: 950 is 950,00', () {
      expect(cents('950', MoneyLocale.ptBr), BigInt.from(95000));
      expect(cents('950', MoneyLocale.en), BigInt.from(95000));
    });

    test('the language decides a single separator before three digits', () {
      expect(cents('1.000', MoneyLocale.ptBr), BigInt.from(100000));
      expect(cents('1,000', MoneyLocale.ptBr), isNull); // 3 decimals
      expect(cents('1,000', MoneyLocale.en), BigInt.from(100000));
      expect(cents('1.000', MoneyLocale.en), isNull); // 3 decimals
      expect(cents('1.000', MoneyLocale.of('es')), BigInt.from(100000));
      // Even where the field shows the other way.
      expect(
        cents('1,000', MoneyLocale.en, MoneyLocale.ptBr),
        BigInt.from(100000),
      );
    });

    test('text the language does not read is read the way the field shows '
        'amounts', () {
      // What a reais field shows, pasted in English.
      expect(
        cents('1.234,56', MoneyLocale.en, MoneyLocale.ptBr),
        BigInt.from(123456),
      );
      // What a BTC field shows, pasted in pt.
      expect(
        PastedAmount.parse(
          '0.29000000',
          decimals: 8,
          language: MoneyLocale.ptBr,
          shown: MoneyLocale.plain,
        ),
        BigInt.from(29000000),
      );
      expect(cents('1.234,56', MoneyLocale.en), isNull);
    });

    test('anything else is no amount', () {
      for (final text in [
        '',
        '1.00,5',
        '1,000.50',
        '1,234',
        '-1,00',
        '1e5',
        'abc',
        '1,00,0',
      ]) {
        expect(
          cents(text, MoneyLocale.ptBr, MoneyLocale.ptBr),
          isNull,
          reason: text,
        );
      }
    });
  });

  group('BelowCent', () {
    test('writes < 0,01 the language way, with a symbol when given', () {
      expect(BelowCent.text(MoneyLocale.ptBr), '< 0,01');
      expect(BelowCent.text(MoneyLocale.en), '< 0.01');
      expect(BelowCent.text(MoneyLocale.ptBr, symbol: 'R\$'), '< R\$0,01');
    });

    TextEditingValue at(String text) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );

    test('a field that shows it starts over with the next edit', () {
      final reais = FiatInputFormatter(language: MoneyLocale.ptBr);
      expect(reais.formatEditUpdate(at('< 0,01'), at('< 0,015')).text, '0,05');
      expect(reais.formatEditUpdate(at('< 0,01'), at('< 0,0')).text, '0,00');
      expect(
        reais.formatEditUpdate(at('< 0,01'), at('< 0,01950')).text,
        '950,00',
      );
      final depix = DecimalAmountInputFormatter(
        locale: MoneyLocale.ptBr,
        decimals: 8,
      );
      expect(depix.formatEditUpdate(at('< 0,01'), at('< 0,015')).text, '5');
      expect(depix.formatEditUpdate(at('< 0,01'), at('< 0,0')).text, '');
      expect(
        depix.formatEditUpdate(at('< 0,01'), at('< 0,011.000')).text,
        '1000',
      );
    });
  });

  group('PastedAmount.bare and the marks of a unit', () {
    const nbsp = '\u00A0';
    const narrowNbsp = '\u202F';

    test('spaces of any kind go, the no-break ones included', () {
      for (final text in [
        ' 1.234,56 ',
        '1.234,56 ',
        '1.234,56\n',
        '\t1.234,56',
        '${nbsp}1.234,56',
        '1.234,56$narrowNbsp',
      ]) {
        expect(PastedAmount.bare(text, const {}), '1.234,56', reason: text);
      }
      // Spaces that group the digits too.
      expect(PastedAmount.bare('1${nbsp}234,56', const {}), '1234,56');
    });

    test('a symbol or code of the unit goes at the start or the end, in any '
        'case', () {
      for (final text in [
        'R\$ 1.234,56',
        'R\$${nbsp}1.234,56',
        'R\$1.234,56',
        '1.234,56 BRL',
        'brl 1.234,56',
        '1.234,56 R\$',
      ]) {
        expect(
          PastedAmount.bare(text, AmountMarks.brl),
          '1.234,56',
          reason: text,
        );
      }
      expect(PastedAmount.bare('US\$ 10.00', AmountMarks.usd), '10.00');
      expect(PastedAmount.bare('\$10.00', AmountMarks.usd), '10.00');
      expect(PastedAmount.bare('0.5 BTC', AmountMarks.btc), '0.5');
      expect(PastedAmount.bare('₿0.5', AmountMarks.btc), '0.5');
      expect(PastedAmount.bare('1.000 sats', AmountMarks.sats), '1.000');
      expect(PastedAmount.bare('1 sat', AmountMarks.sats), '1');
      expect(PastedAmount.bare('10 USDt', AmountMarks.usdt), '10');
      expect(PastedAmount.bare('R\$ 10', AmountMarks.depix), '10');
      expect(PastedAmount.bare('0.1 L-BTC', AmountMarks.lbtc), '0.1');
    });

    test('anything else that is not a number is still refused', () {
      BigInt? brl(String text) => PastedAmount.parse(
        text,
        decimals: 2,
        language: MoneyLocale.ptBr,
        marks: AmountMarks.brl,
      );
      expect(brl('R\$${nbsp}1.234,56'), BigInt.from(123456));
      for (final text in [
        '\$ 10,00', // not reais
        'USD 10,00',
        'R\$ -1,00',
        '-R\$ 1,00',
        'R\$ R\$ 1,00',
        '1R\$0,00',
        'R\$ 1,00 abc',
        'R\$',
        'abc',
      ]) {
        expect(brl(text), isNull, reason: text);
      }
      // The mark of another unit stays: R$ 10 is not 10 BTC, nor 10 USDt.
      for (final marks in [AmountMarks.btc, AmountMarks.usdt]) {
        expect(
          PastedAmount.parse(
            'R\$ 10',
            decimals: 8,
            language: MoneyLocale.ptBr,
            marks: marks,
          ),
          isNull,
        );
      }
    });
  });

  group('a paste is a whole amount in the formatters that fill from the '
      'right', () {
    TextEditingValue value(String text) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );

    String paste(TextInputFormatter formatter, String before, String pasted) =>
        formatter.formatEditUpdate(value(before), value(pasted)).text;

    String pasteAtEnd(
      TextInputFormatter formatter,
      String before,
      String pasted,
    ) => formatter.formatEditUpdate(value(before), value(before + pasted)).text;

    test(
      'reais: 950 is 950,00, also pasted after the zero the field shows',
      () {
        final formatter = FiatInputFormatter(language: MoneyLocale.ptBr);
        expect(paste(formatter, '', '950'), '950,00');
        expect(pasteAtEnd(formatter, '0,00', '950'), '950,00');
        expect(paste(formatter, '12,34', '950'), '950,00');
        expect(paste(formatter, '0,00', '1.000'), '1.000,00');
        expect(paste(formatter, '0,00', '1.234,56'), '1.234,56');
        expect(paste(formatter, '0,00', '9,5'), '9,50');
        // Typed, the same digits still fill the cents.
        var typed = value('0,00');
        for (final key in '950'.split('')) {
          typed = formatter.formatEditUpdate(typed, value(typed.text + key));
        }
        expect(typed.text, '9,50');
      },
    );

    test('reais in English: 1,000 is a thousand, and the field shows it '
        'the pt way', () {
      final formatter = FiatInputFormatter(language: MoneyLocale.en);
      expect(paste(formatter, '0,00', '1,000'), '1.000,00');
      expect(paste(formatter, '0,00', '1,000.50'), '1.000,50');
      // What the field shows pastes back as the same amount.
      expect(paste(formatter, '0,00', '1.000,50'), '1.000,50');
    });

    test('reais: R\$ and the spaces of a copied amount go', () {
      final formatter = FiatInputFormatter(language: MoneyLocale.ptBr);
      expect(paste(formatter, '0,00', 'R\$\u00A01.234,56'), '1.234,56');
      expect(paste(formatter, '0,00', '1.234,56 BRL'), '1.234,56');
      expect(paste(formatter, '7,00', '\$ 1.234,56'), '7,00');
      final usd = FiatInputFormatter(
        language: MoneyLocale.en,
        marks: AmountMarks.usd,
      );
      expect(paste(usd, '0,00', '\$1,234.56'), '1.234,56');
      expect(paste(usd, '7,00', 'R\$ 1.234,56'), '7,00');
    });

    test('reais: a paste that is not an amount keeps the field', () {
      final formatter = FiatInputFormatter(language: MoneyLocale.ptBr);
      for (final text in [
        '1.00,5',
        'abc',
        '1,234',
        '-5',
        '12345678901234567',
      ]) {
        expect(paste(formatter, '7,00', text), '7,00', reason: text);
      }
      // A paste into an amount reads with the text around it.
      expect(pasteAtEnd(formatter, '12,34', '56'), '12,34');
    });

    test('BTC: 950 is 950 BTC and 0.5 is half a bitcoin, not 5 sats', () {
      final formatter = BtcInputFormatter(language: MoneyLocale.ptBr);
      expect(pasteAtEnd(formatter, '0.00000000', '950'), '950.00000000');
      expect(pasteAtEnd(formatter, '0.00000000', '0.5'), '0.50000000');
      expect(paste(formatter, '', '0,5'), '0.50000000');
      expect(paste(formatter, '', '0.29000000'), '0.29000000');
      expect(paste(formatter, '', '0.123456789'), '');
      expect(paste(formatter, '0.1', '0.123456789'), '0.1');
    });

    test('sats: a whole number, grouped or not; decimals are refused', () {
      final formatter = SatsInputFormatter(language: MoneyLocale.en);
      expect(pasteAtEnd(formatter, '0', '950'), '950');
      expect(paste(formatter, '0', '1,000'), '1.000');
      expect(paste(formatter, '0', '1.000'), '1.000');
      expect(paste(formatter, '7', '1.5'), '7');
      expect(paste(formatter, '7', '0,5'), '7');
    });
  });
}
