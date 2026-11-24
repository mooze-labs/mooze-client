import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/qr_validation_service.dart';

void main() {
  group('QrValidationService', () {
    group('Lightning', () {
      // Mooze pays on-chain only: every form of Lightning is refused at
      // validation, with its own message, before anything is applied.
      const invoices = [
        // A Boltz invoice with an amount, once accepted as valid.
        'lnbc500u1p53etmlpp5wrrnh9lvr0ed4zvs6khdeyff9nl05r9udmej9sv07x7jnwa98uzqdql2djkuepqw3hjqsj5gvsxzerywfjhxuccqzylxqyp2xqsp56h4m2g04mpw4lfcx7au86h3cajhxj2mysjatlvfzm6cryzqac5tq9qxpqysgqn78d8dnkm8z76nywktl5yz66pzdcf9s27scjgr5c9rferjjjge4pg8rtkg6wp622u4yvvqw0xessyfu3jl9yynjzjnac4jyqx7s65zqpu48hu2',
        // A Boltz invoice with no amount.
        'lnbc1pvjluezpp5qqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqqqsyqcyq5rqwzqfqypqdpl2pkx2ctnv5sxxmmwwd5kgetjypeh2ursdae8g6twvus8g6rfwvs8qun0dfjkxaq8rkx3yf5tcsyz3d73gafnh3cax9rn449d9p5uxz9ezhhypd0elx87sjle52x86fux2ypatgddc6k63n7erqz25le42c4u4ecky03ylcqca784w',
        'lnbc10u1p0xlkhkpp5test123456789qwertyuiopasdfghjklzxcvbnm',
        'LNBC10U1P0XLKHKPP5TEST123456789QWERTYUIOPASDFGHJKLZXCVBNM',
        'lnbc1p0xlkhkpp5test',
        'lnbc1p0xl',
        'lntb10u1p0xlkhkpp5test',
        'lnbcrt10u1p0xlkhkpp5test',
        'lightning:lnbc10u1p0xlkhkpp5test123456789qwertyuiopasdfghjklzxcvbnm',
        'LIGHTNING:LNBC10U1P0XLKHKPP5TEST',
        'lno1qcp4256ypqpq86q2pucnq42ngssx2an9wfujqerp0y2pqun4wd68jtn00fkxzcnn9ehhyec',
      ];
      const lnurls = [
        'LNURL1DP68GURN8GHJ7UM9WFMXJCM99E3K7MF0V9CXJ0M385EKVCENXC6R2C35XVUKXEFCV5MKVV34X5EKZD3EV56NYD3HXQURZEPEXEJXXEPNXSCRVWFNV9NXZCN9XQ6XYEFHVGCXXCMYXYMNSERXFQ5FNS',
        'lnurl1dp68gurn8ghj7um9wfmxjcm99e3k7mf0v9cxj0m385ekvcenxc6r2c35xvukxefcv5mkvv34x5ekzd3ev56nyd3hxqurzepexejxxepnxscrvwfnv9nxzcn9xq6xyefhvgcxxcmyxymnserxfq5fns',
        'lnurlp://pay.example.com/lnurlp/satoshi',
        'lnurl1user@otherprovider.com',
        'keyauth://example.com/login?k1=00',
        'lightning:user@walletofsatoshi.com',
      ];

      for (final input in [...invoices, ...lnurls]) {
        test('refuses $input', () {
          final result = QrValidationService.validateQrData(input);

          expect(result.isValid, false);
          expect(result.errorCode, QrValidationErrorCode.lightningUnsupported);
          expect(result.cleanedData, isNull);
        });
      }

      // A bare user@domain reads as an e-mail: it is refused as no
      // address, without the Lightning message.
      const addresses = [
        'user@walletofsatoshi.com',
        'user@phoenixwallet.me',
        'Satoshi@Example.com',
        '₿satoshi@example.com',
        'user₿@domain.com',
        'user#tag@domain.com',
        'user\$payment@domain.com',
      ];

      for (final input in addresses) {
        test('refuses $input as no address', () {
          final result = QrValidationService.validateQrData(input);

          expect(result.isValid, false);
          expect(result.errorCode, QrValidationErrorCode.unrecognized);
          expect(result.cleanedData, isNull);
        });
      }

      test('a BIP21 request that offers only Lightning is refused as '
          'Lightning', () {
        final result = QrValidationService.validateQrData(
          'bitcoin:?amount=0.001&lightning=lnbc10u1p0xlkhkpp5test',
        );

        expect(result.isValid, false);
        expect(result.errorCode, QrValidationErrorCode.lightningUnsupported);
      });

      test('a BIP21 request with a Lightning fallback is paid on-chain', () {
        const request =
            'bitcoin:bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh?amount=0.001&lightning=lnbc10u1p0xlkhkpp5test';

        final result = QrValidationService.validateQrData(request);

        expect(result.isValid, true);
        expect(result.cleanedData, request);
      });
    });

    group('Liquid Network BIP21 Validation', () {
      test('should accept Liquid BIP21 with asset ID and amount', () {
        const liquidBip21 =
            'liquidnetwork:lq1qqw0j4k82lz2eek432qgm59v9ru4qz436rrlkc7j0hd69nfujhz5z2d4nv620upes7u949hhw2r97vcsvp7e3kkvm9tx0edq6t?amount=0.00026312&label=Send%20to%20BTC%20address&assetid=6f0279e9ed041c3d710a9f57d0c02928416460c4b722ae3457a11eec381c526d';

        final result = QrValidationService.validateQrData(liquidBip21);

        expect(result.isValid, true);
        expect(result.cleanedData, liquidBip21);
      });

      test('should accept Liquid BIP21 with only asset ID', () {
        const liquidBip21 =
            'liquidnetwork:lq1qqw0j4k82lz2eek432qgm59v9ru4qz436rrlkc7j0hd69nfujhz5z2d4nv620upes7u949hhw2r97vcsvp7e3kkvm9tx0edq6t?assetid=6f0279e9ed041c3d710a9f57d0c02928416460c4b722ae3457a11eec381c526d';

        final result = QrValidationService.validateQrData(liquidBip21);

        expect(result.isValid, true);
      });

      test('should accept Liquid BIP21 without asset ID', () {
        const liquidBip21 =
            'liquidnetwork:lq1qqw0j4k82lz2eek432qgm59v9ru4qz436rrlkc7j0hd69nfujhz5z2d4nv620upes7u949hhw2r97vcsvp7e3kkvm9tx0edq6t?amount=0.001';

        final result = QrValidationService.validateQrData(liquidBip21);

        expect(result.isValid, true);
      });

      test('should reject Liquid BIP21 with empty address', () {
        const liquidBip21 =
            'liquidnetwork:?amount=0.001&assetid=6f0279e9ed041c3d710a9f57d0c02928416460c4b722ae3457a11eec381c526d';

        final result = QrValidationService.validateQrData(liquidBip21);

        expect(result.isValid, false);
        expect(result.errorCode, QrValidationErrorCode.liquidInvalid);
      });

      test('should accept liquid: prefix', () {
        const liquidBip21 =
            'liquid:lq1qqw0j4k82lz2eek432qgm59v9ru4qz436rrlkc7j0hd69nfujhz5z2d4nv620upes7u949hhw2r97vcsvp7e3kkvm9tx0edq6t?amount=0.001';

        final result = QrValidationService.validateQrData(liquidBip21);

        expect(result.isValid, true);
      });
    });

    group('Bitcoin BIP21 Validation', () {
      test('should accept Bitcoin BIP21 with amount', () {
        const bitcoinBip21 =
            'bitcoin:bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh?amount=0.001';

        final result = QrValidationService.validateQrData(bitcoinBip21);

        expect(result.isValid, true);
        expect(result.cleanedData, bitcoinBip21);
      });

      test('should accept Bitcoin BIP21 with label and message', () {
        const bitcoinBip21 =
            'bitcoin:1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa?amount=0.5&label=Donation&message=Thank%20you';

        final result = QrValidationService.validateQrData(bitcoinBip21);

        expect(result.isValid, true);
      });

      test('should reject Bitcoin BIP21 with empty address', () {
        const bitcoinBip21 = 'bitcoin:?amount=0.001';

        final result = QrValidationService.validateQrData(bitcoinBip21);

        expect(result.isValid, false);
        expect(result.errorCode, QrValidationErrorCode.bitcoinInvalid);
      });
    });

    group('Plain Address Validation', () {
      test('should accept Bitcoin bc1 address', () {
        const address = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';

        final result = QrValidationService.validateQrData(address);

        expect(result.isValid, true);
        expect(result.cleanedData, address);
      });

      test('should accept Bitcoin legacy address', () {
        const address = '1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa';

        final result = QrValidationService.validateQrData(address);

        expect(result.isValid, true);
      });

      test('should accept Bitcoin P2SH address', () {
        const address = '3J98t1WpEZ73CNmYviecrnyiWrnqRhWNLy';

        final result = QrValidationService.validateQrData(address);

        expect(result.isValid, true);
      });

      test('should accept Liquid lq1 address', () {
        const address =
            'lq1qqw0j4k82lz2eek432qgm59v9ru4qz436rrlkc7j0hd69nfujhz5z2d4nv620upes7u949hhw2r97vcsvp7e3kkvm9tx0edq6t';

        final result = QrValidationService.validateQrData(address);

        expect(result.isValid, true);
      });

      test('should accept Liquid VJL address', () {
        const address = 'VJLCzH7NXR4xbD5jMqZmLz8yGxE6SqYk3P';

        final result = QrValidationService.validateQrData(address);

        expect(result.isValid, true);
      });
    });

    group('Invalid Data', () {
      test('should reject empty string', () {
        const data = '';

        final result = QrValidationService.validateQrData(data);

        expect(result.isValid, false);
        expect(result.errorCode, QrValidationErrorCode.empty);
      });

      test('should reject unrecognized format', () {
        const data = 'random-invalid-qr-data-12345';

        final result = QrValidationService.validateQrData(data);

        expect(result.isValid, false);
        expect(result.errorCode, QrValidationErrorCode.unrecognized);
      });

      test('should reject free text that starts like an address', () {
        for (final data in ['Hello world', 'Hello', '1 apple', 'my notes']) {
          final result = QrValidationService.validateQrData(data);

          expect(result.isValid, false, reason: data);
          expect(
            result.errorCode,
            QrValidationErrorCode.unrecognized,
            reason: data,
          );
        }
      });

      test('should reject a payment scheme with no address in it', () {
        for (final (data, code) in [
          ('bitcoin:hello', QrValidationErrorCode.bitcoinInvalid),
          ('liquidnetwork:hello', QrValidationErrorCode.liquidInvalid),
          ('https://pay.mooze.app/abc', QrValidationErrorCode.unrecognized),
        ]) {
          final result = QrValidationService.validateQrData(data);

          expect(result.isValid, false, reason: data);
          expect(result.errorCode, code, reason: data);
        }
      });
    });
  });
}
