import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_qr_panel.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_meta_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_status_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail_row.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/in_card_action_button.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/glass_info_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/shared/widgets/motion/press_scale.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';
import 'package:mooze_mobile/utils/formatters.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_network.dart';
import '../../../domain/entities/cross_chain_transfer.dart';
import '../cross_chain_notes.dart';
import '../cross_chain_powered_by.dart';
import '../send/cross_chain_send_format.dart';
import '../transfer/cross_chain_countdown.dart';
import '../transfer/cross_chain_refund_form.dart';
import '../transfer/cross_chain_timeline.dart';
import '../transfer/cross_chain_transfer_labels.dart';
import 'cross_chain_coin_mark.dart';

/// Where to send the coin of a receive: the coin and the network in the
/// title, and under it the route with the marks of the coins and the
/// networks (what arrives in the wallet), then the live phase, the QR code,
/// and one panel with the address to copy, the limits, the refund address,
/// the notes of the deposit (closed, under a title that keeps the coin and
/// the network in view) and the share, all in one screen on a regular
/// phone. "Powered by SideShift" closes the page.
///
/// On TON and Stellar the memo is required: it stands under the address
/// with its own copy, and a rule says that the QR code holds only the
/// address. A deposit address of such a network that came without its memo
/// is never shown: a payment to it could be lost.
///
/// The phase follows the transfer live, so the page needs no button to
/// follow it. Once the deposit arrives, the address leaves the screen, so
/// nobody pays it again, and the progress takes its place, as on the
/// details of the transfer: the status card and the steps, then the
/// amounts. An expired address offers a new one.
class CrossChainDepositInstructions extends ConsumerWidget {
  const CrossChainDepositInstructions({
    super.key,
    required this.created,
    required this.onNewAddress,
  });

  /// The transfer as SideShift created it. The tracker's state replaces it
  /// as soon as it has one.
  final CrossChainTransfer created;

  /// Back to the form, for a new transfer with a new address.
  final VoidCallback onNewAddress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transfer =
        ref.watch(crossChainTransferProvider(created.id)) ?? created;
    final expiresAt = transfer.expiresAt;
    if (expiresAt == null) return _body(context, transfer, left: null);
    return CrossChainCountdown(
      deadline: expiresAt,
      builder: (context, left) => _body(context, transfer, left: left),
    );
  }

  Widget _body(
    BuildContext context,
    CrossChainTransfer transfer, {
    required Duration? left,
  }) {
    final t = AppLocalizations.of(context);
    final network = crossChainNetworkName(transfer.network);
    final coin = transfer.coin.ticker;
    final phase = transfer.phase;
    final expired =
        phase == CrossChainPhase.expired ||
        (left != null && left == Duration.zero);
    final address = transfer.depositAddress;
    final memo = transfer.depositMemo;
    final memoMissing =
        crossChainNetworkUsesMemo(transfer.network) &&
        (memo == null || memo.isEmpty);
    final waiting = phase == CrossChainPhase.awaitingDeposit && !expired;
    final payable = waiting && !memoMissing && address != null;

    final (String key, Widget section) = switch (()) {
      _ when payable => (
        'waiting',
        _WaitingSection(transfer: transfer, address: address, left: left),
      ),
      _ when waiting && memoMissing => (
        'memo-missing',
        SendNotice(
          icon: PixIcons.error,
          tone: PixTone.negative,
          message: t.cross_chain_receive_memo_missing,
        ),
      ),
      _ when expired => (
        'expired',
        SendNotice(
          icon: PixIcons.clock,
          tone: PixTone.warning,
          title: t.cross_chain_receive_expired_title,
          message: t.cross_chain_receive_expired_message,
        ),
      ),
      _ => ('progress', _ProgressSection(transfer: transfer)),
    };

    return SendFlowScaffold(
      title: t.cross_chain_receive_instructions_title(coin, network),
      bottomAction: expired || (waiting && memoMissing)
          ? PrimaryButton(
              key: const ValueKey('cross_chain_receive_new_address'),
              text: t.cross_chain_receive_new_address,
              onPressed: onNewAddress,
            )
          : null,
      children: [
        _RouteHero(coin: transfer.coin, network: transfer.network),
        const SizedBox(height: 20),
        // The address gives way to the progress without a jump.
        SizeFadeSwitcher(
          child: KeyedSubtree(key: ValueKey(key), child: section),
        ),
        const SizedBox(height: 20),
        const CrossChainPoweredBy(),
      ],
    );
  }
}

/// Shares the deposit address, with the coin and the network it takes, the
/// memo on a network that needs one, and that it takes one payment: whoever
/// pays needs all of them.
Future<void> _shareDeposit(
  AppLocalizations t,
  CrossChainTransfer transfer,
  String address,
) async {
  final coin = transfer.coin.ticker;
  final network = crossChainNetworkName(transfer.network);
  final memo = transfer.depositMemo;
  final text = memo == null || memo.isEmpty
      ? t.cross_chain_receive_share_text(coin, network, address)
      : t.cross_chain_receive_share_text_memo(coin, network, address, memo);
  HapticFeedback.selectionClick();
  await SharePlus.instance.share(ShareParams(text: text));
}

/// The address to pay, while the transfer waits for its deposit, laid out
/// to fit one screen: the live phase and the time left, the QR code at the
/// largest size that leaves the rest in view, and one panel as the Pix
/// deposit's: the address (and the memo on TON and Stellar) to copy, the
/// limits on one line, the refund address, the rules of the deposit, and
/// the share.
///
/// The notes, closed at first under a title that keeps the coin and the
/// network in view: send only that coin on that network (a warning without
/// a refund address, since such a payment could be lost; a neutral line
/// with one, since the refund covers neither), include the memo, and make a
/// single payment.
class _WaitingSection extends StatelessWidget {
  const _WaitingSection({
    required this.transfer,
    required this.address,
    required this.left,
  });

  final CrossChainTransfer transfer;
  final String address;
  final Duration? left;

  /// The limits of the deposit as one value, or null without any.
  String? _limits(AppLocalizations t) {
    final coin = transfer.coin.ticker;
    return switch ((transfer.depositMin, transfer.depositMax)) {
      (final String min, final String max) =>
        '${localizeDecimal(t, min)} – ${localizeDecimal(t, max)} $coin',
      (final String min, null) =>
        '${t.cross_chain_receive_min} ${localizeDecimal(t, min)} $coin',
      (null, final String max) =>
        '${t.cross_chain_receive_max} ${localizeDecimal(t, max)} $coin',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final coin = transfer.coin.ticker;
    final network = crossChainNetworkName(transfer.network);
    final memo = transfer.depositMemo;
    final hasMemo = memo != null && memo.isNotEmpty;
    final refund = transfer.refundAddress;
    final hasRefund = refund != null && refund.isNotEmpty;
    final limits = _limits(t);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatusLine(phase: transfer.phase, left: left),
        const SizedBox(height: 12),
        _DepositQr(address: address),
        // Room between the code and the panel, so neither crowds the other.
        const SizedBox(height: 24),
        TxMetaPanel(
          cells: const [],
          ids: [
            DetailRow(
              key: const ValueKey('cross_chain_deposit_address'),
              label: t.cross_chain_receive_address_label,
              value: truncateHashId(address, length: 6),
              copyable: true,
              copyValue: address,
            ),
            if (hasMemo)
              DetailRow(
                key: const ValueKey('cross_chain_deposit_memo'),
                label: t.cross_chain_receive_memo,
                value: memo,
                copyable: true,
              ),
            if (limits != null)
              DetailRow(
                key: const ValueKey('cross_chain_deposit_limits'),
                label: t.cross_chain_receive_limits_label,
                value: limits,
              ),
            if (hasRefund)
              DetailRow(
                key: const ValueKey('cross_chain_deposit_refund'),
                label: t.cross_chain_receive_refund_row,
                value: truncateHashId(refund, length: 6),
              )
            else
              _AddRefundRow(transfer: transfer),
            // Closed at first: the title keeps the coin and the network in
            // view (and the memo, where one is needed).
            CrossChainNotes(
              key: const ValueKey('cross_chain_deposit_rules'),
              bodyKey: const ValueKey('cross_chain_deposit_notes_body'),
              title: hasMemo
                  ? t.cross_chain_receive_notes_title_memo(coin, network)
                  : t.cross_chain_receive_notes_title(coin, network),
              notes: [
                if (hasRefund)
                  CrossChainNote(
                    key: const ValueKey('cross_chain_deposit_refund_scope'),
                    icon: PixIcons.info,
                    text: t.cross_chain_receive_refund_scope(coin, network),
                  )
                else
                  CrossChainNote(
                    key: const ValueKey('cross_chain_deposit_warning'),
                    icon: PixIcons.warning,
                    warning: true,
                    text: t.cross_chain_receive_warning(coin, network),
                  ),
                if (hasMemo)
                  CrossChainNote(
                    key: const ValueKey('cross_chain_deposit_memo_warning'),
                    icon: PixIcons.warning,
                    warning: true,
                    text: t.cross_chain_receive_memo_warning,
                  ),
                CrossChainNote(
                  key: const ValueKey('cross_chain_deposit_single_use'),
                  icon: PixIcons.warning,
                  warning: true,
                  text: t.cross_chain_receive_single_use_rule,
                ),
              ],
            ),
          ],
          links: [
            InCardActionButton(
              key: const ValueKey('cross_chain_deposit_share'),
              label: t.cross_chain_receive_share,
              subtitle: t.cross_chain_receive_share_subtitle(coin),
              icon: Icons.ios_share_rounded,
              onPressed: () => _shareDeposit(t, transfer, address),
            ),
          ],
        ),
      ],
    );
  }
}

/// The refund row of a transfer without a refund address. Its button opens
/// a sheet to give one, on the network of the deposit, so a payment that
/// cannot be converted comes back instead of waiting.
class _AddRefundRow extends StatelessWidget {
  const _AddRefundRow({required this.transfer});

  final CrossChainTransfer transfer;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    // The height of a row with a copy button: the button's touch target.
    return Row(
      key: const ValueKey('cross_chain_deposit_refund_add'),
      children: [
        Expanded(child: DetailLabel(t.cross_chain_receive_refund_row)),
        const SizedBox(width: 16),
        TextButton.icon(
          onPressed: () => showFloatingGlassSheet<void>(
            context,
            builder: (_) => _RefundSheet(transfer: transfer),
          ),
          icon: const PixIcon(PixIcons.add, size: 16),
          label: Text(t.cross_chain_receive_refund_add),
        ),
      ],
    );
  }
}

/// The sheet that takes the refund address of a waiting deposit. It rises
/// above the keyboard and closes once SideShift took the address.
class _RefundSheet extends StatelessWidget {
  const _RefundSheet({required this.transfer});

  final CrossChainTransfer transfer;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: GlassSheet(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GlassSheetHeader(title: t.cross_chain_transfer_refund_title),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: CrossChainRefundForm(
                key: const ValueKey('cross_chain_deposit_refund_form'),
                transferId: transfer.id,
                network: transfer.network,
                framed: false,
                autofocus: true,
                message: t.cross_chain_receive_refund_help,
                onSaved: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The live phase and the time left, as one centred line over the QR code.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.phase, required this.left});

  final CrossChainPhase phase;
  final Duration? left;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final muted = context.colors.textSecondary;
    final time = left;
    return Wrap(
      key: const ValueKey('cross_chain_deposit_status_line'),
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 4,
      children: [
        // Screen readers hear the phase when it changes.
        Semantics(
          liveRegion: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _LiveDot(color: crossChainPhaseColor(context, phase)),
              const SizedBox(width: 8),
              Text(
                crossChainPhaseLabel(t, phase),
                style: context.textTheme.titleSmall?.copyWith(
                  color: context.colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        if (time != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PixIcon(PixIcons.clock, size: 14, color: muted),
              const SizedBox(width: 6),
              Text(
                '${t.cross_chain_receive_valid_for} ',
                style: context.textTheme.bodySmall?.copyWith(color: muted),
              ),
              Text(
                crossChainTimeLeft(t, time),
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.textPrimary,
                  fontWeight: FontWeight.w600,
                  // Still digits while the countdown runs.
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// The route as the hero of the page: the coin of the other network, an
/// arrow, and the wallet's USDT on Liquid, with what arrives in the wallet.
class _RouteHero extends StatelessWidget {
  const _RouteHero({required this.coin, required this.network});

  final CrossChainCoin coin;
  final CrossChainNetwork network;

  static const double _markSize = 40;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Row(
      key: const ValueKey('cross_chain_deposit_route'),
      children: [
        ExcludeSemantics(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CrossChainRouteMark(
                coin: coin,
                network: network,
                size: _markSize,
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.arrow_forward_rounded,
                size: 18,
                color: context.colors.textTertiary,
              ),
              const SizedBox(width: 6),
              const CrossChainRouteMark(
                coin: CrossChainCoin.usdt,
                network: CrossChainNetwork.liquid,
                size: _markSize,
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            t.cross_chain_receive_arrives_as,
            style: context.textTheme.bodyMedium?.copyWith(
              color: context.colors.textSecondary,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}

/// A dot in the phase color with a ring that spreads and fades from it,
/// over and over, to say that the address is live and waits. Reduced
/// motion shows the dot alone, still.
class _LiveDot extends StatefulWidget {
  const _LiveDot({required this.color});

  final Color color;

  static const double _dot = 8;
  static const double _reach = 20;

  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Motion.durationAmbient,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.isReduced(context)) {
      _controller
        ..stop()
        ..value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    final reduced = Motion.isReduced(context);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: _LiveDot._reach,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (!reduced)
              AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final t = Curves.easeOut.transform(_controller.value);
                  final size =
                      _LiveDot._dot + (_LiveDot._reach - _LiveDot._dot) * t;
                  return Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color.withValues(alpha: 0.35 * (1 - t)),
                    ),
                  );
                },
              ),
            Container(
              width: _LiveDot._dot,
              height: _LiveDot._dot,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// The progress once the deposit arrived, as on the details of the
/// transfer: the status card with what happens now, the steps down a
/// panel, and the amounts known so far.
class _ProgressSection extends StatelessWidget {
  const _ProgressSection({required this.transfer});

  final CrossChainTransfer transfer;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final phase = transfer.phase;
    final color = crossChainPhaseColor(context, phase);
    final coin = transfer.coin.ticker;
    final deposited = transfer.depositAmount;
    final settled = transfer.amountUnits;
    final expected = transfer.settleAmount;
    final refunds =
        phase == CrossChainPhase.refunding || phase == CrossChainPhase.refunded;
    final cells = [
      if (deposited != null)
        MetaCell(
          t.cross_chain_transfer_amount_sent,
          '${localizeDecimal(t, deposited)} $coin',
        ),
      if (settled != null)
        MetaCell(
          t.cross_chain_transfer_amount_received,
          formatUsdtUnits(t, settled),
        )
      else if (expected != null && !refunds)
        MetaCell(
          t.cross_chain_transfer_amount_expected,
          '~${localizeDecimal(t, expected)} USDT',
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TxStatusPanel(
          key: const ValueKey('cross_chain_deposit_status'),
          icon: crossChainPhaseIcon(phase),
          title: crossChainPhaseLabel(t, phase),
          color: color,
          details: [_progressNote(t, phase)],
          steps: const [],
        ),
        const SizedBox(height: 12),
        CrossChainTimeline(
          key: const ValueKey('cross_chain_deposit_timeline'),
          steps: crossChainTimelineSteps(t, transfer),
          color: color,
        ),
        if (cells.isNotEmpty) ...[
          const SizedBox(height: 12),
          TxMetaPanel(cells: cells),
        ],
      ],
    );
  }

  /// What happens now that the deposit address is no longer needed.
  static String _progressNote(AppLocalizations t, CrossChainPhase phase) =>
      switch (phase) {
        CrossChainPhase.depositDetected =>
          t.cross_chain_transfer_note_deposit_detected,
        CrossChainPhase.processing => t.cross_chain_transfer_note_processing,
        CrossChainPhase.sending => t.cross_chain_transfer_note_sending_receive,
        CrossChainPhase.completed =>
          t.cross_chain_transfer_note_completed_receive,
        CrossChainPhase.refunding => t.cross_chain_transfer_note_refunding,
        CrossChainPhase.failed => t.cross_chain_transfer_note_failed,
        CrossChainPhase.needsAttention => t.cross_chain_transfer_issue_review,
        _ => t.cross_chain_transfer_note_expired,
      };
}

/// The deposit address as a QR code on a white tile. A tap copies it.
///
/// The code fills the room the page leaves on the screen, up to [maxSize],
/// so the panel under it ends near the bottom and nothing of the deposit
/// hides below the fold. After each settled layout it grows by the room
/// left under the page, or shrinks by what the page scrolls, down to
/// [minSize]; past that, on a short screen or with a large text, the page
/// scrolls. The keyboard, a new screen size or text size fit it again, both
/// ways. The limits are the ones of the wallet's own receive code.
class _DepositQr extends StatefulWidget {
  const _DepositQr({required this.address});

  final String address;

  static const double maxSize = 248;
  static const double minSize = 160;

  @override
  State<_DepositQr> createState() => _DepositQrState();
}

class _DepositQrState extends State<_DepositQr> {
  /// The size that fills the room of the page, once a layout found it.
  double? _fitted;

  /// The size the code was last laid out at.
  double? _shown;

  /// The largest size the width allows.
  double _widest = _DepositQr.maxSize;

  /// Whether a check of the room waits for the end of a frame.
  bool _checking = false;

  /// The room the previous frame showed, to tell a settled page from one
  /// that still animates its height.
  double? _seen;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A change of any of these changes the room: the next build fits the
    // code again.
    MediaQuery.sizeOf(context);
    MediaQuery.viewInsetsOf(context);
    MediaQuery.textScalerOf(context);
    _seen = null;
  }

  void _scheduleCheck() {
    if (_checking) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  /// The box the page's scroll view scrolls: all of its content, with its
  /// padding.
  RenderBox? _scrollContent() {
    final self = context.findRenderObject();
    if (self == null) return null;
    final viewport = RenderAbstractViewport.maybeOf(self);
    if (viewport == null) return null;
    RenderObject? node = self;
    while (node != null && node.parent != viewport) {
      node = node.parent;
    }
    return node is RenderBox && node.hasSize ? node : null;
  }

  /// Grows the code by the room left under the page, or shrinks it by what
  /// the page scrolls, within its limits.
  ///
  /// The page animates a change of its height (the section around the code
  /// grows and shrinks smoothly), so right after the code changes the page
  /// still shows the old height. The check acts only on a room two frames
  /// in a row agree on.
  void _check() {
    _checking = false;
    final size = _shown;
    if (!mounted || size == null) return;
    final position = Scrollable.maybeOf(context)?.position;
    final content = _scrollContent();
    if (position == null || !position.hasViewportDimension || content == null) {
      return;
    }
    // Above zero, room left under the page; below, what the page scrolls.
    final room = position.viewportDimension - content.size.height;
    final seen = _seen;
    if (seen == null || (room - seen).abs() >= 0.5) {
      _seen = room;
      _scheduleCheck();
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    _seen = null;
    final next = (size + room).floorToDouble().clamp(
      _DepositQr.minSize,
      _widest,
    );
    if ((next - size).abs() >= 1) setState(() => _fitted = next);
  }

  Future<void> _copy() async {
    final t = AppLocalizations.of(context);
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: widget.address));
    if (!mounted) return;
    AppSnackBar.success(context, t.cross_chain_receive_address_copied);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Center(
      child: MergeSemantics(
        child: Semantics(
          button: true,
          hint: t.pix_hub_copy,
          onTap: _copy,
          child: GestureDetector(
            onTap: _copy,
            child: PressScale(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final widest = (constraints.maxWidth - 2 * PixQrPanel.margin)
                      .clamp(_DepositQr.minSize, _DepositQr.maxSize);
                  _widest = widest;
                  final size = (_fitted ?? widest).clamp(
                    _DepositQr.minSize,
                    widest,
                  );
                  // Once laid out, the page tells how much room is left.
                  _shown = size;
                  _scheduleCheck();
                  return PixQrPanel(
                    key: const ValueKey('cross_chain_deposit_qr'),
                    data: widget.address,
                    size: size,
                    semanticLabel: t.cross_chain_receive_qr_label,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
