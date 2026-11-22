import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:mooze_mobile/app/session/session_lock_controller.dart';
import 'package:mooze_mobile/app/session/session_lock_state.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/payment_request_applier.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';

import 'pending_payment_link.dart';

/// Opens the send flow prefilled from a captured payment link, once the
/// wallet is unlocked.
///
/// Sits on the home screen: home exists only after boot, so the wallet
/// providers are ready. A link can arrive while the lock overlay covers the
/// app (it was opened after the lock timeout). It waits then: the send flow
/// would open under the overlay, and the user would meet a prefilled payment
/// after unlocking without seeing where it came from. It opens the moment
/// the session unlocks. An invalid payment link gets a snackbar.
class PendingPaymentLinkConsumer extends ConsumerStatefulWidget {
  const PendingPaymentLinkConsumer({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PendingPaymentLinkConsumer> createState() =>
      _PendingPaymentLinkConsumerState();
}

class _PendingPaymentLinkConsumerState
    extends ConsumerState<PendingPaymentLinkConsumer> {
  @override
  void initState() {
    super.initState();
    // A launch link was captured before home existed.
    WidgetsBinding.instance.addPostFrameCallback((_) => _consume());
    PendingPaymentLink.value.addListener(_consume);
  }

  @override
  void dispose() {
    PendingPaymentLink.value.removeListener(_consume);
    super.dispose();
  }

  bool get _unlocked =>
      ref.read(sessionLockControllerProvider) == SessionLockState.unlocked;

  void _consume() {
    if (!mounted || !_unlocked) return;
    final raw = PendingPaymentLink.take();
    if (raw == null) return;
    final result = PaymentRequestApplier.apply(ref, raw);
    if (!result.isValid) {
      AppSnackBar.error(
        context,
        AppLocalizations.of(context).deeplink_invalid_payment,
      );
      return;
    }
    context.push('/send-asset');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionLockControllerProvider, (_, state) {
      if (state == SessionLockState.unlocked) _consume();
    });
    return widget.child;
  }
}
