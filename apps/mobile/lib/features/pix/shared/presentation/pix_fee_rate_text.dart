/// A Pix fee rate of mooze-core as text, without the percent sign: 2.975
/// is "2,975".
///
/// The rates of the core are whole thousandths of a percent, so three
/// decimals hold every one of them: two would show the referral rate of
/// 2,975% as 2,97%. The zeros past [minDecimals] that the rate does not need
/// are dropped: 3.5 is "3,5", or "3,50" with two.
///
/// The comma stays in every app language, like the reais next to the rate.
String pixFeeRateText(double percent, {int minDecimals = 0}) {
  var text = percent.toStringAsFixed(3);
  final point = text.indexOf('.');
  while (text.length - point - 1 > minDecimals && text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  return text.replaceAll('.', ',');
}
