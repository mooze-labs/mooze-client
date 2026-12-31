import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/support/domain/service_company.dart';
import 'package:mooze_mobile/features/support/domain/support_case.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_contact.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_info.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_detail_scaffold.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_meta_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_status_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail_row.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/hero_amount.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/explorer/wallet_explorer_page.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';
import 'package:mooze_mobile/utils/formatters.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_failure.dart';
import '../../../domain/entities/cross_chain_transfer.dart';
import '../../../domain/entities/sideshift_swap.dart';
import '../../widgets/swap/sideshift_swap_labels.dart';
import '../../widgets/transfer/cross_chain_countdown.dart';
import '../../widgets/transfer/cross_chain_explorer_links.dart';
import '../../widgets/transfer/cross_chain_timeline.dart';
import '../../widgets/transfer/cross_chain_transfer_labels.dart';

/// The details of one swap through SideShift between the wallet's chains,
/// live.
///
/// It reads the swap by its Mooze id from the tracker, and asks the tracker
/// to check the unfinished swaps once when it opens. The SideShift id and
/// order page never show: anyone with them could redirect a refund.
class SideshiftSwapDetailsScreen extends ConsumerStatefulWidget {
  const SideshiftSwapDetailsScreen({super.key, required this.swapId});

  final String swapId;

  @override
  ConsumerState<SideshiftSwapDetailsScreen> createState() =>
      _SideshiftSwapDetailsScreenState();
}

class _SideshiftSwapDetailsScreenState
    extends ConsumerState<SideshiftSwapDetailsScreen> {
  /// The first check of the tracker ended. Before it, an unknown swap may
  /// only be one the tracker has not restored yet.
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  /// Asks the tracker for the news of the unfinished swaps now, so the
  /// screen opens on the current phase rather than on the last poll. The
  /// first check also restores the stored swaps.
  Future<void> _refresh() async {
    try {
      final tracker = await ref.read(crossChainTrackerProvider.future);
      await tracker.refreshNow();
    } catch (e) {
      // The tracker polls again on its own.
      final reason = e is CrossChainFailure ? e.code.name : '${e.runtimeType}';
      AppLoggerService().warning(
        'CrossChain',
        'Refreshing the swaps on the details screen failed ($reason)',
      );
    } finally {
      if (mounted) setState(() => _checked = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final swap = ref.watch(sideshiftSwapProvider(widget.swapId));
    if (swap != null) return _DetailsView(swap: swap);
    if (!_checked) return const _LoadingView();
    return const _NotFoundView();
  }
}

class _DetailsView extends StatelessWidget {
  const _DetailsView({required this.swap});

  final SideshiftSwapTransfer swap;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final phase = swap.phase;
    final color = crossChainPhaseColor(context, phase);
    final expiresAt = swap.expiresAt;
    final created = t.sideshift_swap_created_at(
      _dateTime(context, swap.createdAt),
    );

    Widget status(List<String> details) => TxStatusPanel(
      icon: crossChainPhaseIcon(phase),
      title: sideshiftSwapPhaseLabel(t, phase),
      color: color,
      details: details,
      steps: const [],
    );

    return TxDetailScaffold(
      title: t.sideshift_swap_title,
      actions: [
        ServiceCompanyInfoButton(
          operation: ServiceOperation.sideshiftSwap,
          supportCase: _supportCase(swap),
        ),
      ],
      entranceKey: 'sideshift-swap-${swap.id}',
      hero: _Hero(swap: swap),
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
            steps: sideshiftSwapTimelineSteps(t, swap),
            color: color,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _Note(swap: swap),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _Details(swap: swap),
        ),
      ],
    );
  }
}

/// The coin given with the coin received as its badge, what the wallet
/// gave, and what arrives: "Você recebe ~95,12 USDT" while the swap runs,
/// "Você recebeu 95,12 USDT" once it completed.
class _Hero extends StatelessWidget {
  const _Hero({required this.swap});

  final SideshiftSwapTransfer swap;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final amounts = SideshiftSwapAmounts.of(t, swap);
    final sent = amounts.sent;
    final arriving = switch (amounts.settle) {
      final settle? when swap.phase == CrossChainPhase.completed =>
        t.sideshift_swap_hero_received(settle.text),
      final settle? when swap.phase.isRunning => t.sideshift_swap_hero_expected(
        settle.text,
      ),
      _ => null,
    };
    final quiet = context.textTheme.bodyMedium?.copyWith(
      color: context.colors.textSecondary,
      fontWeight: FontWeight.w500,
    );
    return Column(
      children: [
        HeroSwapIcon(fromAsset: swap.pair.from, toAsset: swap.pair.to),
        const SizedBox(height: 14),
        Text(
          t.wallet_tx_swap_pair(swap.pair.from.ticker, swap.pair.to.ticker),
          textAlign: TextAlign.center,
          style: quiet,
        ),
        const SizedBox(height: 6),
        if (sent != null) ...[
          Text(
            t.cross_chain_transfer_hero_sent,
            textAlign: TextAlign.center,
            style: quiet,
          ),
          const SizedBox(height: 2),
          SendHeroAmount(
            digits: sent.digits,
            unit: sent.ticker,
            alignment: Alignment.center,
          ),
          if (arriving != null) ...[
            const SizedBox(height: 6),
            Text(arriving, textAlign: TextAlign.center, style: quiet),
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
}

/// The deposit of [swap], for SideShift to find it.
SupportCase _supportCase(SideshiftSwapTransfer swap) => SupportCase(
  txid: swap.fundingTxid ?? swap.depositHash,
  address: swap.depositAddress,
);

/// What the phase means for the user, or the problem SideShift reports.
class _Note extends StatelessWidget {
  const _Note({required this.swap});

  final SideshiftSwapTransfer swap;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final coin = swap.pair.to.ticker;
    final departure = sideshiftSwapWalletName(swap.pair.from);
    final arrival = sideshiftSwapWalletName(swap.pair.to);
    SendNotice info(String message) =>
        SendNotice(icon: PixIcons.info, message: message);

    return switch (swap.phase) {
      CrossChainPhase.needsAttention => SendNotice(
        icon: PixIcons.warning,
        tone: PixTone.warning,
        title: t.sideshift_swap_attention_title,
        message: sideshiftIssueText(
          t,
          swap.issue,
          review: t.sideshift_swap_issue_review,
        ),
        body: Align(
          alignment: AlignmentDirectional.centerStart,
          child: ServiceCompanyContactButton(
            operation: ServiceOperation.sideshiftSwap,
            supportCase: _supportCase(swap),
          ),
        ),
      ),
      CrossChainPhase.awaitingDeposit => info(
        t.sideshift_swap_note_awaiting(departure),
      ),
      // A Bitcoin deposit waits for a block, which takes much longer than
      // the Liquid confirmations.
      CrossChainPhase.depositDetected => info(
        swap.pair.depositsBitcoin
            ? t.sideshift_swap_note_deposit_detected_bitcoin
            : t.cross_chain_transfer_note_deposit_detected,
      ),
      CrossChainPhase.processing => info(
        t.cross_chain_transfer_note_processing,
      ),
      CrossChainPhase.sending => info(
        t.sideshift_swap_note_sending(coin, arrival),
      ),
      CrossChainPhase.completed => SendNotice(
        icon: PixIcons.success,
        tone: PixTone.positive,
        message: t.sideshift_swap_note_completed(coin, arrival),
      ),
      CrossChainPhase.refunding => info(
        sideshiftRefundNote(
          t,
          t.cross_chain_transfer_note_refunding,
          swap.issue,
        ),
      ),
      CrossChainPhase.refunded => info(
        sideshiftRefundNote(
          t,
          t.sideshift_swap_note_refunded(departure),
          swap.issue,
        ),
      ),
      CrossChainPhase.expired => info(t.sideshift_swap_note_expired),
      CrossChainPhase.failed => info(t.sideshift_swap_note_failed),
    };
  }
}

/// The kind and the amounts, then the wallet's addresses, SideShift's
/// deposit address and the transactions, each with a copy button, and the
/// explorers where the transactions can be followed.
class _Details extends StatelessWidget {
  const _Details({required this.swap});

  final SideshiftSwapTransfer swap;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final amounts = SideshiftSwapAmounts.of(t, swap);
    final settle = amounts.settle;
    final refundMoved =
        swap.phase == CrossChainPhase.refunding ||
        swap.phase == CrossChainPhase.refunded;
    // Nothing more arrives once the swap ended without its payout.
    final expected = switch (swap.phase) {
      CrossChainPhase.completed ||
      CrossChainPhase.refunding ||
      CrossChainPhase.refunded ||
      CrossChainPhase.expired ||
      CrossChainPhase.failed => null,
      _ => settle,
    };
    final depositTx = swap.fundingTxid ?? swap.depositHash;
    final departure = sideshiftSwapWalletName(swap.pair.from);
    final (depositChain, payoutChain) = swap.pair.depositsBitcoin
        ? (Blockchain.bitcoin, Blockchain.liquid)
        : (Blockchain.liquid, Blockchain.bitcoin);

    DetailRow copyable(String label, String value) => DetailRow(
      label: label,
      value: truncateHashId(value, length: 6),
      copyable: true,
      copyValue: value,
    );

    return TxMetaPanel(
      cells: [
        MetaCell(t.cross_chain_transfer_type, t.tx_type_swap),
        if (amounts.sent case final sent?)
          MetaCell(t.cross_chain_transfer_amount_sent, sent.text),
        if (settle != null && swap.phase == CrossChainPhase.completed)
          MetaCell(t.cross_chain_transfer_amount_received, settle.text)
        else if (expected != null)
          MetaCell(t.cross_chain_transfer_amount_expected, '~${expected.text}'),
      ],
      ids: [
        copyable(t.sideshift_swap_receiving_address, swap.settleAddress),
        if (swap.refundAddress case final refund?)
          copyable(t.cross_chain_transfer_refund_address, refund),
        if (swap.depositAddress case final deposit?)
          copyable(t.cross_chain_transfer_deposit_address, deposit),
        if (depositTx != null)
          copyable(t.cross_chain_transfer_deposit_tx, depositTx),
        if (swap.settleHash case final settle?)
          copyable(
            refundMoved
                ? t.cross_chain_transfer_refund_tx
                : t.cross_chain_transfer_settle_tx,
            settle,
          ),
      ],
      links: crossChainExplorerLinks(
        context,
        payoutLabel: refundMoved
            ? t.explorer_view_refund(departure)
            : t.explorer_follow_network(sideshiftSwapWalletName(swap.pair.to)),
        // A refund comes back to the wallet of departure.
        payout: walletExplorerPage(
          refundMoved ? depositChain : payoutChain,
          swap.settleHash,
        ),
        waiting: swap.phase.isRunning,
        depositLabel: t.explorer_view_deposit(departure),
        deposit: walletExplorerPage(depositChain, depositTx),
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

/// The wallet has no swap of this id, for example after its wallet was
/// deleted.
class _NotFoundView extends StatelessWidget {
  const _NotFoundView();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return SendStatusScaffold(
      status: PixStatusView(
        kind: PixStatusKind.info,
        title: t.sideshift_swap_not_found_title,
        message: t.sideshift_swap_not_found_message,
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
