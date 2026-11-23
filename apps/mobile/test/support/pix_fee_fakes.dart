import 'package:mooze_core_bridge/mooze_core_bridge.dart' show PixFeeDto;

/// A fee breakdown as mooze-core returns it, for tests that stub the fees.
///
/// The defaults are the fixed fees of a deposit of R$ 50,00: R$ 1,00 for
/// Mooze and R$ 1,00 for the processor.
PixFeeDto fakePixFee({
  int amountInCents = 5000,
  bool fixedFee = true,
  int moozeFeeCents = 100,
  int processorFeeCents = 100,
  int referralSavingsCents = 0,
  double feeRatePercent = 3.5,
  int? activeTier = 0,
}) => PixFeeDto(
  feeRatePercent: feeRatePercent,
  feeAmount: (moozeFeeCents + (fixedFee ? processorFeeCents : 0)) / 100,
  discountedAmount: (amountInCents - moozeFeeCents - processorFeeCents) / 100,
  activeTier: activeTier,
  amountInCents: BigInt.from(amountInCents),
  fixedFee: fixedFee,
  moozeFeeCents: BigInt.from(moozeFeeCents),
  processorFeeCents: BigInt.from(processorFeeCents),
  referralSavingsCents: BigInt.from(referralSavingsCents),
);
