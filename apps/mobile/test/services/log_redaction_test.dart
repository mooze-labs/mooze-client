import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/services/log_redaction.dart';

void main() {
  group('redactAddress', () {
    test('keeps the first 6 and the last 4 characters', () {
      expect(
        redactAddress('bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh'),
        'bc1qxy…0wlh',
      );
    });
  });

  group('redactLogText', () {
    String redact(String text, {bool includeAmounts = false}) =>
        redactLogText(text, includeAmounts: includeAmounts);

    test('shortens Bitcoin and Liquid addresses of every format', () {
      const addresses = {
        // Bech32, also in upper case as in a QR code.
        'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh': 'bc1qxy…0wlh',
        'BC1QXY2KGDYGJRSQTZQ2N0YRF2493P83KKFJHX0WLH': 'BC1QXY…0WLH',
        'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx': 'tb1qw5…jzsx',
        // Legacy and P2SH.
        '1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2': '1BvBMS…NVN2',
        '3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy': '3J98t1…WNLy',
        // Liquid: blech32 and confidential base58.
        'lq1qqf8er278e6nyvuwtgf39e6ewvdcnjupn9a86rzpx655y5lyhwjaqlnye2ejqfm0g4ylrhwn5w0wy2j8tdq4hxvdq2ka2j8a6g':
            'lq1qqf…8a6g',
        'VJLCbLBTCdxhWyjVLdjcSmGAksVMtabYg15maSi93zknQD2ihC38R7CUd8KbDFnV8A4hiykxnRB3Uv6d':
            'VJLCbL…Uv6d',
      };
      for (final MapEntry(key: address, value: short) in addresses.entries) {
        expect(redact('refused $address.'), 'refused $short.');
      }
    });

    test('leaves txids, order ids and class names alone', () {
      const text =
          'tx 4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b '
          'order 9f2c1e7a in SharedPreferencesBalanceSnapshotStore';

      expect(redact(text), text);
    });

    test('hides amounts unless the user opts in', () {
      const text = 'requested 5000 sats, amount=1.5, balance: 42';

      expect(
        redact(text),
        'requested [amount hidden], amount=[hidden], balance: [hidden]',
      );
      expect(redact(text, includeAmounts: true), text);
    });
  });

  group('redactMetadata', () {
    test('shortens the address fields and drops the amount fields', () {
      final metadata = jsonEncode({
        'orderId': 'order-7',
        'depositAddress': 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh',
        'amountSat': 1000,
        'nested': {'fee_sat': 12, 'status': 'done'},
      });

      expect(jsonDecode(redactMetadata(metadata, includeAmounts: false)), {
        'orderId': 'order-7',
        'depositAddress': 'bc1qxy…0wlh',
        'nested': {'status': 'done'},
      });
      expect(
        (jsonDecode(redactMetadata(metadata, includeAmounts: true))
            as Map)['amountSat'],
        1000,
      );
    });

    test('redacts text that is not JSON as a log line', () {
      expect(
        redactMetadata(
          'to bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh',
          includeAmounts: false,
        ),
        'to bc1qxy…0wlh',
      );
    });
  });
}
