import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/fee_speed_selector.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart' as core;
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';

import '../../di/providers/peg_providers.dart';
import '../../domain/entities/peg.dart';
import '../../domain/entities/peg_error.dart';
import '../../domain/usecases/peg_orchestrator.dart';
import '../providers/peg_execution_provider.dart';
import '../screens/swap_success_screen.dart';
import '../widgets/btc_lbtc_confirm_bottom_sheet.dart';


class PegSwapHelper {
  PegSwapHelper(this.context, this.ref);

  final BuildContext context;
  final WidgetRef ref;

  /// Opens the confirm sheet on [quote], the live quote of the swap screen,
  /// priced with [feeEstimate] at [feeSpeed] for a peg-in.
  Future<void> executeSwap({
    required BigInt amount,
    required core.Asset fromAsset,
    required core.Asset toAsset,
    required PegQuote quote,
    BitcoinFeeEstimate? feeEstimate,
    FeeSpeed? feeSpeed,
    bool drain = false,
    String? externalBitcoinAddress,
    VoidCallback? onSuccess,
    VoidCallback? onError,
  }) async {
    final direction =
        fromAsset == core.Asset.btc ? PegDirection.pegIn : PegDirection.pegOut;

    final orchestrator = ref.read(pegOrchestratorProvider);
    final analytics = ref.read(analyticsProvider);
    final properties = <String, Object>{'swap_type': direction.isPegIn ? 'peg_in' : 'peg_out'};
    analytics.track(AnalyticsEvent('swap_review_opened', properties));

    // The quote the user confirmed: another fee speed prices it again.
    var confirmed = quote;
    final result = await BtcLbtcConfirmBottomSheet.show(
      context,
      amount: amount,
      isPegIn: direction.isPegIn,
      orchestrator: orchestrator,
      quote: quote,
      feeEstimate: feeEstimate,
      feeSpeed: feeSpeed,
      drain: drain,
      // The peg runs and records its row, tracker and balances in a
      // provider that outlives the sheet and this screen.
      onConfirm: (feeRateSatPerVByte, quote) {
        confirmed = quote;
        return ref
            .read(pegExecutionProvider.notifier)
            .run(
              orchestrator,
              PegTerms(
                direction: direction,
                amountSat: quote.amountSat,
                estimatedReceiveSat: quote.estimatedReceiveSat,
                feeRateSatPerVByte: feeRateSatPerVByte,
                drain: drain,
                externalPayoutAddress: externalBitcoinAddress,
              ),
            );
      },
    );
    if (result == null) return;

    result.match(
      (error) {
        _showError(error);
        onError?.call();
      },
      (execution) {
        if (execution.outcomeUnknown) {
          _showUnknown();
          onError?.call();
          return;
        }
        if (context.mounted) {
          SwapSuccessScreen.show(
            context,
            fromAsset: fromAsset,
            toAsset: toAsset,
            amountSent: confirmed.amountSat.toDouble() / 100000000,
            amountReceived:
                confirmed.estimatedReceiveSat.toDouble() / 100000000,
            txid: execution.fundingTxId,
          );
        }
        onSuccess?.call();
      },
    );
  }

  /// The deposit may be on the network: the row in the home list follows
  /// it, and no new peg should start.
  void _showUnknown() {
    if (!context.mounted) return;
    AppSnackBar.warning(context, AppLocalizations.of(context).peg_unknown_body);
  }

  void _showError(PegError error) {
    if (!context.mounted) return;
    if (error is PegUnknownOutcome) {
      _showUnknown();
      return;
    }
    final message = error is PegAddressMismatch
        ? AppLocalizations.of(context).peg_address_mismatch_body
        : error.message;
    AppSnackBar.error(context, message);
  }
}
