import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

const _bitcoin = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';
const _liquid =
    'lq1qqw0j4k82lz2eek432qgm59v9ru4qz436rrlkc7j0hd69nfujhz5z2d4nv620upes7u949hhw2r97vcsvp7e3kkvm9tx0edq6t';

/// Addresses with valid checksums, by network and kind.
const _addresses = {
  AppNetwork.mainnet: (
    bitcoin: [
      _bitcoin,
      'bc1p5cyxnuxmeuwuvkwfem96lqzszd02n6xdcjrs20cac6yqjjwudpxqkedrcr',
      '1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa',
      '3CNHUhP3uyB9EUtRLsmvFUmvGdjGdkTxJw',
    ],
    liquid: [
      _liquid,
      'VJL8r24A8tovW2f1hmFsHNXPTqBU1rp77hFp7wwj6pkkEboCzRyAT1fGiByQuDVxr8LqsN4TbfKUVW7y',
      'VTpwKsrwasw7VnNf4GHMmcjNY3MR2Q81GaxDv7EyhVS8rzj5exX5b5PF6g29Szb4jrMqKSUwP2ZGnXt4',
    ],
    unconfidential: [
      'ex1qqypqxpq9qcrsszg2pvxq6rs0zqg3yyc5r30d03',
      'Q7wegLt2qMGhm28vch6VTzvpzs8KXvs4X7',
      'GsrnxPWr46vw3DdNB96kjk2ffnVLjqHJLc',
    ],
  ),
  AppNetwork.testnet: (
    bitcoin: [
      'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx',
      'mipcBbFg9gMiCh81Kj8tqqdgoZub1ZJRfn',
      '2N3vVYSK5XRgVSGWy21PnsRmBUywSQNdCsf',
    ],
    liquid: [
      'tlq1qqwtkjl78rdjv7w3l6y5nvgc4w45f0txnx3kytfqwnpt5pgveruuh98j7x0yw77k2pfa3ggrz6j6vkpzz0grs75zc9ku97z6p6',
      'vtS9oGwj6XuPE6vGfR7EcKNSkWsjyDeoBeyNfShtjNn6y3jZ2C5Q83avjefwkCkEAHTR5H8RnDVZPQ6X',
      'vjTx85MD4YjNWSrPGqFVbRHa56VTTi5nG9UskBUpcQv1i1Qtqan9Nz4xFyJ2fyAQhzL33CxCRvcCUJbq',
    ],
    unconfidential: [
      'tex1qqypqxpq9qcrsszg2pvxq6rs0zqg3yyc5ehayn6',
      'Ffqz14cyvZYJavD76t6oHNDJnGiWc7SadE',
    ],
  ),
  AppNetwork.regtest: (
    bitcoin: ['bcrt1qqypqxpq9qcrsszg2pvxq6rs0zqg3yyc5phstwt'],
    liquid: [
      'CTEnytPypSwkVb1CE3wn4qVFmo674KWFneuNuETAVYSALbLfY1o7vQY8bzTVRET4sNN3PX5cu4hYBUwV',
      'AzpnGUZTcajQ5zquyP3rdKscuV7tyXCvsQ3WVavG4wxFRkCEX7MCTqSNwFNXSKfiihzMAqmoivAwtcXd',
    ],
    unconfidential: ['ert1qqypqxpq9qcrsszg2pvxq6rs0zqg3yyc5er94st'],
  ),
};

ParsedPaymentRequest _parse(
  String input, {
  AppNetwork network = AppNetwork.mainnet,
}) => parsePaymentRequest(input, network: network);

QrValidationErrorCode? _errorOf(ParsedPaymentRequest request) =>
    switch (request) {
      InvalidPaymentRequest(:final error) => error,
      ValidPaymentRequest() => null,
    };

void main() {
  group('a valid request', () {
    test('carries everything the send form needs', () {
      final request = _parse(
        'LIQUIDNETWORK:${_liquid.toUpperCase()}'
        '?ASSETID=$usdtAssetId&AMOUNT=12.5&LABEL=Caf%C3%A9&message=a+b',
      );

      expect(request, isA<ValidPaymentRequest>());
      request as ValidPaymentRequest;
      expect(
        request.canonical,
        'liquidnetwork:$_liquid'
        '?assetid=$usdtAssetId&amount=12.5&label=Caf%C3%A9&message=a+b',
      );
      expect(request.address, _liquid);
      expect(request.network, PaymentNetwork.liquid);
      expect(request.asset, Asset.usdt);
      expect(request.requestedAsset, Asset.usdt);
      expect(request.amount, BigInt.from(1250000000));
      expect(request.label, 'Café');
      expect(request.message, 'a b');
      expect(request.hasParameters, isTrue);
    });

    test('a bare address asks for no asset, so a picked token stays', () {
      final bare = _parse(_liquid) as ValidPaymentRequest;
      final scheme = _parse('liquidnetwork:$_liquid') as ValidPaymentRequest;
      final request = _parse('$_liquid?amount=1') as ValidPaymentRequest;

      expect(bare.requestedAsset, isNull);
      expect(scheme.requestedAsset, isNull);
      expect(request.requestedAsset, Asset.lbtc, reason: 'the Liquid coin');
      expect(
        (_parse('$_bitcoin?label=x') as ValidPaymentRequest).requestedAsset,
        Asset.btc,
      );
    });

    test('a plain address with a query pays the address alone', () {
      final request = _parse('$_bitcoin?amount=0.001') as ValidPaymentRequest;

      expect(request.address, _bitcoin);
      expect(request.network, PaymentNetwork.bitcoin);
      expect(request.amount, BigInt.from(100000));
    });
  });

  group('the network the app runs on', () {
    for (final network in AppNetwork.values) {
      final addresses = _addresses[network]!;

      test('${network.name}: its Bitcoin and confidential Liquid addresses '
          'are payable', () {
        for (final address in addresses.bitcoin) {
          final request = _parse(address, network: network);
          expect(
            request,
            isA<ValidPaymentRequest>().having(
              (r) => r.network,
              'network',
              PaymentNetwork.bitcoin,
            ),
            reason: address,
          );
        }
        for (final address in addresses.liquid) {
          final request = _parse(address, network: network);
          expect(
            request,
            isA<ValidPaymentRequest>().having(
              (r) => r.network,
              'network',
              PaymentNetwork.liquid,
            ),
            reason: address,
          );
        }
      });

      test('${network.name}: an unconfidential Liquid address is refused: '
          'a Liquid send blinds its outputs', () {
        for (final address in addresses.unconfidential) {
          expect(
            _errorOf(_parse(address, network: network)),
            QrValidationErrorCode.liquidInvalid,
            reason: address,
          );
        }
      });

      test('${network.name}: the addresses of the other networks are '
          'refused, as the address of their chain', () {
        for (final other in AppNetwork.values.where((n) => n != network)) {
          final theirs = _addresses[other]!;
          // Bitcoin testnet and regtest share their base58 prefixes.
          final sharedBase58 =
              network != AppNetwork.mainnet && other != AppNetwork.mainnet;
          for (final address in theirs.bitcoin) {
            if (sharedBase58 && !RegExp(r'^[a-z]+1').hasMatch(address)) {
              continue;
            }
            expect(
              _errorOf(_parse(address, network: network)),
              QrValidationErrorCode.bitcoinInvalid,
              reason: '${other.name} $address',
            );
          }
          for (final address in theirs.liquid) {
            expect(
              _errorOf(_parse(address, network: network)),
              QrValidationErrorCode.liquidInvalid,
              reason: '${other.name} $address',
            );
          }
        }
      });
    }
  });

  group('Lightning', () {
    test('is refused in every form, with its own error', () {
      for (final input in [
        'lnbc10u1p0xlkhkpp5test',
        'LNBC10U1P0XLKHKPP5TEST',
        'lntb10u1p0xlkhkpp5test',
        'lntbs10u1p0xlkhkpp5test',
        'lnbcrt10u1p0xlkhkpp5test',
        'lnsb10u1p0xlkhkpp5test',
        'lno1qcp4256ypqpq86q2pucnq42ngssx2an9wfujqerp0y2pqun4wd68jtn00fkxzcnn9',
        'lni1qqgq4256ypqpq86q2pucnq42ngssx2an9wfujqerp0y2pqun4wd68jtn00fkxz',
        'lnr1qqgq4256ypqpq86q2pucnq42ngssx2an9wfujqerp0y2pqun4wd68jtn00fkxz',
        'lightning:lnbc10u1p0xlkhkpp5test',
        'Lightning:LNURL1DP68GURN8GHJ7UM9WFMXJCM99E3K7MF0V9CXJ0M385EKVCENXC6R2',
        'LNURL1DP68GURN8GHJ7UM9WFMXJCM99E3K7MF0V9CXJ0M385EKVCENXC6R2',
        'lnurlp://example.com/lnurlp/satoshi',
        'lnurlw://example.com/withdraw?k1=00',
        'keyauth://example.com/login?k1=00',
        'lightning:satoshi@walletofsatoshi.com',
        'bitcoin:lnbc10u1p0xlkhkpp5test',
        'bitcoin:?lightning=lnbc10u1p0xlkhkpp5test',
        'BITCOIN:?AMOUNT=1&LIGHTNING=LNBC10U1P0XLKHKPP5TEST',
        'bitcoin:?lno=lno1qcp4256ypq',
        '  lnbc10u1p0xlkhkpp5test\n',
      ]) {
        expect(
          _errorOf(_parse(input)),
          QrValidationErrorCode.lightningUnsupported,
          reason: input,
        );
      }
    });

    // Lightning is gone from the wallet: a bare user@domain is most often
    // an e-mail typed in the wrong field, and gets the error of any input
    // that is no address, not the Lightning one.
    test('an e-mail or a user@domain is no address, not Lightning', () {
      for (final input in [
        'ana@exemplo.com.br',
        'Satoshi@Example.com',
        'satoshi@walletofsatoshi.com',
        '₿satoshi@example.com',
        '  ana@exemplo.com.br\n',
      ]) {
        expect(
          _errorOf(_parse(input)),
          QrValidationErrorCode.unrecognized,
          reason: input,
        );
      }
    });

    test('a Lightning fallback in an on-chain request is ignored', () {
      final request =
          _parse('bitcoin:$_bitcoin?amount=0.001&lightning=lnbc10u1p0xlkhk')
              as ValidPaymentRequest;

      expect(request.address, _bitcoin);
      expect(request.amount, BigInt.from(100000));
    });

    test('a label with an e-mail is not a Lightning address', () {
      expect(
        _parse('bitcoin:$_bitcoin?label=ana@exemplo.com.br'),
        isA<ValidPaymentRequest>(),
      );
      expect(
        _parse('$_bitcoin?message=pay%20ana@exemplo.com'),
        isA<ValidPaymentRequest>(),
      );
    });
  });

  group('BIP21 required parameters', () {
    test('an unknown req- parameter is refused, in any case', () {
      for (final query in [
        'req-foo=1',
        'amount=1&req-foo=1',
        'REQ-FOO=1',
        'Req-Foo',
        'req-=x',
      ]) {
        expect(
          _errorOf(_parse('bitcoin:$_bitcoin?$query')),
          QrValidationErrorCode.unsupportedRequirement,
          reason: query,
        );
      }
    });

    test('other unknown parameters are ignored', () {
      for (final query in ['foo=1', 'pj=https://x.y', 'required=1', 'req=1']) {
        expect(
          _parse('bitcoin:$_bitcoin?$query'),
          isA<ValidPaymentRequest>(),
          reason: query,
        );
      }
    });
  });

  group('a refused input', () {
    test('keeps what was entered for the field, without scheme or query', () {
      final request =
          _parse('  BITCOIN:BC1Qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh?A=1 ')
              as InvalidPaymentRequest;

      expect(request.error, QrValidationErrorCode.bitcoinInvalid);
      expect(request.entered, 'BC1Qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh');
      expect((_parse('') as InvalidPaymentRequest).entered, isEmpty);
      expect(
        (_parse('lightning:lnbc1x') as InvalidPaymentRequest).entered,
        'lightning:lnbc1x',
      );
    });

    test('a scheme and an address of different chains', () {
      expect(
        _errorOf(_parse('bitcoin:$_liquid')),
        QrValidationErrorCode.bitcoinInvalid,
      );
      expect(
        _errorOf(_parse('liquid:$_bitcoin')),
        QrValidationErrorCode.liquidInvalid,
      );
    });

    test('text that is no address', () {
      for (final (input, error) in [
        ('', QrValidationErrorCode.empty),
        ('   ', QrValidationErrorCode.empty),
        ('Hello world', QrValidationErrorCode.unrecognized),
        ('HelloWorld', QrValidationErrorCode.unrecognized),
        ('https://pay.mooze.app/x', QrValidationErrorCode.unrecognized),
        ('00020126580014br.gov.bcb.pix', QrValidationErrorCode.unrecognized),
        ('?amount=1', QrValidationErrorCode.unrecognized),
        ('bitcoin:', QrValidationErrorCode.bitcoinInvalid),
        ('bitcoin:hello', QrValidationErrorCode.bitcoinInvalid),
        ('liquidnetwork:?amount=1', QrValidationErrorCode.liquidInvalid),
        ('bc1', QrValidationErrorCode.bitcoinInvalid),
        ('bc1qxyz', QrValidationErrorCode.bitcoinInvalid),
        ('lq1abc', QrValidationErrorCode.liquidInvalid),
      ]) {
        expect(_errorOf(_parse(input)), error, reason: input);
      }
    });
  });
}
