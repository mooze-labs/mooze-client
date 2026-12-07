import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_copy_field.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/stage/stage_palette.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_failure.dart';
import '../../../domain/entities/cross_chain_quote.dart';
import '../../../routes.dart';
import '../../controllers/send/cross_chain_send_controller.dart';
import '../../cross_chain_error_text.dart';
import '../../providers/send/cross_chain_send_providers.dart';
import '../../widgets/cross_chain_conversion_scene.dart';
import '../../widgets/send/cross_chain_send_format.dart';
import '../../widgets/transfer/cross_chain_transfer_labels.dart';

/// Outcome of a confirmed cross-chain send.
///
/// - Sent: the deposit left the wallet and SideShift converts it. The
///   screen follows the end of the wallet's send ([_SentView]): the
///   conversion of the wallet's USDT into the coin of the other network
///   plays on the stage, then the title, the amount and the addresses show.
///   It says "sent for conversion", never "completed": that comes only with
///   the confirmation on the destination network, on the details.
/// - Outcome unknown: the app cannot tell whether a transfer was created or
///   paid. The screen says what is known, offers no new send, and plays
///   nothing.
///
/// Back leaves for home: the flow behind it is over.
class CrossChainSendResultScreen extends ConsumerWidget {
  const CrossChainSendResultScreen({super.key});

  /// Opens the details of transfer [id] over home, so back from the
  /// details returns home and not to the finished flow.
  static void openTransfer(BuildContext context, String id) {
    final router = GoRouter.of(context);
    router.go('/home');
    // `push` stacks on the current pages: it waits until home has replaced
    // the flow, after this frame.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => router.push(CrossChainPaths.transferOf(id)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(crossChainSendControllerProvider);
    final result = state.result;
    final sent = state.phase == CrossChainSendPhase.sent && result != null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/home');
      },
      child: sent
          ? _SentView(state: state, result: result)
          : _UnknownView(state: state),
    );
  }
}

/// The end of a send that left the wallet, on the stage of the
/// celebrations: black in the dark theme, pearl in the light one, as the
/// wallet's send and the swap end.
///
/// The [CrossChainSendScene] plays first. The title and the amount show
/// once the coin of the other network lands, then the addresses and the
/// buttons. The scene starts once the route is in place; under reduced
/// motion everything shows at once, with one light haptic.
class _SentView extends StatefulWidget {
  const _SentView({required this.state, required this.result});

  final CrossChainSendState state;
  final CrossChainSendResult result;

  @override
  State<_SentView> createState() => _SentViewState();
}

class _SentViewState extends State<_SentView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Motion.durationConversion,
  );

  /// The title and the amount, once the coin lands.
  late final Animation<double> _reveal = _interval(0.7, 0.95);

  /// The addresses and the buttons, last.
  late final Animation<double> _details = _interval(0.8, 1);

  bool _started = false;

  Animation<double> _interval(double begin, double end) => CurvedAnimation(
    parent: _controller,
    curve: Interval(begin, end, curve: Motion.curveEnter),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (Motion.isReduced(context)) {
      _controller.value = 1;
      HapticFeedback.lightImpact();
      return;
    }
    final route = ModalRoute.of(context);
    // On the first frame of a push the route is built offstage, where its
    // animation reads as complete. The check waits for the next frame.
    if (route != null && route.offstage) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _startOnceInPlace(route),
      );
    } else {
      _startOnceInPlace(route);
    }
  }

  /// Starts the scene once [route] is in place, at once if it already is.
  void _startOnceInPlace(ModalRoute<Object?>? route) {
    if (!mounted) return;
    final entrance = route?.animation;
    if (entrance == null || entrance.isCompleted) {
      _controller.forward();
      return;
    }
    void start(AnimationStatus status) {
      if (status != AnimationStatus.completed) return;
      entrance.removeStatusListener(start);
      if (mounted) _controller.forward();
    }

    entrance.addStatusListener(start);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final state = widget.state;
    final transfer = widget.result.transfer;
    final txid = widget.result.txid;
    final info = state.network;
    final coin = info?.coin ?? transfer.coin;
    final networkName =
        info?.displayName ?? crossChainNetworkName(transfer.network);
    final paidUnits = transfer.amountUnits ?? state.quote?.depositUnits;
    final settle = transfer.settleAmount ?? state.quote?.settleAmount;
    final memo = state.memo.trim();
    final showsMemo = (info?.needsMemo ?? false) && memo.isNotEmpty;
    // The scene plays on the page of its stage: black in the dark theme,
    // pearl in the light one.
    final palette = StagePalette.of(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: palette.isDark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: palette.page,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    // The shockwave crosses the whole screen.
                    clipBehavior: Clip.none,
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CrossChainSendScene(
                          coin: coin,
                          network: transfer.network,
                          animation: _controller,
                        ),
                        FadeTransition(
                          opacity: _reveal,
                          child: ScaleTransition(
                            scale: Tween<double>(
                              begin: 0.9,
                              end: 1,
                            ).animate(_reveal),
                            child: _Headline(
                              key: const ValueKey('cross_chain_result_sent'),
                              title: t.cross_chain_send_sent_title,
                              message: t.cross_chain_send_sent_body(
                                networkName,
                                coin.ticker,
                              ),
                              child: paidUnits == null
                                  ? null
                                  : _SentAmount(
                                      digits: formatUsdtDigits(t, paidUnits),
                                      destination: settle == null
                                          ? null
                                          : t.cross_chain_transfer_hero_destination_expected(
                                              '${localizeDecimal(t, settle)} '
                                              '${coin.ticker}',
                                              networkName,
                                            ),
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 28),
                        FadeTransition(
                          opacity: _details,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              PixCopyField(
                                key: const ValueKey(
                                  'cross_chain_result_destination',
                                ),
                                label: t.cross_chain_transfer_destination,
                                value: transfer.counterpartyAddress,
                                icon: PixIcons.send,
                              ),
                              if (showsMemo) ...[
                                const SizedBox(height: 10),
                                PixCopyField(
                                  key: const ValueKey(
                                    'cross_chain_result_memo',
                                  ),
                                  label: t.cross_chain_send_sent_memo,
                                  value: memo,
                                  icon: PixIcons.info,
                                ),
                              ],
                              if (txid != null && txid.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                PixCopyField(
                                  key: const ValueKey(
                                    'cross_chain_result_txid',
                                  ),
                                  label: t.cross_chain_transfer_funding_tx,
                                  value: txid,
                                  icon: PixIcons.receipt,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                // A fade never blocks the tap: the buttons work from the
                // first frame.
                child: FadeTransition(
                  opacity: _details,
                  child: _Actions(transferId: transfer.id),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The title, the message, and the amount under the coins.
class _Headline extends StatelessWidget {
  const _Headline({
    super.key,
    required this.title,
    required this.message,
    this.child,
  });

  final String title;
  final String message;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Semantics(
          liveRegion: true,
          header: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: context.textTheme.headlineSmall?.copyWith(
              color: context.colors.textPrimary,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: context.textTheme.bodyMedium?.copyWith(
            color: context.colors.textSecondary,
            height: 1.45,
          ),
        ),
        if (child case final child?) ...[const SizedBox(height: 20), child],
      ],
    );
  }
}

/// The "Enviado" caption, the USDT that left the wallet, and what the
/// destination should get on the other network.
class _SentAmount extends StatelessWidget {
  const _SentAmount({required this.digits, this.destination});

  final String digits;
  final String? destination;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final muted = context.colors.textSecondary;
    return Column(
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PixIcon(PixIcons.send, size: 16, color: muted),
            const SizedBox(width: 6),
            Text(
              t.tx_sent_status_label,
              style: context.textTheme.labelLarge?.copyWith(
                color: muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SendHeroAmount(
          key: const ValueKey('cross_chain_result_amount'),
          digits: digits,
          unit: 'USDT',
          alignment: Alignment.center,
        ),
        if (destination case final destination?) ...[
          const SizedBox(height: 6),
          Text(
            destination,
            key: const ValueKey('cross_chain_result_destination_amount'),
            textAlign: TextAlign.center,
            style: context.textTheme.bodyMedium?.copyWith(
              color: muted,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }
}

/// Follow the transfer, the main action, or go home.
class _Actions extends StatelessWidget {
  const _Actions({this.transferId});

  /// The transfer to follow; none when it is unknown.
  final String? transferId;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final id = transferId;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (id != null) ...[
          PrimaryButton(
            key: const ValueKey('cross_chain_result_track'),
            text: t.cross_chain_send_sent_track,
            onPressed: () =>
                CrossChainSendResultScreen.openTransfer(context, id),
          ),
          const SizedBox(height: 4),
        ],
        TextButton(
          key: const ValueKey('cross_chain_result_home'),
          onPressed: () => context.go('/home'),
          style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
          child: Text(t.cross_chain_common_home),
        ),
      ],
    );
  }
}

/// A send whose outcome the app cannot tell: what is known, and no new
/// send. Nothing plays: nothing may have moved.
class _UnknownView extends StatelessWidget {
  const _UnknownView({required this.state});

  final CrossChainSendState state;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final result = state.result;
    return SendStatusScaffold(
      status: PixStatusView(
        key: const ValueKey('cross_chain_result_unknown'),
        kind: PixStatusKind.pending,
        title: t.cross_chain_send_unknown_title,
        message: _unknownBody(t, state),
        child: result == null
            ? null
            : SendSummaryPanel(
                rows: [
                  if (result.transfer.amountUnits case final units?)
                    SendSummaryRow(
                      label: t.cross_chain_send_review_amount_sent,
                      value: formatUsdtUnits(t, units),
                    ),
                  if (state.network case final info?)
                    SendSummaryRow(
                      label: t.cross_chain_send_network_label,
                      value: routeLabel(t, info),
                    ),
                ],
              ),
      ),
      bottomAction: _Actions(transferId: result?.transfer.id),
    );
  }

  /// What is known of a send whose outcome is unknown. None of the texts
  /// offers to send again.
  static String _unknownBody(AppLocalizations t, CrossChainSendState state) {
    // The deposit was signed; its broadcast got no answer.
    if (state.result?.outcomeUnknown ?? false) {
      return t.cross_chain_send_unknown_broadcast_body;
    }
    final failure = state.failure;
    // The creation of the transfer got no answer: nothing was paid.
    if (failure?.code == CrossChainErrorCode.outcomeUnknown) {
      return crossChainErrorCodeText(t, CrossChainErrorCode.outcomeUnknown);
    }
    return t.cross_chain_send_unknown_generic_body;
  }
}
