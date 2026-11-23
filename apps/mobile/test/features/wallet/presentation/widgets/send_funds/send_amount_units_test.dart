import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_amount_units.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/btc_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/fiat_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';

PriceQuote _quote(double price, {Asset asset = Asset.btc}) => PriceQuote(
  asset: asset,
  currency: Currency.brl,
  price: price,
  fetchedAt: DateTime.utc(2026, 11, 23),
);

/// [typed] as the field holds it once [formatter] wrote it.
String _written(TextInputFormatter formatter, String typed) => formatter
    .formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: typed))
    .text;

void main() {
  group('asset', () {
    const cases = [
      // text, asset, base units
      ('0.29000000', Asset.btc, 29000000),
      ('1.15000000', Asset.usdt, 115000000),
      ('2.01000000', Asset.depix, 201000000),
      ('0.00029000', Asset.lbtc, 29000),
      ('0.00000001', Asset.btc, 1),
      ('0.00000000', Asset.btc, 0),
      ('99999999.99999999', Asset.usdt, 9999999999999999),
    ];
    for (final (text, asset, units) in cases) {
      test('"$text" ${asset.ticker} is $units base units, both ways', () {
        expect(_written(BtcInputFormatter(), text), text);
        expect(SendAmountUnits.parseAsset(text, asset), units);
        expect(SendAmountUnits.formatAsset(units, asset), text);
      });
    }

    test('the first 100,000 base units round-trip: the field draws them '
        'as BtcInputFormatter writes them, and reads them back', () {
      final wrong = <int>[];
      final formatter = BtcInputFormatter();
      for (var units = 0; units <= 100000; units++) {
        final text = SendAmountUnits.formatAsset(units, Asset.btc);
        if (_written(formatter, text) != text ||
            SendAmountUnits.parseAsset(text, Asset.btc) != units) {
          wrong.add(units);
        }
      }
      expect(wrong, isEmpty);
    });

    test('a text that is not an amount yet is null', () {
      for (final text in ['', '0.', '.5', '0,29', 'abc', '0.123456789']) {
        expect(
          SendAmountUnits.parseAsset(text, Asset.btc),
          isNull,
          reason: text,
        );
      }
    });
  });

  group('fiat', () {
    const cases = [
      // text, cents
      ('64,35', 6435),
      ('0,01', 1),
      ('0,00', 0),
      ('1.234,56', 123456),
      ('99.999.999.999.999,99', 9999999999999999),
    ];
    for (final (text, cents) in cases) {
      test('"$text" is $cents cents, both ways', () {
        expect(_written(FiatInputFormatter(), text), text);
        expect(SendAmountUnits.parseFiat(text), cents);
        expect(SendAmountUnits.formatFiat(BigInt.from(cents)), text);
      });
    }

    test('a text that is not an amount yet is null', () {
      for (final text in ['', '10,', ',5', '64.35', '1,234', '0,001']) {
        expect(SendAmountUnits.parseFiat(text), isNull, reason: text);
      }
    });
  });

  group('unitsFromCents', () {
    const cases = [
      // cents, asset, price, base units
      (6435, Asset.depix, 1.0, 6435000000),
      (10000, Asset.btc, 500000.0, 20000),
      (1, Asset.btc, 500000.0, 2),
      (100, Asset.usdt, 3.0, 33333333),
      // 66,666,666.67 rounds half-up, never truncates.
      (200, Asset.usdt, 3.0, 66666667),
      // Half a base unit rounds up.
      (1, Asset.btc, 2000000.0, 1),
      (0, Asset.btc, 500000.0, 0),
    ];
    for (final (cents, asset, price, units) in cases) {
      test('$cents cents of ${asset.ticker} at $price is $units', () {
        expect(
          SendAmountUnits.unitsFromCents(cents, _quote(price), asset),
          units,
        );
      });
    }

    test('an amount above the largest int is capped, never wrapped', () {
      expect(
        SendAmountUnits.unitsFromCents(
          9999999999999999,
          _quote(1e-8),
          Asset.btc,
        ),
        MoneyParser.maxUnits.toInt(),
      );
    });

    test('no amount with a price that cannot convert, or negative cents', () {
      for (final price in [
        0.0,
        -1.0,
        double.nan,
        double.infinity,
        1e-9,
        1e21,
      ]) {
        expect(
          SendAmountUnits.unitsFromCents(100, _quote(price), Asset.btc),
          isNull,
          reason: '$price',
        );
      }
      expect(
        SendAmountUnits.unitsFromCents(-1, _quote(500000), Asset.btc),
        isNull,
      );
    });
  });

  group('centsFromUnits', () {
    const cases = [
      // units, price, cents
      (20000, 500000.0, 10000),
      (29000000, 500000.0, 14500000),
      // One base unit at 2,000,000 is 2 cents: typed 1 cent does not come
      // back from base units at this price.
      (1, 2000000.0, 2),
      // 1/3 of a cent rounds down, 2/3 up.
      (1, 333333.33, 0),
      (2, 333333.33, 1),
    ];
    for (final (units, price, cents) in cases) {
      test('$units base units at $price is $cents cents', () {
        expect(
          SendAmountUnits.centsFromUnits(units, _quote(price), Asset.btc),
          BigInt.from(cents),
        );
      });
    }

    test('no value with a price that cannot convert, or negative units', () {
      for (final price in [0.0, double.nan, 1e-9, 1e21]) {
        expect(
          SendAmountUnits.centsFromUnits(100, _quote(price), Asset.btc),
          isNull,
          reason: '$price',
        );
      }
      expect(
        SendAmountUnits.centsFromUnits(-1, _quote(500000), Asset.btc),
        isNull,
      );
    });
  });
}
