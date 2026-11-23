import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/fee_speed_selector.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import 'selected_asset_provider.dart';
import 'selected_network_provider.dart';

final feeSpeedProvider = StateProvider<FeeSpeed>((ref) => FeeSpeed.medium);

/// The fee rate that the user set for a Bitcoin on-chain send, in sat/vB,
/// with tenths, such as 0.5. Null while a speed of [feeSpeedProvider]
/// applies.
final customFeeRateProvider = StateProvider<double?>((ref) => null);

/// No fee rate for a Bitcoin on-chain send: no fee source answered, and the
/// user set no custom rate. The send waits: the wallet never picks a rate
/// on its own.
class BitcoinFeeUnavailable implements Exception {
  const BitcoinFeeUnavailable();

  @override
  String toString() => 'BitcoinFeeUnavailable: no fee source answered';
}

/// The fee rates of a Bitcoin on-chain send, from the first source that
/// answers: the public fee APIs, then the wallet's own chain backend.
///
/// Fetched once per send form: the speeds on screen are the rates the send
/// uses. Fails with [BitcoinFeeUnavailable] when no source answers;
/// invalidate it to ask again.
final bitcoinSendFeeEstimateProvider = FutureProvider<BitcoinFeeEstimate>((
  ref,
) async {
  final estimate = await ref
      .watch(bitcoinFeeServiceProvider)
      .fetchFeeEstimate();
  if (estimate == null) throw const BitcoinFeeUnavailable();
  return estimate;
});

/// The fee rate of a Bitcoin on-chain send, in sat/vB: the custom rate, or
/// the rate of the selected speed.
///
/// The fee estimate of the form and the transaction both use it, so the
/// balance check counts the fee that the send pays. Null for other sends.
/// Fails with [BitcoinFeeUnavailable] when there is no rate, so nothing is
/// built: a Bitcoin send never goes out at a rate that nobody chose.
final bitcoinSendFeeRateProvider = FutureProvider<double?>((ref) async {
  final asset = ref.watch(selectedAssetProvider);
  final blockchain = ref.watch(selectedNetworkProvider);
  if (asset != Asset.btc || blockchain != PaymentNetwork.bitcoin) return null;

  final custom = ref.watch(customFeeRateProvider);
  if (custom != null) return custom;

  final speed = ref.watch(feeSpeedProvider);
  final estimate = await ref.watch(bitcoinSendFeeEstimateProvider.future);
  return switch (speed) {
    FeeSpeed.low => estimate.lowFeeSatPerVByte,
    FeeSpeed.medium => estimate.mediumFeeSatPerVByte,
    FeeSpeed.fast => estimate.fastFeeSatPerVByte,
  }.toDouble();
});
