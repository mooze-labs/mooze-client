import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/receive_amount_units.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

void main() {
  group('parseField', () {
    test('reads the asset field the locale way, to the base unit', () {
      const cases = [
        // text, locale, base units
        ('10,50', MoneyLocale.ptBr, 1050000000),
        ('10,5', MoneyLocale.ptBr, 1050000000),
        ('64,35', MoneyLocale.ptBr, 6435000000),
        ('0,29', MoneyLocale.ptBr, 29000000),
        ('1,000', MoneyLocale.ptBr, 100000000),
        ('0,00000001', MoneyLocale.ptBr, 1),
        ('1.234,56', MoneyLocale.ptBr, 123456000000),
        ('10.50', MoneyLocale.en, 1050000000),
        ('1.15', MoneyLocale.en, 115000000),
        ('1,234.56', MoneyLocale.en, 123456000000),
      ];
      for (final (text, locale, units) in cases) {
        expect(
          ReceiveAmountUnits.parseField(text, Asset.usdt, locale),
          BigInt.from(units),
          reason: '$text ${locale.name}',
        );
      }
    });

    test('is null for an empty field or text that is not an amount', () {
      for (final text in ['', '10,', ',5', ',', '1,123456789']) {
        expect(
          ReceiveAmountUnits.parseField(text, Asset.usdt, MoneyLocale.ptBr),
          isNull,
          reason: text,
        );
      }
      // The other locale's decimal is not this locale's.
      expect(
        ReceiveAmountUnits.parseField('10,50', Asset.usdt, MoneyLocale.en),
        isNull,
      );
    });
  });

  test('the field and the plain text carry the same base units', () {
    expect(
      ReceiveAmountUnits.formatField(
        BigInt.from(1050000000),
        Asset.usdt,
        MoneyLocale.ptBr,
      ),
      '10,50',
    );
    expect(
      ReceiveAmountUnits.formatField(
        BigInt.from(123456000000),
        Asset.depix,
        MoneyLocale.ptBr,
      ),
      // Grouped, as the cents field writes it.
      '1.234,56',
    );
    expect(
      ReceiveAmountUnits.formatField(
        BigInt.from(1050000000),
        Asset.usdt,
        MoneyLocale.en,
      ),
      '10.50',
    );
    expect(
      ReceiveAmountUnits.formatField(
        BigInt.from(123456000000),
        Asset.usdt,
        MoneyLocale.en,
      ),
      '1,234.56',
    );
    expect(
      ReceiveAmountUnits.formatPlain(BigInt.from(1050000000), Asset.usdt),
      '10.5',
    );
    expect(
      ReceiveAmountUnits.formatPlain(BigInt.from(50), Asset.lbtc),
      '0.0000005',
    );

    final wrong = <int>[];
    final unitsPerCent = BigInt.from(1000000);
    for (var cents = 0; cents <= 100000; cents++) {
      final n = BigInt.from(cents) * unitsPerCent;
      for (final locale in [MoneyLocale.ptBr, MoneyLocale.en]) {
        final field = ReceiveAmountUnits.formatField(n, Asset.usdt, locale);
        if (ReceiveAmountUnits.parseField(field, Asset.usdt, locale) != n) {
          wrong.add(cents);
        }
      }
    }
    for (var units = 0; units <= 100000; units++) {
      final n = BigInt.from(units);
      final plain = ReceiveAmountUnits.formatPlain(n, Asset.usdt);
      if (ReceiveAmountUnits.parsePlain(plain, Asset.usdt) != n) {
        wrong.add(units);
      }
    }
    expect(wrong, isEmpty);
  });

  test('the field shows an amount between two cents as the nearest '
      'cent', () {
    String field(int units) => ReceiveAmountUnits.formatField(
      BigInt.from(units),
      Asset.usdt,
      MoneyLocale.ptBr,
    );
    // 1.851852 USDt, as a fiat amount converts.
    expect(field(185185200), '1,85');
    expect(field(184500000), '1,85');
    expect(field(184499999), '1,84');
    expect(field(123456789000), '1.234,57');
    expect(field(400000), '0,00');
  });

  test('parsePlain reads only plain text', () {
    expect(
      ReceiveAmountUnits.parsePlain('10.5', Asset.usdt),
      BigInt.from(1050000000),
    );
    for (final text in ['10,5', '1,000.5', '5e-7', '', '-1', '0.123456789']) {
      expect(
        ReceiveAmountUnits.parsePlain(text, Asset.usdt),
        isNull,
        reason: text,
      );
    }
  });
}
