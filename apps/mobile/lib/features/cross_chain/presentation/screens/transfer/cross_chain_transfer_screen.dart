import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_detail_scaffold.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_meta_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_status_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail_row.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/hero_amount.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';
import 'package:mooze_mobile/utils/formatters.dart';

import '../../../di/cross_chain_dev_samples.dart';
import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_failure.dart';
import '../../../domain/entities/cross_chain_transfer.dart';
import '../../cross_chain_error_text.dart';
import '../../providers/transfer/cross_chain_transfer_actions.dart';
import '../../widgets/transfer/cross_chain_countdown.dart';
import '../../widgets/transfer/cross_chain_refund_form.dart';
import '../../widgets/send/cross_chain_send_format.dart';
import '../../widgets/cross_chain_icons.dart';
import '../../widgets/transfer/cross_chain_timeline.dart';
import '../../widgets/transfer/cross_chain_transfer_labels.dart';

/// How long after its creation SideShift refuses to cancel a transfer.
const crossChainCancelLockout = Duration(minutes: 5);

/// The details of one cross-chain transfer, live.
///
/// It reads the transfer by its Mooze id: from the tracker, which follows
/// it, or from the store before the tracker restored it. It asks the
/// tracker to check the unfinished transfers once when it opens. The
/// SideShift id and order page never show: anyone with them could redirect
/// a refund.
class CrossChainTransferScreen extends ConsumerStatefulWidget {
  const CrossChainTransferScreen({super.key, required this.transferId});

  final String transferId;

  @override
  ConsumerState<CrossChainTransferScreen> createState() =>
      _CrossChainTransferScreenState();
}

class _CrossChainTransferScreenState
    extends ConsumerState<CrossChainTransferScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  /// Asks the tracker for the news of the unfinished transfers now, so the
  /// screen opens on the current phase rather than on the last poll.
  Future<void> _refresh() async {
    // An example of the developer screen has nothing to ask for.
    if (isCrossChainDevSample(widget.transferId)) return;
    try {
      final tracker = await ref.read(crossChainTrackerProvider.future);
      await tracker.refreshNow();
    } catch (e) {
      // The tracker polls again on its own.
      final reason = e is CrossChainFailure ? e.code.name : '${e.runtimeType}';
      AppLoggerService().warning(
        'CrossChain',
        'Refreshing the transfers on the details screen failed ($reason)',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.transferId;
    final live = ref.watch(crossChainTransferProvider(id));
    final stored = live == null
        ? ref.watch(crossChainStoredTransferProvider(id))
        : null;
    final transfer = live ?? stored?.valueOrNull;
    if (transfer != null) return _DetailsView(transfer: transfer);
    if (stored == null || stored.isLoading) return const _LoadingView();
    return const _NotFoundView();
  }
}

class _DetailsView extends ConsumerWidget {
  const _DetailsView({required this.transfer});

  final CrossChainTransfer transfer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final phase = transfer.phase;
    final color = crossChainPhaseColor(context, phase);
    final isReceive = transfer.direction == CrossChainDirection.receive;
    final canCancel = isReceive && phase == CrossChainPhase.awaitingDeposit;
    // A send always gives SideShift the wallet's own address for a refund,
    // so only a receive can wait for one.
    final asksRefund = isReceive && transfer.needsRefundAddress;
    final expiresAt = transfer.expiresAt;
    final created = t.cross_chain_transfer_created_at(
      _dateTime(context, transfer.createdAt),
    );

    Widget status(List<String> details) => TxStatusPanel(
      icon: crossChainPhaseIcon(phase),
      title: crossChainPhaseLabel(t, phase),
      color: color,
      details: details,
      steps: const [],
    );

    return TxDetailScaffold(
      title: t.cross_chain_transfer_title,
      entranceKey: 'cross-chain-${transfer.id}',
      hero: _Hero(transfer: transfer),
      sections: [
        if (phase == CrossChainPhase.awaitingDeposit && expiresAt != null)
          CrossChainCountdown(
            deadline: expiresAt,
            builder: (context, left) => status([
              created,
              t.cross_chain_transfer_expires_in(crossChainTimeLeft(t, left)),
            ]),
          )
        else
          status([created]),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CrossChainTimeline(
            steps: crossChainTimelineSteps(t, transfer),
            color: color,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _Note(transfer: transfer),
        ),
        if (asksRefund)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: CrossChainRefundForm(
              transferId: transfer.id,
              network: transfer.network,
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _Details(transfer: transfer),
        ),
        if (canCancel)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _CancelButton(transfer: transfer),
          ),
      ],
    );
  }
}

/// The USDT coin with the direction, the other network and its coin, and
/// the amount the wallet moved, or will move, in USDT. A send also says
/// what the destination gets in the coin of its network: "O destino recebe
/// ~96,2 USDC na rede Base".
class _Hero extends ConsumerWidget {
  const _Hero({required this.transfer});

  final CrossChainTransfer transfer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final isSend = transfer.direction == CrossChainDirection.send;
    final amounts = _Amounts.of(ref, transfer);
    final destination = isSend ? _destinationLine(t, amounts) : null;
    final (label, digits) = switch (transfer.direction) {
      CrossChainDirection.send => (
        t.cross_chain_transfer_hero_sent,
        amounts.sent,
      ),
      CrossChainDirection.receive when amounts.settled != null => (
        t.cross_chain_transfer_hero_received,
        amounts.settled,
      ),
      CrossChainDirection.receive => (
        t.cross_chain_transfer_hero_expected,
        amounts.expected,
      ),
    };
    final quiet = context.textTheme.bodyMedium?.copyWith(
      color: context.colors.textSecondary,
      fontWeight: FontWeight.w500,
    );
    return Column(
      children: [
        // The wallet's USDT in the tile, the other network as its badge:
        // "from, into", as a swap shows it.
        HeroAssetIcon(
          asset: Asset.usdt,
          badge: CrossChainNetworkIcon(
            network: transfer.network,
            size: HeroBadge.size,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          crossChainDirectionLabel(t, transfer),
          textAlign: TextAlign.center,
          style: quiet,
        ),
        const SizedBox(height: 6),
        if (digits != null) ...[
          Text(label, textAlign: TextAlign.center, style: quiet),
          const SizedBox(height: 2),
          SendHeroAmount(
            digits: localizeDecimal(t, digits),
            unit: _Amounts.walletTicker,
            alignment: Alignment.center,
          ),
          if (destination != null) ...[
            const SizedBox(height: 6),
            Text(destination, textAlign: TextAlign.center, style: quiet),
          ],
        ] else
          Text(
            t.cross_chain_transfer_amount_unknown,
            textAlign: TextAlign.center,
            style: quiet,
          ),
      ],
    );
  }

  /// What the destination of a send gets on the other network, once
  /// completed, or what it should get while the transfer runs. Nothing
  /// once the transfer ended any other way.
  String? _destinationLine(AppLocalizations t, _Amounts amounts) {
    final network = crossChainNetworkName(transfer.network);
    String amount(String digits) =>
        '${localizeDecimal(t, digits)} ${amounts.receivedTicker}';
    if (amounts.settled case final settled?) {
      return t.cross_chain_transfer_hero_destination_received(
        amount(settled),
        network,
      );
    }
    final runs = switch (transfer.phase) {
      CrossChainPhase.awaitingDeposit ||
      CrossChainPhase.depositDetected ||
      CrossChainPhase.processing ||
      CrossChainPhase.sending => true,
      _ => false,
    };
    final expected = amounts.expected;
    if (!runs || expected == null) return null;
    return t.cross_chain_transfer_hero_destination_expected(
      amount(expected),
      network,
    );
  }
}

/// The amounts of a transfer as decimal texts, with their tickers. The
/// wallet's own amounts are USDT-Liquid units, formatted by the core's
/// rules; the other ones come from SideShift as they are.
///
/// The Liquid side is always USDT; the other side is the coin of the
/// transfer. A send pays USDT and the destination gets the coin; a receive
/// takes the coin and settles USDT in the wallet.
class _Amounts {
  const _Amounts({
    required this.sentTicker,
    required this.receivedTicker,
    this.sent,
    this.settled,
    this.expected,
  });

  /// The ticker of the wallet's side.
  static const walletTicker = 'USDT';

  /// Ticker of [sent].
  final String sentTicker;

  /// Ticker of [settled] and [expected].
  final String receivedTicker;

  /// What left the sender: the wallet for a send, the other network for a
  /// receive.
  final String? sent;

  /// What arrived, once SideShift settled it in the wallet.
  final String? settled;

  /// What should arrive, before it did.
  final String? expected;

  factory _Amounts.of(WidgetRef ref, CrossChainTransfer transfer) {
    final units = transfer.amountUnits;
    final own = units == null
        ? null
        : ref.read(crossChainAddressRulesProvider).formatUnits(units);
    final coin = transfer.coin.ticker;
    return switch (transfer.direction) {
      CrossChainDirection.send => _Amounts(
        sentTicker: walletTicker,
        receivedTicker: coin,
        sent: own ?? transfer.depositAmount,
        settled: transfer.phase == CrossChainPhase.completed
            ? transfer.settleAmount
            : null,
        expected: transfer.settleAmount,
      ),
      CrossChainDirection.receive => _Amounts(
        sentTicker: coin,
        receivedTicker: walletTicker,
        sent: transfer.depositAmount,
        settled: own,
        expected: transfer.settleAmount,
      ),
    };
  }
}

/// What the phase means for the user, or the problem SideShift reports.
class _Note extends StatelessWidget {
  const _Note({required this.transfer});

  final CrossChainTransfer transfer;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final network = crossChainNetworkName(transfer.network);
    final coin = transfer.coin.ticker;
    final isSend = transfer.direction == CrossChainDirection.send;
    SendNotice info(String message) =>
        SendNotice(icon: PixIcons.info, message: message);

    return switch (transfer.phase) {
      CrossChainPhase.needsAttention => SendNotice(
        icon: PixIcons.warning,
        tone: PixTone.warning,
        title: t.cross_chain_transfer_attention_title,
        message: crossChainIssueText(t, transfer),
        body: Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () => context.push('/settings/support'),
            child: Text(t.support_contact_button),
          ),
        ),
      ),
      // As on the deposit page: a refund covers neither another coin nor
      // another network, and the address takes one payment.
      CrossChainPhase.awaitingDeposit when !isSend => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (transfer.refundAddress?.isNotEmpty ?? false)
            info(t.cross_chain_receive_refund_scope(coin, network))
          else
            SendNotice(
              icon: PixIcons.warning,
              tone: PixTone.warning,
              title: t.cross_chain_receive_warning_title,
              message: t.cross_chain_receive_warning(coin, network),
            ),
          const SizedBox(height: 12),
          SendNotice(
            key: const ValueKey('cross_chain_transfer_single_use'),
            icon: PixIcons.warning,
            tone: PixTone.warning,
            title: t.cross_chain_receive_single_use_title,
            message: t.cross_chain_receive_single_use,
          ),
        ],
      ),
      CrossChainPhase.awaitingDeposit => info(
        t.cross_chain_transfer_note_awaiting_send,
      ),
      CrossChainPhase.depositDetected => info(
        t.cross_chain_transfer_note_deposit_detected,
      ),
      CrossChainPhase.processing => info(
        t.cross_chain_transfer_note_processing,
      ),
      CrossChainPhase.sending => info(
        isSend
            ? t.cross_chain_transfer_note_sending_send(coin, network)
            : t.cross_chain_transfer_note_sending_receive,
      ),
      CrossChainPhase.completed => SendNotice(
        icon: PixIcons.success,
        tone: PixTone.positive,
        message: isSend
            ? t.cross_chain_transfer_note_completed_send(coin, network)
            : t.cross_chain_transfer_note_completed_receive,
      ),
      CrossChainPhase.refunding => info(t.cross_chain_transfer_note_refunding),
      CrossChainPhase.refunded => info(
        isSend
            ? t.cross_chain_transfer_note_refunded_send
            : t.cross_chain_transfer_note_refunded_receive(network),
      ),
      CrossChainPhase.expired => info(t.cross_chain_transfer_note_expired),
      CrossChainPhase.failed => info(t.cross_chain_transfer_note_failed),
    };
  }
}

/// The kind, the network and the amounts, then the addresses and the
/// transactions, each with a copy button.
class _Details extends ConsumerWidget {
  const _Details({required this.transfer});

  final CrossChainTransfer transfer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final isSend = transfer.direction == CrossChainDirection.send;
    final amounts = _Amounts.of(ref, transfer);
    final received = amounts.settled;
    final expected = amounts.expected;
    final fee = transfer.networkFee;
    final refundMoved =
        transfer.phase == CrossChainPhase.refunding ||
        transfer.phase == CrossChainPhase.refunded;

    DetailRow copyable(String label, String value) => DetailRow(
      label: label,
      value: truncateHashId(value, length: 6),
      copyable: true,
      copyValue: value,
    );

    return TxMetaPanel(
      cells: [
        MetaCell(
          t.cross_chain_transfer_type,
          isSend
              ? t.cross_chain_transfer_type_send
              : t.cross_chain_transfer_type_receive,
        ),
        MetaCell(
          t.cross_chain_transfer_network,
          crossChainNetworkName(transfer.network),
        ),
        if (amounts.sent case final sent?)
          MetaCell(
            t.cross_chain_transfer_amount_sent,
            '${localizeDecimal(t, sent)} ${amounts.sentTicker}',
          ),
        if (received != null)
          MetaCell(
            t.cross_chain_transfer_amount_received,
            '${localizeDecimal(t, received)} ${amounts.receivedTicker}',
          )
        else if (expected != null && !refundMoved)
          MetaCell(
            t.cross_chain_transfer_amount_expected,
            '~${localizeDecimal(t, expected)} ${amounts.receivedTicker}',
          ),
        if (fee != null)
          MetaCell(t.cross_chain_transfer_network_fee, localizeDecimal(t, fee)),
      ],
      ids: [
        copyable(
          isSend
              ? t.cross_chain_transfer_destination
              : t.cross_chain_transfer_own_address,
          transfer.counterpartyAddress,
        ),
        if (transfer.depositAddress case final deposit?)
          copyable(t.cross_chain_transfer_deposit_address, deposit),
        if (transfer.depositMemo case final memo?)
          copyable(t.cross_chain_transfer_deposit_memo, memo),
        if (transfer.refundAddress case final refund?)
          copyable(t.cross_chain_transfer_refund_address, refund),
        if (transfer.fundingTxid case final funding?)
          copyable(t.cross_chain_transfer_funding_tx, funding),
        if (transfer.depositHash case final deposit?)
          copyable(t.cross_chain_transfer_deposit_tx, deposit),
        if (transfer.settleHash case final settle?)
          copyable(
            refundMoved
                ? t.cross_chain_transfer_refund_tx
                : t.cross_chain_transfer_settle_tx,
            settle,
          ),
      ],
    );
  }
}

/// Cancels a receive that never got its deposit, after a confirmation.
/// SideShift refuses it in the first 5 minutes: the transfer stays, and the
/// screen says why.
class _CancelButton extends ConsumerWidget {
  const _CancelButton({required this.transfer});

  final CrossChainTransfer transfer;

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final t = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => GlassAlertDialog(
        title: Text(t.cross_chain_transfer_cancel_title),
        content: Text(t.cross_chain_transfer_cancel_message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(t.cross_chain_transfer_cancel_keep),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: dialogContext.colors.negativeColor,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(t.cross_chain_transfer_cancel_confirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final result = await ref
        .read(crossChainTransferActionsProvider(transfer.id).notifier)
        .cancel();
    if (!context.mounted) return;
    switch (result) {
      case CrossChainActionDone():
        AppSnackBar.success(context, t.cross_chain_transfer_cancel_done);
      case CrossChainActionRefused(:final failure):
        final age = ref
            .read(clockProvider)
            .now()
            .difference(transfer.createdAt);
        AppSnackBar.error(
          context,
          age < crossChainCancelLockout
              ? t.cross_chain_transfer_cancel_too_early
              : crossChainErrorText(t, failure),
        );
      case CrossChainActionInvalid() || null:
        break;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final cancelling = ref.watch(
      crossChainTransferActionsProvider(
        transfer.id,
      ).select((s) => s.cancelling),
    );
    final color = context.colors.negativeColor;
    return Center(
      child: TextButton.icon(
        key: const ValueKey('cross_chain_cancel'),
        onPressed: cancelling ? null : () => _cancel(context, ref),
        style: TextButton.styleFrom(
          foregroundColor: color,
          minimumSize: const Size(48, 48),
        ),
        icon: cancelling
            ? SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: color),
              )
            : PixIcon(PixIcons.close, size: 16, color: color),
        label: Text(t.cross_chain_transfer_cancel),
      ),
    );
  }
}

class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      extendBodyBehindAppBar: true,
      appBar: BackdropAppBar(),
      body: Stack(
        children: [
          Positioned.fill(child: AppBackdrop()),
          Center(child: CircularProgressIndicator()),
        ],
      ),
    );
  }
}

/// The wallet has no transfer of this id, for example after its wallet was
/// deleted.
class _NotFoundView extends StatelessWidget {
  const _NotFoundView();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return SendStatusScaffold(
      status: PixStatusView(
        kind: PixStatusKind.info,
        title: t.cross_chain_transfer_not_found_title,
        message: t.cross_chain_transfer_not_found_message,
      ),
      bottomAction: PrimaryButton(
        text: t.cross_chain_transfer_back_home,
        onPressed: () => context.go('/home'),
      ),
    );
  }
}

/// [time] as a localized date and time, with the clock format of the
/// device.
String _dateTime(BuildContext context, DateTime time) {
  final locale = Localizations.localeOf(context).toString();
  final local = time.toLocal();
  final use24h = MediaQuery.of(context).alwaysUse24HourFormat;
  final date = DateFormat.yMMMd(locale).format(local);
  final clock = (use24h ? DateFormat.Hm(locale) : DateFormat.jm(locale)).format(
    local,
  );
  return AppLocalizations.of(context).tx_detail_datetime(date, clock);
}
