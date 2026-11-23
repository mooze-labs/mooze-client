import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/routes.dart';
import 'package:mooze_mobile/shared/widgets.dart';

import '../providers/send_execution_provider.dart';
import '../providers/send_funds/send_form_session.dart';
import '../screens/send_funds/send_outcome_unknown_screen.dart';
import '../screens/send_funds/transaction_sent_screen.dart';

/// Shows the outcome of a send whose review went away before it arrived:
/// the sent screen, the outcome-unknown screen, or the error. A success
/// clears the form, as the review would have.
///
/// While the review is on screen it shows the outcome itself and marks it
/// handled, so this listener stays quiet.
class SendOutcomeListener extends ConsumerStatefulWidget {
  const SendOutcomeListener({
    super.key,
    required this.child,
    this.navigatorKey,
  });

  final Widget child;

  /// The navigator to show the outcome on; the app's root one by default.
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  ConsumerState<SendOutcomeListener> createState() =>
      _SendOutcomeListenerState();
}

class _SendOutcomeListenerState extends ConsumerState<SendOutcomeListener> {
  void _show() {
    final execution = ref.read(sendExecutionProvider);
    if (execution == null || execution.running || execution.handled) return;
    final context = (widget.navigatorKey ?? rootNavigatorKey)
        .currentState
        ?.overlay
        ?.context;
    if (context == null) return;
    ref.read(sendExecutionProvider.notifier).markHandled();
    final psbt = execution.psbt;
    execution.result!.match(
      (error) {
        if (error.type == WalletErrorType.submissionUnknown) {
          SendOutcomeUnknownScreen.show(
            context,
            wallet: execution.wallet,
            asset: psbt.asset,
            amount: psbt.satoshi,
            destination: psbt.destination,
          );
          return;
        }
        AppSnackBar.error(
          context,
          AppLocalizations.of(
            context,
          ).wallet_send_tx_error(error.localize(context)),
        );
      },
      (transaction) {
        resetSendForm(ref);
        TransactionSentScreen.show(
          context,
          asset: psbt.asset,
          amount: psbt.satoshi,
          destinationAddress: psbt.destination,
          transactionId: transaction.id,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sendExecutionProvider, (_, next) {
      if (next == null || next.running || next.handled) return;
      // After the review's own continuation, which marks it handled when
      // the review is still there.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _show();
      });
    });
    return widget.child;
  }
}
