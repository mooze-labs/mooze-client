/// Bitcoin fee rates of the wallet's own chain backend (the Electrum servers
/// or the user's node), in whole sat/vB rounded up.
class BitcoinFeeRates {
  const BitcoinFeeRates({
    required this.lowSatPerVByte,
    required this.mediumSatPerVByte,
    required this.fastSatPerVByte,
  });

  /// The rate to confirm within about a day (144 blocks, else 25 or 12).
  final int lowSatPerVByte;

  /// The rate to confirm within 3 to 6 blocks.
  final int mediumSatPerVByte;

  /// The rate to confirm within 1 or 2 blocks.
  final int fastSatPerVByte;
}
