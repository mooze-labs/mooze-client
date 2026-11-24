import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';

import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';

import '../../providers/balance_provider.dart';
import '../../providers/outgoing_operations_provider.dart';
import '../../providers/send_funds/drain_provider.dart';
import '../../providers/send_funds/fee_speed_provider.dart';
import '../../providers/send_funds/partially_signed_transaction_provider.dart';
import '../../providers/send_funds/prepared_psbt_provider.dart';
import '../../providers/send_funds/selected_asset_provider.dart';
import '../../providers/send_funds/selected_network_provider.dart';
import '../../providers/send_funds/send_validation_controller.dart';
import '../../providers/send_funds/transaction_loading_provider.dart';
import 'lbtc_insufficient_funds_dialog.dart';
import 'send_flow_parts.dart';

/// The main action of the send form, pinned at the bottom of the screen.
///
/// It prepares the transaction and opens the review step. An error of the
/// preparation shows above the button.
class ReviewButton extends ConsumerWidget {
  const ReviewButton({super.key});

  static const _tag = 'ReviewButton';
  static final _log = AppLoggerService();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final validation = ref.watch(sendValidationControllerProvider);
    final isDrainTransaction = ref.watch(isDrainTransactionProvider);
    final preparationState = ref.watch(
      transactionPreparationControllerProvider,
    );
    // A send of the same wallet with an unknown outcome could be paid a
    // second time: Review stays off until the core settles it. A swap or a
    // peg of unknown outcome leaves it on.
    final wallet = ref.watch(selectedNetworkProvider) == PaymentNetwork.bitcoin
        ? ChainId.bitcoin
        : ChainId.liquid;
    final blocked =
        ref.watch(blockingOperationProvider((wallet, SpendKind.send))) != null;
    final canReview =
        validation.canProceed && !preparationState.isLoading && !blocked;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizeFadeSwitcher(
          alignment: Alignment.bottomCenter,
          child: preparationState.errorMessage != null
              ? Padding(
                  key: ValueKey(preparationState.errorMessage),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _PreparationErrorCard(
                    message: preparationState.errorMessage!,
                    onDismiss: () => ref
                        .read(transactionPreparationControllerProvider.notifier)
                        .reset(),
                  ),
                )
              : const SizedBox(key: ValueKey('none'), width: double.infinity),
        ),
        PrimaryButton(
          text: preparationState.isLoading
              ? t.wallet_send_review_preparing
              : (isDrainTransaction
                    ? t.wallet_send_review_drain
                    : t.wallet_send_review_transaction),
          onPressed: canReview ? () => _prepareTransaction(context, ref) : null,
          isEnabled: canReview,
          isLoading: preparationState.isLoading,
        ),
      ],
    );
  }

  Future<void> _prepareTransaction(BuildContext context, WidgetRef ref) async {
    final t = AppLocalizations.of(context);
    final asset = ref.read(selectedAssetProvider);
    final blockchain = ref.read(selectedNetworkProvider);

    if (asset == Asset.btc && blockchain == PaymentNetwork.bitcoin) {
      final preparationController = ref.read(
        transactionPreparationControllerProvider.notifier,
      );

      preparationController.startLoading();

      await ref
          .read(sendValidationControllerProvider.notifier)
          .validateTransaction();

      final finalValidation = ref.read(sendValidationControllerProvider);

      if (!finalValidation.canProceed || finalValidation.errors.isNotEmpty) {
        preparationController.reset();
        return;
      }

      try {
        // Fee rates that failed to load are asked for again: the network
        // may be back.
        if (ref.exists(bitcoinSendFeeEstimateProvider) &&
            ref.read(bitcoinSendFeeEstimateProvider).hasError) {
          ref.invalidate(bitcoinSendFeeEstimateProvider);
        }
        ref.invalidate(psbtProvider);

        final psbtResult = await ref.read(psbtProvider.future);

        psbtResult.fold(
          (error) async {
            final errorMessage = await _parseError(error, ref, t);
            preparationController.setError(errorMessage);
          },
          (psbt) {
            ref.read(preparedPsbtProvider.notifier).state = psbt;

            preparationController.setSuccess();
            if (!context.mounted) return;
            context.push('/send-funds/review-onchain');
          },
        );
      } on BitcoinFeeUnavailable {
        // No rate, so nothing was built: the send never goes out at a rate
        // that nobody chose.
        preparationController.setError(t.wallet_send_review_fee_unavailable);
      } catch (e) {
        _log.error(_tag, 'Bitcoin send preparation threw: $e');
        preparationController.setError(t.wallet_send_review_prepare_error);
      }
      return;
    }

    final preparationController = ref.read(
      transactionPreparationControllerProvider.notifier,
    );

    preparationController.startLoading();

    await ref
        .read(sendValidationControllerProvider.notifier)
        .validateTransaction();

    final finalValidation = ref.read(sendValidationControllerProvider);

    if (!finalValidation.canProceed || finalValidation.errors.isNotEmpty) {
      preparationController.reset();
      return;
    }

    try {
      ref.invalidate(psbtProvider);

      final psbtResult = await ref.read(psbtProvider.future);

      psbtResult.fold(
        (error) async {
          final isLbtcError = await _handleInsufficientLbtcError(
            error,
            ref,
            context,
            preparationController,
          );
          if (!isLbtcError) {
            final errorMessage = await _parseError(error, ref, t);
            preparationController.setError(errorMessage);
          }
        },
        (psbt) {
          preparationController.setSuccess();
          if (!context.mounted) return;
          context.push('/send-funds/review-simple');
        },
      );
    } catch (e) {
      // Not a typed failure of the build: the text stays in the log.
      _log.error(_tag, 'Send preparation threw: $e');
      preparationController.setError(t.wallet_send_review_prepare_error);
    }
  }

  Future<bool> _handleInsufficientLbtcError(
    WalletError error,
    WidgetRef ref,
    BuildContext context,
    dynamic preparationController,
  ) async {
    if (!_isInsufficientFundsError(error)) return false;

    final asset = ref.read(selectedAssetProvider);
    final blockchain = ref.read(selectedNetworkProvider);

    if ((asset == Asset.depix || asset == Asset.usdt) &&
        blockchain == PaymentNetwork.liquid) {
      final router = GoRouter.of(context);

      try {
        final lbtcBalanceResult = await ref.read(
          balanceProvider(Asset.lbtc).future,
        );

        final hasLbtcBalance = lbtcBalanceResult.fold(
          (error) => false,
          (balance) => balance > BigInt.zero,
        );

        if (!hasLbtcBalance) {
          preparationController.reset();
          if (!context.mounted) return true;

          final goToSwap = await LbtcInsufficientFundsDialog.show(
            context,
            asset: asset,
          );

          if (goToSwap == true) {
            router.go('/swap');
          }
          return true;
        }
      } catch (e, st) {
        // Only which copy to show: without the L-BTC balance the form shows
        // the generic insufficient funds error. Nothing was built.
        _log.caught(
          _tag,
          'L-BTC balance unreadable for the insufficient funds dialog',
          e,
          stackTrace: st,
        );
      }
    }

    return false;
  }

  /// The wallet classifies the build failure (see `liquid_spend_wallet`):
  /// the form reads its type, never its text.
  bool _isInsufficientFundsError(WalletError error) =>
      error.type == WalletErrorType.insufficientFunds ||
      error.type == WalletErrorType.insufficientFeeAsset;

  Future<String> _parseError(
    WalletError error,
    WidgetRef ref,
    AppLocalizations t,
  ) async {
    if (_isInsufficientFundsError(error)) {
      final asset = ref.read(selectedAssetProvider);
      final blockchain = ref.read(selectedNetworkProvider);

      if ((asset == Asset.depix || asset == Asset.usdt) &&
          blockchain == PaymentNetwork.liquid) {
        final assetName = asset == Asset.depix ? 'DePIX' : 'USDT';
        // The core says when the L-BTC balance cannot pay the fee, even a
        // balance above zero. The token balance is not what is short.
        if (error.type == WalletErrorType.insufficientFeeAsset) {
          return t.wallet_send_review_lbtc_insufficient_error(assetName);
        }
        try {
          final lbtcBalanceResult = await ref.read(
            balanceProvider(Asset.lbtc).future,
          );

          final hasLbtcBalance = lbtcBalanceResult.fold(
            (error) => false,
            (balance) => balance > BigInt.zero,
          );

          if (!hasLbtcBalance) {
            return t.wallet_send_review_lbtc_insufficient_error(assetName);
          }
        } catch (e, st) {
          // As above: the generic insufficient funds copy follows.
          _log.caught(
            _tag,
            'L-BTC balance unreadable for the insufficient funds copy',
            e,
            stackTrace: st,
          );
        }
      }

      return t.wallet_send_review_insufficient_error;
    }

    _log.error(_tag, 'Send preparation failed: ${error.description}');
    return t.wallet_send_review_prepare_error;
  }
}

/// The error of the last preparation attempt, with a close button.
class _PreparationErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onDismiss;

  const _PreparationErrorCard({required this.message, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: SendNotice(
        icon: PixIcons.error,
        tone: PixTone.negative,
        message: message,
        onDismiss: onDismiss,
        dismissTooltip: AppLocalizations.of(context).common_close,
      ),
    );
  }
}
