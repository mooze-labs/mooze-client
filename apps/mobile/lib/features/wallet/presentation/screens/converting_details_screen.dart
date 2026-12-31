import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/support/domain/service_company.dart';
import 'package:mooze_mobile/features/support/domain/support_case.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_contact.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_info.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/utils/transaction_display_x.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/conversion_strip.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_detail_scaffold.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_meta_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_status_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail_row.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/hero_amount.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/in_card_action_button.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/prices/store/locale_string_provider.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';
import 'package:mooze_mobile/utils/formatters.dart';

import '../widgets/converting_completed_view.dart';
import '../widgets/home/pending_swap_item.dart';
import '../widgets/send_funds/send_flow_parts.dart';

/// Detail surface for an in-progress peg-in / peg-out.
///
/// Reads the optimistic swap from [pendingSwapsProvider] by [localId]
/// and updates live as the notifier walks through its phase machine.
/// If the swap is reconciled or cleared while this screen is open,
/// the body fades into the [ConvertingCompletedView] of its two coins,
/// which points the user back home, where the unified swap row in the
/// transaction list takes over the narrative.
///
/// The screen has the layout of the transaction detail: the two coins and
/// the expected amount as the hero, then the status with its track, the
/// conversion strip, a note on the phase, and the identifiers in one glass
/// panel.
class ConvertingDetailsScreen extends ConsumerStatefulWidget {
  final String localId;

  const ConvertingDetailsScreen({super.key, required this.localId});

  @override
  ConsumerState<ConvertingDetailsScreen> createState() =>
      _ConvertingDetailsScreenState();
}

class _ConvertingDetailsScreenState
    extends ConsumerState<ConvertingDetailsScreen> {
  /// The swap as last seen. Once it leaves the list, its coins are what
  /// the completed state shows.
  PendingSwap? _lastSwap;

  /// The user took the swap out of the list: it did not complete.
  bool _dismissed = false;

  void _dismiss() {
    setState(() => _dismissed = true);
    ref.read(pendingSwapsProvider.notifier).clear(widget.localId);
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  @override
  Widget build(BuildContext context) {
    final swap = ref.watch(
      pendingSwapsProvider.select(
        (list) => list.where((s) => s.localId == widget.localId).firstOrNull,
      ),
    );
    if (swap != null) _lastSwap = swap;
    final last = _lastSwap;

    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.durationBase),
      switchInCurve: Motion.curveEnter,
      switchOutCurve: Motion.curveExit,
      child: switch ((swap, last)) {
        (final swap?, _) => _ActiveView(swap: swap, onDismiss: _dismiss),
        // Stays as it was while the screen leaves.
        (null, final last?) when _dismissed => _ActiveView(swap: last),
        (null, final last?) => ConvertingCompletedView(
          fromAsset: last.fromAsset,
          toAsset: last.toAsset,
        ),
        (null, null) => const _CompletedView(),
      },
    );
  }
}

class _ActiveView extends ConsumerWidget {
  final PendingSwap swap;

  /// Takes a swap that needs attention out of the list.
  final VoidCallback? onDismiss;

  const _ActiveView({required this.swap, this.onDismiss});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final needsAttention = swap.phase == PendingSwapPhase.needsAttention;
    final orderId = swap.pegOrderId;
    final progress =
        swap.phase == PendingSwapPhase.broadcasted && orderId != null
        ? pegProgressLabel(t, ref.watch(trackedPegProvider(orderId)))
        : null;

    return TxDetailScaffold(
      title: t.converting_details_title,
      actions: [
        // Only a peg of SideSwap has an order: a swap kept by an older
        // version of the app ran on another service.
        if (orderId != null)
          ServiceCompanyInfoButton(
            operation: ServiceOperation.peg,
            supportCase: _supportCase(swap),
          ),
      ],
      entranceKey: 'converting-${swap.localId}',
      hero: _Hero(swap: swap),
      sections: [
        _Status(
          swap: swap,
          started: _formatDateTime(context, ref),
          progress: progress,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: ConversionStrip(
            from: ConversionLeg(
              label: t.converting_details_you_sent,
              asset: swap.fromAsset,
              amountInSats: swap.sentAmount,
            ),
            to: ConversionLeg(
              label: t.converting_details_youll_receive,
              asset: swap.toAsset,
              amountInSats: swap.estimatedReceivedAmount,
            ),
          ),
        ),
        // The stored error is the core's or the wallet's text, kept for
        // support: the explanation below says what failed.
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: switch (swap.phase) {
            // A refundable swap explains its state instead of the phase.
            // Boltz refunds no longer exist, so the note has no action.
            PendingSwapPhase.refundable => SendNotice(
              icon: PixIcons.warning,
              tone: PixTone.warning,
              title: t.converting_details_refund_title,
              message: t.converting_details_refund_message,
            ),
            // SideSwap ended the peg without paying it out: the note says
            // what becomes of the deposit, and leads to its support.
            PendingSwapPhase.needsAttention => SendNotice(
              icon: PixIcons.warning,
              tone: PixTone.warning,
              title: t.converting_details_attention_title,
              message: _explanation(t, swap),
              body: Wrap(
                spacing: 8,
                children: [
                  ServiceCompanyContactButton(
                    operation: ServiceOperation.peg,
                    supportCase: _supportCase(swap),
                  ),
                  TextButton(
                    onPressed: onDismiss,
                    child: Text(t.converting_details_dismiss),
                  ),
                ],
              ),
            ),
            _ => SendNotice(
              icon: PixIcons.info,
              message: _explanation(t, swap),
            ),
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _Details(swap: swap),
        ),
        // It tells the funds are not lost, which may not hold here.
        if (!needsAttention)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
            child: Text(
              t.converting_details_help_footer,
              style: context.textTheme.bodySmall?.copyWith(
                color: context.colors.textSecondary,
                height: 1.5,
              ),
            ),
          ),
      ],
    );
  }

  /// The start of the swap as a localized date and time, with the clock
  /// format of the device.
  String _formatDateTime(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(localeStringProvider);
    final use24h = MediaQuery.of(context).alwaysUse24HourFormat;
    final date = DateFormat.yMMMd(locale).format(swap.createdAt);
    final time = (use24h ? DateFormat.Hm(locale) : DateFormat.jm(locale))
        .format(swap.createdAt);
    return AppLocalizations.of(context).tx_detail_datetime(date, time);
  }
}

/// The two coins, "Expected", and the amount the swap should bring in. A
/// failed swap, or one SideSwap did not pay out, shows the amount struck
/// through.
class _Hero extends ConsumerWidget {
  final PendingSwap swap;
  const _Hero({required this.swap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    return Column(
      children: [
        HeroSwapIcon(
          fromAsset: swap.fromAsset,
          toAsset: swap.toAsset,
          isRefund: swap.phase == PendingSwapPhase.refundable,
        ),
        const SizedBox(height: 14),
        Text(
          t.tx_detail_expected,
          style: context.textTheme.bodyMedium?.copyWith(
            color: context.colors.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 2),
        HeroAmount(
          asset: swap.toAsset,
          amountInSats: swap.estimatedReceivedAmount,
          currencySymbol: ref.watch(currencySymbolProvider),
          struckThrough:
              swap.phase == PendingSwapPhase.failed ||
              swap.phase == PendingSwapPhase.needsAttention,
        ),
      ],
    );
  }
}

/// The phase as a title, the start and the tracker's progress below it, and
/// the track of the three phases. A failure or a refund takes the place of
/// the step it stopped.
class _Status extends StatelessWidget {
  final PendingSwap swap;
  final String started;
  final String? progress;
  const _Status({required this.swap, required this.started, this.progress});

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final preparing = t.converting_details_phase_preparing;
    final broadcasting = t.converting_details_phase_broadcasting;
    final awaiting = t.converting_details_phase_awaiting_confirmations;
    const done = TxStepState.done;
    const active = TxStepState.active;
    const upcoming = TxStepState.upcoming;
    const failed = TxStepState.failed;

    final (icon, color, steps) = switch (swap.phase) {
      PendingSwapPhase.preparing => (
        Icons.schedule_rounded,
        context.appColors.warning,
        [
          TxStep(preparing, active),
          TxStep(broadcasting, upcoming),
          TxStep(awaiting, upcoming),
        ],
      ),
      PendingSwapPhase.broadcasting => (
        Icons.schedule_rounded,
        context.appColors.warning,
        [
          TxStep(preparing, done),
          TxStep(broadcasting, active),
          TxStep(awaiting, upcoming),
        ],
      ),
      PendingSwapPhase.broadcasted => (
        Icons.schedule_rounded,
        context.appColors.warning,
        [
          TxStep(preparing, done),
          TxStep(broadcasting, done),
          TxStep(awaiting, active),
        ],
      ),
      PendingSwapPhase.failed => (
        Icons.close_rounded,
        context.colors.negativeColor,
        [
          TxStep(preparing, done),
          TxStep(t.converting_details_phase_failed, failed),
          TxStep(awaiting, upcoming),
        ],
      ),
      PendingSwapPhase.refundable => (
        Icons.priority_high_rounded,
        context.appColors.warning,
        [
          TxStep(preparing, done),
          TxStep(broadcasting, done),
          TxStep(t.converting_details_phase_refundable, failed),
        ],
      ),
      PendingSwapPhase.unknown => (
        Icons.schedule_rounded,
        context.appColors.warning,
        [
          TxStep(preparing, done),
          TxStep(t.converting_details_phase_unknown, active),
          TxStep(awaiting, upcoming),
        ],
      ),
      PendingSwapPhase.needsAttention => (
        Icons.priority_high_rounded,
        context.appColors.warning,
        [
          TxStep(preparing, done),
          TxStep(broadcasting, done),
          TxStep(t.converting_details_phase_needs_attention, failed),
        ],
      ),
    };

    final progress = this.progress;
    return TxStatusPanel(
      icon: icon,
      title: _phaseLabel(t, swap.phase),
      color: color,
      details: [started, if (progress != null) progress],
      steps: steps,
    );
  }
}

/// The direction of the swap, its identifiers, and the block explorer.
class _Details extends StatelessWidget {
  final PendingSwap swap;
  const _Details({required this.swap});

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final destination = swap.destination;
    final swapId = swap.breezSwapId;
    final orderId = swap.pegOrderId;
    final txId = swap.breezTxId;
    // The lockup tx lives on the source chain.
    final sourceChain = swap.isPegIn ? Blockchain.bitcoin : Blockchain.liquid;

    return TxMetaPanel(
      cells: [
        MetaCell(
          t.converting_details_direction,
          swap.isPegIn
              ? t.converting_details_direction_peg_in
              : t.converting_details_direction_peg_out,
          wide: true,
        ),
      ],
      ids: [
        if (destination != null)
          DetailRow(
            label: t.converting_details_destination_address,
            value: truncateHashId(destination),
            copyable: true,
            copyValue: destination,
          ),
        if (swapId != null)
          DetailRow(
            label: t.converting_details_swap_id,
            value: truncateHashId(swapId),
            copyable: true,
            copyValue: swapId,
          ),
        // What the support of SideSwap asks for.
        if (orderId != null)
          DetailRow(
            label: t.converting_details_order_id,
            value: truncateHashId(orderId),
            copyable: true,
            copyValue: orderId,
          ),
        if (txId != null)
          DetailRow(
            label: swap.isPegIn
                ? t.converting_details_bitcoin_send_tx
                : t.converting_details_liquid_send_tx,
            value: truncateHashId(txId),
            copyable: true,
            copyValue: txId,
          ),
        DetailRow(label: t.converting_details_local_id, value: swap.localId),
      ],
      links: [
        if (txId != null)
          InCardActionButton(
            label: t.tx_detail_view_send_tx,
            subtitle: sourceChain.shortName,
            icon: Icons.call_made,
            onPressed: () => _openExplorer(txId),
          ),
      ],
    );
  }

  void _openExplorer(String txid) {
    // Lockup tx lives on the SOURCE chain — BDK for peg-in, LWK for
    // peg-out. Blockstream Esplora covers both.
    final url = swap.isPegIn
        ? 'https://blockstream.info/tx/$txid'
        : 'https://blockstream.info/liquid/tx/$txid';
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}

/// The swap left the pending list: it finished, and the home list now
/// shows it. The screen opened after the swap left knows neither of its
/// coins, so it states the end without the scene.
class _CompletedView extends StatelessWidget {
  const _CompletedView();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return SendStatusScaffold(
      status: PixStatusView(
        kind: PixStatusKind.success,
        title: t.converting_details_completed_title,
        message: t.converting_details_completed_message,
      ),
      bottomAction: PrimaryButton(
        text: t.converting_details_back_to_home,
        onPressed: () => context.go('/home'),
      ),
    );
  }
}

/// The peg of [swap], for SideSwap to find it.
SupportCase _supportCase(PendingSwap swap) => SupportCase(
  txid: swap.breezTxId,
  orderId: swap.pegOrderId,
  sent: swap.fromAsset.ticker,
  received: swap.toAsset.ticker,
  date: swap.createdAt,
);

String _phaseLabel(AppLocalizations t, PendingSwapPhase phase) {
  switch (phase) {
    case PendingSwapPhase.preparing:
      return t.converting_details_phase_preparing;
    case PendingSwapPhase.broadcasting:
      return t.converting_details_phase_broadcasting;
    case PendingSwapPhase.broadcasted:
      return t.converting_details_phase_awaiting_confirmations;
    case PendingSwapPhase.failed:
      return t.converting_details_phase_failed;
    case PendingSwapPhase.refundable:
      return t.converting_details_phase_refundable;
    case PendingSwapPhase.unknown:
      return t.converting_details_phase_unknown;
    case PendingSwapPhase.needsAttention:
      return t.converting_details_phase_needs_attention;
  }
}

String _explanation(AppLocalizations t, PendingSwap swap) {
  switch (swap.phase) {
    case PendingSwapPhase.preparing:
      return t.converting_details_explanation_preparing;
    case PendingSwapPhase.broadcasting:
      return swap.isPegIn
          ? t.converting_details_explanation_broadcasting_bitcoin
          : t.converting_details_explanation_broadcasting_liquid;
    case PendingSwapPhase.broadcasted:
      return swap.isPegIn
          ? t.converting_details_explanation_broadcasted_peg_in
          : t.converting_details_explanation_broadcasted_peg_out;
    case PendingSwapPhase.failed:
      return t.converting_details_explanation_failed;
    case PendingSwapPhase.refundable:
      return t.converting_details_explanation_refundable;
    case PendingSwapPhase.unknown:
      return t.converting_details_explanation_unknown;
    case PendingSwapPhase.needsAttention:
      // A failed order has the core's reason; without one, the deposit was
      // below SideSwap's minimum. SideSwap returns L-BTC on its own; the
      // BTC of a peg-in is not lost, its support recovers it.
      if (swap.errorMessage != null) {
        return t.converting_details_attention_failed;
      }
      return swap.isPegIn
          ? t.converting_details_attention_below_minimum_peg_in
          : t.converting_details_attention_below_minimum_peg_out;
  }
}
