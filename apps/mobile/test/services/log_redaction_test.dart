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

  group('redactLogText for cross-chain networks', () {
    test('shortens TRON and Solana addresses', () {
      expect(
        redactLogText(
          'refund to TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t refused',
          includeAmounts: true,
        ),
        'refund to TR7NHq…Lj6t refused',
      );
      expect(
        redactLogText(
          'settle Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB',
          includeAmounts: true,
        ),
        'settle Es9vMF…wNYB',
      );
    });

    test('leaves names without digits and txids alone', () {
      const text = 'CrossChainTransferScreenStateTracker failed';
      expect(redactLogText(text, includeAmounts: true), text);
      final txid = 'ab' * 32;
      expect(redactLogText('tx $txid', includeAmounts: true), 'tx $txid');
    });
  });

  group('redactUntrustedText', () {
    const phrase =
        'abandon ability able about above absent absorb abstract absurd abuse '
        'access accident';

    test('hides txids and other long hex', () {
      expect(
        redactUntrustedText(
          'tx 4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b '
          'script 0x0014751e76e8199196d454941c45d1b3a323f1433bd6, done',
        ),
        'tx [hex hidden] script 0x[hex hidden], done',
      );
    });

    test('leaves short hex and stack frames alone', () {
      const text =
          'order 9f2c1e7a at #3 SendController._submit '
          '(package:mooze_mobile/send.dart:120:7)';

      expect(redactUntrustedText(text), text);
    });

    test('hides extended keys and WIF keys', () {
      expect(
        redactUntrustedText(
          'xprv9s21ZrQH143K3QTDL4LXw2F7HEK3wJUD2nW2nRk4stbPy6cq3jPPqjiChkVvvNKmPGJ'
          'xWUtg6LnF5kejMRNNU3TGtRBeJgk33yuGBxrMPHi and '
          'KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn',
        ),
        '[key hidden] and [key hidden]',
      );
      expect(
        redactUntrustedText(
          'tpubD6NzVbkrYhZ4XgiXtGrdW5XDAPFCL9h7we1vwNCpn8tGbBcgfVYjXyhWo4E1xkh56h'
          'jod1RhGjxbaTLV3X4FyWuejifB9jusQ46QzG87VKp',
        ),
        '[key hidden]',
      );
    });

    test('hides a recovery phrase, in a sentence, a list or numbered', () {
      expect(
        redactUntrustedText('Invalid mnemonic: "$phrase".'),
        'Invalid mnemonic: "[words hidden]".',
      );
      expect(
        redactUntrustedText('words [abandon, ability, able, about, above]'),
        'words [[words hidden]]',
      );
      expect(
        redactUntrustedText('1. abandon 2. ability 3. able 4. about 5. above'),
        '1. [words hidden]',
      );
      expect(
        redactUntrustedText('ABANDON ABILITY ABLE ABOUT ABOVE'),
        '[words hidden]',
      );
    });

    test('leaves English error texts alone', () {
      const texts = [
        'Exception: invalid address for this network, please check and try '
            'again',
        'Swap expired: the price moved, please request a new quote and try '
            'again',
        'setState called after dispose: this error happens if you call '
            'setState on a State object for a widget that no longer appears '
            'in the widget tree',
      ];
      for (final text in texts) {
        expect(redactUntrustedText(text), text);
      }
    });

    test('does not chain phrase words across sentences', () {
      // Six words of the list in a row, three on each side of a full stop.
      const text = 'Please try again. Check network access.';

      expect(redactUntrustedText(text), text);
    });

    test('hides amounts in every form an error prints them', () {
      expect(
        redactUntrustedText(
          'paid 0.0015 BTC, 12.5 L-BTC and 10 usdt, R\$ 1.234,56, 5000 sats; '
          '{"amount": 1500, fee_sat: 120, totalSats=9}',
        ),
        'paid [amount hidden], [amount hidden] and [amount hidden], '
        '[amount hidden], [amount hidden]; '
        '{"amount": [hidden], fee_sat: [hidden], totalSats=[hidden]}',
      );
    });

    test('shortens addresses as the export does', () {
      expect(
        redactUntrustedText(
          'to bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh and '
          'VJLCbLBTCdxhWyjVLdjcSmGAksVMtabYg15maSi93zknQD2ihC38R7CUd8KbDFnV8A4hiykxnRB3Uv6d',
        ),
        'to bc1qxy…0wlh and VJLCbL…Uv6d',
      );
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
