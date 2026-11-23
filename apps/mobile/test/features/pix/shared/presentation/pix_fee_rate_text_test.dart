import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/pix_fee_rate_text.dart';

void main() {
  test('a rate keeps its three decimals and drops the zeros it lacks', () {
    expect(pixFeeRateText(2.975), '2,975');
    expect(pixFeeRateText(3.5), '3,5');
    expect(pixFeeRateText(3), '3');
    expect(pixFeeRateText(2.55), '2,55');
    expect(pixFeeRateText(10), '10');
    expect(pixFeeRateText(0.5), '0,5');
  });

  // The referral rate is the base rate times 0,85 in floating point.
  test('a rate a hair off a thousandth reads that thousandth', () {
    expect(pixFeeRateText(3.5 * 0.85), '2,975');
    expect(pixFeeRateText(2.975 - 1e-12), '2,975');
    expect(pixFeeRateText(2.975 + 1e-12), '2,975');
    expect(pixFeeRateText(3 * 0.85), '2,55');
  });

  test('a rate shows at least the decimals asked for', () {
    expect(pixFeeRateText(3.5, minDecimals: 2), '3,50');
    expect(pixFeeRateText(3, minDecimals: 2), '3,00');
    expect(pixFeeRateText(2.975, minDecimals: 2), '2,975');
    expect(pixFeeRateText(2.55, minDecimals: 3), '2,550');
    expect(pixFeeRateText(2.975, minDecimals: 3), '2,975');
  });
}
