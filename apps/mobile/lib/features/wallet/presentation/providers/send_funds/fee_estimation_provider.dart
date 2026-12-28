import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';

import '../wallet_provider.dart';
import 'clean_address_provider.dart';
import 'amount_provider.dart';
import 'selected_asset_provider.dart';
import 'selected_network_provider.dart';
import 'drain_provider.dart';
import 'fee_speed_provider.dart';
import 'send_validation_controller.dart';

class FeeEstimation {
  /// The network fee the wallet pays, in L-BTC sats (sats on Bitcoin).
  /// Zero for a PayJoin: SideSwap's L-BTC pays it.
  final BigInt fees;

  /// SideSwap's fee in the sent asset, for a PayJoin; `null` otherwise.
  final BigInt? assetFee;
  final bool isEstimating;
  final String? errorMessage;

  FeeEstimation({
    required this.fees,
    this.assetFee,
    this.isEstimating = false,
    this.errorMessage,
  });

  FeeEstimation.initial()
    : fees = BigInt.zero,
      assetFee = null,
      isEstimating = false,
      errorMessage = null;

  FeeEstimation.loading()
    : fees = BigInt.zero,
      assetFee = null,
      isEstimating = true,
      errorMessage = null;

  FeeEstimation.error(String message)
    : fees = BigInt.zero,
      assetFee = null,
      isEstimating = false,
      errorMessage = message;

  FeeEstimation copyWith({
    BigInt? fees,
    BigInt? assetFee,
    bool? isEstimating,
    String? errorMessage,
  }) {
    return FeeEstimation(
      fees: fees ?? this.fees,
      assetFee: assetFee ?? this.assetFee,
      isEstimating: isEstimating ?? this.isEstimating,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }

  bool get hasError => errorMessage != null;

  /// True when the fee is paid in the sent asset through SideSwap.
  bool get paysFeeInAsset => !hasError && assetFee != null;

  bool get isValid => !hasError && (fees > BigInt.zero || assetFee != null);

  /// No fee rate for a Bitcoin send ([BitcoinFeeUnavailable]): nothing was
  /// built.
  static const feeUnavailable = 'FEE_UNAVAILABLE';

  /// The core could not build the send because the L-BTC balance does not
  /// cover the network fee. The amount itself may be fully covered.
  static const insufficientFeeAsset = 'INSUFFICIENT_FEE_ASSET';

  /// Any other failure. Its text stays in the log: the form shows its own
  /// copy, never the core's or the wallet's text.
  static const failed = 'FEE_ESTIMATION_FAILED';
}

const _tag = 'FeeEstimation';

/// How long the fee estimate waits for the form to stop changing before it
/// builds the send.
///
/// The core builds one send at a time, and a build cannot be called off
/// once it starts. With a build per key, the estimate of the amount the
/// user meant waited for the builds of every amount typed on the way.
final feeEstimateDebounceProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 300),
);

final feeEstimationProvider = FutureProvider<FeeEstimation>((ref) async {
  final log = AppLoggerService();
  final destination = ref.watch(cleanAddressProvider);
  final asset = ref.watch(selectedAssetProvider);
  final blockchain = ref.watch(selectedNetworkProvider);
  final finalAmount = ref.watch(finalAmountProvider);
  final amount = BigInt.from(finalAmount);
  final isDrainTransaction = ref.watch(isDrainTransactionProvider);

  if (destination.isEmpty || amount <= BigInt.zero) {
    log.debug(
      _tag,
      'Skipping fee estimation: destination empty or amount zero '
      '(destination empty: ${destination.isEmpty})',
    );
    return FeeEstimation.initial();
  }

  // Only whether the checks block the estimate, not their whole state: the
  // checks read this estimate and then store their result, and watching
  // that result rebuilt the send once more after every check.
  final blocked = ref.watch(
    sendValidationControllerProvider.select((s) => s.blocksFeeEstimate),
  );
  if (blocked) {
    log.debug(_tag, 'Skipping fee estimation: the form has an input error');
    return FeeEstimation.initial();
  }

  // Every ref call comes before the first await. An edit during an await
  // marks this run outdated, and in a debug build a ref call then throws:
  // the error reached the checks waiting for this estimate, which showed
  // it as a balance error.
  final debounce = ref.watch(feeEstimateDebounceProvider);
  final walletControllerFuture = ref.watch(walletControllerProvider.future);
  // The same rate as the send, so the balance check counts its fee.
  final feeRateFuture = ref.watch(bitcoinSendFeeRateProvider.future);
  var superseded = false;
  ref.onDispose(() => superseded = true);

  // A newer edit rebuilds this provider and drops this run before it
  // reaches the core. MAX is one tap, with no typing to wait for.
  if (debounce > Duration.zero && !isDrainTransaction) {
    await Future<void>.delayed(debounce);
    if (superseded) return FeeEstimation.initial();
  }

  log.debug(
    _tag,
    'Estimating fees — asset: ${asset.ticker}, '
    'blockchain: ${blockchain.name}, isDrain: $isDrainTransaction',
  );

  final walletControllerResult = await walletControllerFuture;
  final double? feeRateSatPerVByte;
  try {
    feeRateSatPerVByte = await feeRateFuture;
  } on BitcoinFeeUnavailable {
    log.warning(_tag, 'Fee estimation skipped: no Bitcoin fee rate');
    return FeeEstimation.error(FeeEstimation.feeUnavailable);
  }

  return walletControllerResult.fold(
    (error) {
      log.error(
        _tag,
        'Wallet controller unavailable for fee estimation: ${error.description}',
      );
      return FeeEstimation.error(FeeEstimation.failed);
    },
    (controller) async {
      try {
        final psbtResult =
            isDrainTransaction
                ? await controller
                    .beginDrainTransaction(
                      destination: destination,
                      asset: asset,
                      blockchain: blockchain,
                      amount: amount,
                      feeRateSatPerVByte: feeRateSatPerVByte,
                    )
                    .run()
                : await controller
                    .beginNewTransaction(
                      destination: destination,
                      asset: asset,
                      blockchain: blockchain,
                      amount: amount,
                      feeRateSatPerVByte: feeRateSatPerVByte,
                    )
                    .run();

        return psbtResult.fold(
          (error) {
            final errorLower = error.description.toLowerCase();
            // The core's `InsufficientFeeAsset`: the fee is short, not the
            // amount. The wallet types it apart from a short balance.
            if (error.type == WalletErrorType.insufficientFeeAsset ||
                errorLower.contains('insufficient l-btc')) {
              log.warning(
                _tag,
                'Fee estimation failed: not enough L-BTC for the fee — raw: $error',
              );
              return FeeEstimation.error(FeeEstimation.insufficientFeeAsset);
            }

            if (error.type == WalletErrorType.insufficientFunds ||
                errorLower.contains('insufficient') ||
                errorLower.contains('not enough')) {
              log.warning(
                _tag,
                'Fee estimation failed: insufficient funds — raw: $error',
              );
              return FeeEstimation.error('INSUFFICIENT_FUNDS');
            }

            if (errorLower.contains('selftransfer') ||
                errorLower.contains('self transfer') ||
                errorLower.contains('self-transfer')) {
              log.warning(
                _tag,
                'Fee estimation failed: self-transfer not supported — raw: $error',
              );
              return FeeEstimation.error('SELF_TRANSFER');
            }

            if (errorLower.contains('unrecognized input type') ||
                errorLower.contains('invalid address') ||
                errorLower.contains('invalid input') ||
                errorLower.contains('destination is not valid') ||
                errorLower.contains('invalid destination')) {
              log.warning(
                _tag,
                'Fee estimation failed: invalid address — raw: $error',
              );
              return FeeEstimation.error('INVALID_ADDRESS');
            }

            if (errorLower.contains('cannot drain while') ||
                errorLower.contains('pending payments')) {
              log.warning(
                _tag,
                'Fee estimation failed: pending payments — raw: $error',
              );
              return FeeEstimation.error('PENDING_PAYMENTS');
            }

            log.error(_tag, 'Fee estimation failed with unknown error: $error');
            return FeeEstimation.error(FeeEstimation.failed);
          },
          (psbt) {
            log.info(
              _tag,
              'Fee estimation successful — asset: ${asset.ticker}',
            );
            return FeeEstimation(
              fees: psbt.networkFees,
              assetFee: switch (psbt) {
                PreparedStablecoinTransaction(:final assetFee) => assetFee,
                _ => null,
              },
            );
          },
        );
      } catch (e, stackTrace) {
        log.critical(
          _tag,
          'Unexpected error during fee estimation',
          error: e,
          stackTrace: stackTrace,
        );
        return FeeEstimation.error(FeeEstimation.failed);
      }
    },
  );
});

final currentFeeEstimationProvider = StateProvider<FeeEstimation>((ref) {
  final asyncFee = ref.watch(feeEstimationProvider);

  return asyncFee.when(
    data: (feeEstimation) => feeEstimation,
    loading: () => FeeEstimation.loading(),
    error: (_, _) => FeeEstimation.error(FeeEstimation.failed),
  );
});
