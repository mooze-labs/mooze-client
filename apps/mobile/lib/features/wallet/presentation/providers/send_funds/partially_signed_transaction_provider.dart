import 'package:fpdart/fpdart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/wallet_provider.dart';

import 'clean_address_provider.dart';
import 'amount_provider.dart';
import 'selected_asset_provider.dart';
import 'selected_network_provider.dart';
import 'drain_provider.dart';
import 'fee_speed_provider.dart';

/// The send built for review. A failure keeps its [WalletError] type: the
/// screens show its localized text, never the core's.
final psbtProvider =
    FutureProvider<Either<WalletError, PartiallySignedTransaction>>((
      ref,
    ) async {
      // Every ref call comes before the first await: an edit during an
      // await marks this run outdated, and a ref call then throws in a
      // debug build.
      final walletControllerFuture = ref.read(walletControllerProvider.future);
      final destination = ref.watch(cleanAddressProvider);
      final asset = ref.watch(selectedAssetProvider);
      final blockchain = ref.watch(selectedNetworkProvider);
      final finalAmount = ref.watch(finalAmountProvider);
      final amount = BigInt.from(finalAmount);
      final isDrainTransaction = ref.watch(isDrainTransactionProvider);
      final feeRateFuture = ref.watch(bitcoinSendFeeRateProvider.future);

      final walletController = await walletControllerFuture;
      final feeRateSatPerVByte = await feeRateFuture;

      return walletController.match(
        (error) => Either<WalletError, PartiallySignedTransaction>.left(error),
        (controller) {
          if (isDrainTransaction) {
            return controller
                .beginDrainTransaction(
                  destination: destination,
                  asset: asset,
                  blockchain: blockchain,
                  amount: amount,
                  feeRateSatPerVByte: feeRateSatPerVByte,
                )
                .run();
          } else {
            return controller
                .beginNewTransaction(
                  destination: destination,
                  asset: asset,
                  blockchain: blockchain,
                  amount: amount,
                  feeRateSatPerVByte: feeRateSatPerVByte,
                )
                .run();
          }
        },
      );
    });
