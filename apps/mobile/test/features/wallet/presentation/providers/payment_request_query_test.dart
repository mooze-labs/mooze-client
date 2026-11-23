import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_detection_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/qr_validation_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

const _liquid =
    'lq1qqw0j4k82lz2eek432qgm59v9ru4qz436rrlkc7j0hd69nfujhz5z2d4nv620upes7u949hhw2r97vcsvp7e3kkvm9tx0edq6t';
const _bitcoin = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';
const _unknown =
    '1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f809';

/// A payment request and what validation must make of it: `null` for valid.
typedef _Vector = (String uri, QrValidationErrorCode? error);

final List<_Vector> _vectors = [
  // Liquid, valid.
  ('liquidnetwork:$_liquid', null),
  ('liquidnetwork:$_liquid?amount=0.001', null),
  ('liquidnetwork:$_liquid?amount=0.001&assetid=$lbtcAssetId', null),
  ('liquidnetwork:$_liquid?amount=0.001&assetid=$usdtAssetId', null),
  ('liquidnetwork:$_liquid?amount=10&assetid=$depixAssetId', null),
  ('liquidnetwork:$_liquid?assetid=${usdtAssetId.toUpperCase()}', null),
  ('liquidnetwork:$_liquid?ASSETID=$usdtAssetId&Amount=1', null),
  ('liquid:$_liquid?assetid=$usdtAssetId&amount=12.5', null),
  ('liquidnetwork:$_liquid?amount=0.00000001', null),
  ('liquidnetwork:$_liquid?amount=21000000', null),
  ('liquidnetwork:$_liquid?amount=%31', null),
  // Liquid, asset not supported.
  (
    'liquidnetwork:$_liquid?amount=1&assetid=$_unknown',
    QrValidationErrorCode.unsupportedAsset,
  ),
  (
    'liquidnetwork:$_liquid?assetid=${_unknown.substring(1)}',
    QrValidationErrorCode.unsupportedAsset,
  ),
  (
    'liquidnetwork:$_liquid?assetid=${_unknown}a',
    QrValidationErrorCode.unsupportedAsset,
  ),
  (
    'liquidnetwork:$_liquid?assetid=unknownassetid123',
    QrValidationErrorCode.unsupportedAsset,
  ),
  ('liquidnetwork:$_liquid?assetid=', QrValidationErrorCode.unsupportedAsset),
  (
    'liquidnetwork:$_liquid?assetid=$btcAssetId',
    QrValidationErrorCode.unsupportedAsset,
  ),
  (
    '$_liquid?assetid=$_unknown&amount=1',
    QrValidationErrorCode.unsupportedAsset,
  ),
  // Liquid, amount not valid.
  (
    'liquidnetwork:$_liquid?amount=0.123456789',
    QrValidationErrorCode.invalidAmount,
  ),
  ('liquidnetwork:$_liquid?amount=1e-3', QrValidationErrorCode.invalidAmount),
  ('liquidnetwork:$_liquid?amount=-1', QrValidationErrorCode.invalidAmount),
  ('liquidnetwork:$_liquid?amount=0,5', QrValidationErrorCode.invalidAmount),
  ('liquidnetwork:$_liquid?amount=', QrValidationErrorCode.invalidAmount),
  ('liquidnetwork:$_liquid?amount=.5', QrValidationErrorCode.invalidAmount),
  ('liquidnetwork:$_liquid?amount=5.', QrValidationErrorCode.invalidAmount),
  // Zero asks for no amount: the user types one.
  ('liquidnetwork:$_liquid?amount=0', null),
  ('liquidnetwork:$_liquid?amount= 1', QrValidationErrorCode.invalidAmount),
  (
    'liquidnetwork:$_liquid?amount=1&amount=2',
    QrValidationErrorCode.liquidFormatError,
  ),
  // Bitcoin.
  ('bitcoin:$_bitcoin', null),
  ('bitcoin:$_bitcoin?amount=0.001', null),
  ('BITCOIN:$_bitcoin?AMOUNT=0.001', null),
  ('bitcoin:$_bitcoin?label=Caf%C3%A9&message=a+b', null),
  (
    'bitcoin:$_bitcoin?amount=0.001&assetid=$usdtAssetId',
    QrValidationErrorCode.unsupportedAsset,
  ),
  ('bitcoin:$_bitcoin?amount=1e-3', QrValidationErrorCode.invalidAmount),
  ('bitcoin:$_bitcoin?amount=0.123456789', QrValidationErrorCode.invalidAmount),
  ('$_bitcoin?amount=-1', QrValidationErrorCode.invalidAmount),
  // BIP21: a `req-` parameter is a condition of the payment. Mooze knows
  // none, so the request is refused; other unknown parameters are ignored.
  (
    'bitcoin:$_bitcoin?amount=1&req-foo=1',
    QrValidationErrorCode.unsupportedRequirement,
  ),
  ('bitcoin:$_bitcoin?REQ-Foo=1', QrValidationErrorCode.unsupportedRequirement),
  ('bitcoin:$_bitcoin?req-=1', QrValidationErrorCode.unsupportedRequirement),
  ('$_bitcoin?req-pj=1', QrValidationErrorCode.unsupportedRequirement),
  (
    'liquidnetwork:$_liquid?assetid=$usdtAssetId&req-x',
    QrValidationErrorCode.unsupportedRequirement,
  ),
  ('bitcoin:$_bitcoin?foo=1&pj=https://example.com', null),
  ('bitcoin:$_bitcoin?request-id=1', null),
  // A Lightning fallback in a BIP21 request: paid on-chain. With no
  // address, the request is Lightning only.
  ('bitcoin:$_bitcoin?amount=0.001&lightning=lnbc10u1p0xlkhk', null),
  (
    'bitcoin:?amount=0.001&lightning=lnbc10u1p0xlkhk',
    QrValidationErrorCode.lightningUnsupported,
  ),
  ('bitcoin:?lno=lno1qcp4256ypq', QrValidationErrorCode.lightningUnsupported),
];

void main() {
  group('payment request vectors', () {
    test(
      'there are at least 30',
      () => expect(_vectors.length, greaterThanOrEqualTo(30)),
    );

    for (final (uri, error) in _vectors) {
      test(
        uri.length > 90
            ? '${uri.substring(0, 40)}…${uri.substring(uri.length - 40)}'
            : uri,
        () {
          final result = QrValidationService.validateQrData(uri);
          expect(result.isValid, error == null, reason: '${result.errorCode}');
          expect(result.errorCode, error);
        },
      );
    }
  });

  group('decimal amounts', () {
    test('convert to base units without floating point', () {
      expect(parseDecimalAmount('0.001'), BigInt.from(100000));
      expect(parseDecimalAmount('1'), BigInt.from(100000000));
      expect(parseDecimalAmount('0.00000001'), BigInt.one);
      expect(parseDecimalAmount('12.5'), BigInt.from(1250000000));
      expect(
        parseDecimalAmount('0.29'),
        BigInt.from(29000000),
        reason: '0.29 * 1e8 is 28999999.999… in floating point',
      );
      expect(
        parseDecimalAmount('21000000.00000000'),
        BigInt.parse('2100000000000000'),
      );
      expect(parseDecimalAmount('0'), BigInt.zero);
    });

    test('refuse anything that is not a plain decimal', () {
      for (final text in [
        '',
        '-1',
        '1e-3',
        '0,5',
        '.5',
        '5.',
        ' 1',
        '1 ',
        '0.123456789',
        '0x10',
        '+1',
      ]) {
        expect(parseDecimalAmount(text), isNull, reason: text);
      }
    });
  });

  group('the query of a request', () {
    test('resolves the asset and the amount', () {
      final query = parsePaymentQuery(
        'ASSETID=${usdtAssetId.toUpperCase()}&amount=2.5&label=a+b',
        liquid: true,
      ).getOrElse((_) => throw StateError('invalid'));
      expect(query.asset, Asset.usdt);
      expect(query.amount, BigInt.from(250000000));
      expect(query.label, 'a b');
    });

    test('names no asset when the request names none', () {
      final query = parsePaymentQuery(
        'amount=1',
        liquid: true,
      ).getOrElse((_) => throw StateError('invalid'));
      expect(query.asset, isNull);
    });

    test('a zero amount is no amount', () {
      final query = parsePaymentQuery(
        'amount=0.0',
        liquid: false,
      ).getOrElse((_) => throw StateError('invalid'));
      expect(query.amount, isNull);
    });
  });

  group('amount detection', () {
    test('an unknown asset id yields no asset and no amount, not L-BTC', () {
      final result = AmountDetectionService.detectAmount(
        'liquidnetwork:$_liquid?amount=0.001&assetid=$_unknown',
      );
      expect(result.asset, isNull);
      expect(result.hasAmount, isFalse);
    });

    test('an uppercase USDt id is USDt, with its exact amount', () {
      final result = AmountDetectionService.detectAmount(
        'liquidnetwork:$_liquid?amount=0.29&ASSETID=${usdtAssetId.toUpperCase()}',
      );
      expect(result.asset, Asset.usdt);
      expect(result.amountInSats, 29000000);
    });
  });
}
