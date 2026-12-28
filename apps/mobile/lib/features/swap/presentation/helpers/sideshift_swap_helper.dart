import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';

import '../providers/sideshift_swap_execution_provider.dart';
import '../providers/sideshift_swap_quote_controller.dart';
import '../screens/swap_success_screen.dart';
import '../widgets/sideshift_swap_confirm_sheet.dart';
import 'sideshift_swap_error_text.dart';

/// Opens the confirm sheet of a swap through SideShift and shows its
/// outcome, as the peg helper does for a peg.
class SideshiftSwapHelper {
  SideshiftSwapHelper(this.context, this.ref);

  final BuildContext context;
  final WidgetRef ref;

  /// Opens the sheet on the quote of [request], the amount of the swap
  /// screen. [onSuccess] runs once the deposit left, [onError] after any
  /// other end of a confirmed swap.
  Future<void> executeSwap({
    required SideshiftSwapQuoteRequest request,
    VoidCallback? onSuccess,
    VoidCallback? onError,
  }) async {
    ref
        .read(analyticsProvider)
        .track(
          const AnalyticsEvent('swap_review_opened', {
            'swap_type': sideshiftSwapType,
          }),
        );

    final confirmation = await SideshiftSwapConfirmSheet.show(
      context,
      request: request,
      // The deposit is paid in a provider that outlives the sheet and this
      // screen.
      onConfirm: (quote) => ref
          .read(sideshiftSwapExecutionProvider.notifier)
          .run(SideshiftSwapOrder.of(quote)),
    );
    if (confirmation == null) return;

    final quote = confirmation.quote;
    confirmation.result.match(
      (failure) {
        if (sideshiftSwapOutcomeUnknown(failure.code)) {
          _showUnknown();
        } else {
          _showError(failure);
        }
        onError?.call();
      },
      (result) {
        // Never offered again: the deposit may be on the network.
        if (result.outcomeUnknown) {
          _showUnknown();
          onError?.call();
          return;
        }
        if (context.mounted) {
          // The deposit left; the home list follows the swap to its end.
          SwapSuccessScreen.show(
            context,
            fromAsset: quote.pair.from,
            toAsset: quote.pair.to,
            amountSent: quote.depositUnits / 100000000,
            amountReceived: quote.settleUnits / 100000000,
            txid: result.txid ?? '',
          );
        }
        onSuccess?.call();
      },
    );
  }

  void _showUnknown() {
    if (!context.mounted) return;
    AppSnackBar.warning(
      context,
      AppLocalizations.of(context).swap_sideshift_unknown_body,
    );
  }

  void _showError(CrossChainFailure failure) {
    if (!context.mounted) return;
    AppSnackBar.error(
      context,
      sideshiftSwapErrorText(AppLocalizations.of(context), failure),
    );
  }
}
