import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart' show PixFeeDto;
import 'package:mooze_mobile/infra/core/core_sync_helpers.dart';

import 'referral_provider.dart';

/// Fee breakdown from mooze-core for a deposit in cents, with or without
/// the referral discount, whatever the user has.
///
/// The fee screen shows both. The core computes the fees at once, so the
/// value is there from the first frame.
final pixFeeQuoteProvider = FutureProvider.autoDispose
    .family<PixFeeDto, ({int amountInCents, bool hasReferral})>(
      (ref, quote) => CoreSyncHelpers.instance.pixFee(
        amountInCents: quote.amountInCents,
        hasReferral: quote.hasReferral,
      ),
    );

/// Fee breakdown from mooze-core for a deposit amount in cents, with the
/// referral discount if the user has one.
///
/// The screens show its fees as they are: the tiers, the rates and the
/// rounding to cents all run in mooze-core (`pixFee`).
final pixFeeProvider = FutureProvider.autoDispose.family<PixFeeDto, int>((
  ref,
  depositAmount,
) async {
  final hasReferral = await ref.read(hasReferralProvider.future);
  return ref.read(
    pixFeeQuoteProvider((
      amountInCents: depositAmount,
      hasReferral: hasReferral,
    )).future,
  );
});

/// BRL left after fees, for a deposit in cents.
final discountedFeesDepositProvider = FutureProvider.autoDispose
    .family<double, int>((ref, depositAmount) async {
      final fee = await ref.read(pixFeeProvider(depositAmount).future);
      return fee.discountedAmount;
    });
