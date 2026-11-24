import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/swap/presentation/utils/swap_amount_units.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/decimal_amount_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

void main() {
  group('parseField', () {
    test('reads the field the locale way, to the base unit', () {
      const cases = [
        // text, locale, base units
        ('1.000', MoneyLocale.ptBr, 100000000000),
        ('1.000,50', MoneyLocale.ptBr, 100050000000),
        ('1,000', MoneyLocale.ptBr, 100000000),
        ('10,50', MoneyLocale.ptBr, 1050000000),
        ('64,35', MoneyLocale.ptBr, 6435000000),
        ('0,29', MoneyLocale.ptBr, 29000000),
        ('0,00000001', MoneyLocale.ptBr, 1),
        ('99999999,99999999', MoneyLocale.ptBr, 9999999999999999),
        ('1,000.50', MoneyLocale.en, 100050000000),
        ('1.000', MoneyLocale.en, 100000000),
        ('10.50', MoneyLocale.en, 1050000000),
      ];
      for (final (text, locale, units) in cases) {
        for (final asset in [Asset.usdt, Asset.depix]) {
          expect(
            SwapAmountUnits.parseField(text, asset, locale),
            BigInt.from(units),
            reason: '$text ${locale.name} ${asset.ticker}',
          );
        }
      }
    });

    test('is null for no amount yet', () {
      for (final text in ['', '10,', ',5', ',', '1,123456789', '1.0,5']) {
        expect(
          SwapAmountUnits.parseField(text, Asset.usdt, MoneyLocale.ptBr),
          isNull,
          reason: text,
        );
      }
      // The other locale's decimal is not this locale's.
      expect(
        SwapAmountUnits.parseField('10,50', Asset.usdt, MoneyLocale.en),
        isNull,
      );
    });
  });

  group('formatField', () {
    test('cuts down to 2 decimals, the locale way, never grouped', () {
      const cases = [
        // base units, pt-BR, en
        (1099900000, '10,99', '10.99'),
        (1099999999, '10,99', '10.99'),
        (1100000000, '11,00', '11.00'),
        (1050000000, '10,50', '10.50'),
        (0, '0,00', '0.00'),
        // Above zero and below a cent.
        (999999, '< 0,01', '< 0.01'),
        (1000000, '0,01', '0.01'),
        (100000000000, '1000,00', '1000.00'),
        (12345678912345, '123456,78', '123456.78'),
      ];
      for (final (units, ptBr, en) in cases) {
        final n = BigInt.from(units);
        expect(
          SwapAmountUnits.formatField(n, Asset.usdt, MoneyLocale.ptBr),
          ptBr,
        );
        expect(SwapAmountUnits.formatField(n, Asset.depix, MoneyLocale.en), en);
      }
    });

    test('never shows more than the amount, nor a cent less', () {
      final cent = BigInt.from(1000000);
      final random = Random(5);
      final amounts = [
        for (var units = 0; units <= 100000; units++) BigInt.from(units),
        for (var i = 0; i < 20000; i++)
          BigInt.from(random.nextInt(1 << 32)) * BigInt.from(1 << 20) +
              BigInt.from(random.nextInt(1 << 20)),
      ];
      final wrong = <BigInt>[];
      for (final units in amounts) {
        // Below a cent, it shows as such (see below).
        if (units > BigInt.zero && units < cent) continue;
        for (final locale in [MoneyLocale.ptBr, MoneyLocale.en]) {
          final shown = SwapAmountUnits.parseField(
            SwapAmountUnits.formatField(units, Asset.usdt, locale),
            Asset.usdt,
            locale,
          );
          if (shown == null || shown > units || units - shown >= cent) {
            wrong.add(units);
          }
        }
      }
      expect(wrong, isEmpty);
    });

    test('writes text the field takes as it is, so Max can be edited', () {
      for (final locale in [MoneyLocale.ptBr, MoneyLocale.en]) {
        final formatter = DecimalAmountInputFormatter(
          locale: locale,
          decimals: MoneyParser.decimalsOf(Asset.usdt),
        );
        for (final units in [0, 1099900000, 12345678912345]) {
          final shown = SwapAmountUnits.formatField(
            BigInt.from(units),
            Asset.usdt,
            locale,
          );
          expect(
            formatter
                .formatEditUpdate(
                  TextEditingValue.empty,
                  TextEditingValue(text: shown),
                )
                .text,
            shown,
            reason: '$units ${locale.name}',
          );
        }
      }
    });
  });

  group('in fiat', () {
    test('cents typed ask the fewest base units worth at least them, and '
        'show the same cents again', () {
      final random = Random(7);
      for (final price in [1.0, 3.0, 5.4321, 0.18, 612345.67]) {
        for (var i = 0; i < 2000; i++) {
          final cents = BigInt.from(1 + random.nextInt(100000000));
          for (final asset in [Asset.depix, Asset.lbtc]) {
            final units = SwapAmountUnits.unitsFromCents(cents, asset, price)!;
            final reason = '$cents at $price in ${asset.name}';
            // Worth at least the cents, and one unit less is not.
            expect(
              MoneyParser.baseUnitsToFiatMinorAt(
                units: units,
                price: price,
                assetDecimals: 8,
                rounding: RoundingMode.up,
              ),
              greaterThanOrEqualTo(cents),
              reason: reason,
            );
            expect(
              MoneyParser.baseUnitsToFiatMinorAt(
                units: units - BigInt.one,
                price: price,
                assetDecimals: 8,
                rounding: RoundingMode.up,
              ),
              lessThan(cents + BigInt.one),
              reason: reason,
            );
            // Below R$ 1.000.000 per BTC a sat is worth less than a cent.
            expect(
              SwapAmountUnits.centsFromUnits(units, asset, price),
              cents,
              reason: reason,
            );
          }
        }
      }
    });

    test('R\$ 10,00 at R\$ 3,00 asks 333 333 334 base units', () {
      expect(
        SwapAmountUnits.unitsFromCents(BigInt.from(1000), Asset.usdt, 3.0),
        BigInt.from(333333334),
      );
    });

    test('a balance shows cut down, never more than it is worth', () {
      // 10.999 at R$ 1,00 is R$ 10,99, not R$ 11,00.
      expect(
        SwapAmountUnits.centsFromUnits(BigInt.from(1099900000), Asset.depix, 1),
        BigInt.from(1099),
      );
      expect(
        SwapAmountUnits.centsFromUnits(BigInt.from(999999), Asset.depix, 1),
        BigInt.zero,
      );
    });

    test('a price that cannot convert gives no amount', () {
      for (final price in [0.0, -1.0, double.nan, double.infinity, 1e-9]) {
        expect(
          SwapAmountUnits.unitsFromCents(BigInt.one, Asset.depix, price),
          isNull,
          reason: '$price',
        );
        expect(
          SwapAmountUnits.centsFromUnits(BigInt.one, Asset.depix, price),
          isNull,
          reason: '$price',
        );
      }
    });

    test('a stablecoin next to the field shows grouped, cut down to the '
        'cent', () {
      expect(
        SwapAmountUnits.formatShown(
          BigInt.from(123456789900),
          Asset.usdt,
          MoneyLocale.ptBr,
        ),
        '1.234,56',
      );
      expect(
        SwapAmountUnits.formatShown(
          BigInt.from(1099900000),
          Asset.usdt,
          MoneyLocale.en,
        ),
        '10.99',
      );
    });
  });

  group('below a cent', () {
    test('Max and the balance show < 0,01 above zero and below a cent', () {
      for (final units in [1, 400000, 999999]) {
        expect(
          SwapAmountUnits.formatField(
            BigInt.from(units),
            Asset.depix,
            MoneyLocale.ptBr,
          ),
          '< 0,01',
        );
        expect(
          SwapAmountUnits.formatShown(
            BigInt.from(units),
            Asset.usdt,
            MoneyLocale.en,
          ),
          '< 0.01',
        );
      }
      expect(
        SwapAmountUnits.formatField(BigInt.zero, Asset.depix, MoneyLocale.ptBr),
        '0,00',
      );
      expect(
        SwapAmountUnits.formatField(
          BigInt.from(1000000),
          Asset.depix,
          MoneyLocale.ptBr,
        ),
        '0,01',
      );
    });
  });
}
