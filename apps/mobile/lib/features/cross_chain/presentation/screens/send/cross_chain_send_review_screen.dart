import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/pending_operation_banner.dart';
import 'package:mooze_mobile/features/support/domain/service_company.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_info.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_network.dart';
import '../../../domain/entities/cross_chain_quote.dart';
import '../../../routes.dart';
import '../../controllers/send/cross_chain_send_controller.dart';
import '../../cross_chain_error_text.dart';
import '../../providers/send/cross_chain_send_providers.dart';
import '../../widgets/cross_chain_icons.dart';
import '../../widgets/cross_chain_notes.dart';
import '../../widgets/cross_chain_powered_by.dart';
import '../../widgets/cross_chain_coin_mark.dart';
import '../../widgets/send/cross_chain_send_format.dart';

/// Review step of a cross-chain send, as compact as the wallet's own:
///
/// - the two amounts first, large: the USDT that leaves the wallet and the
///   coin that should arrive at the destination;
/// - right under what arrives, how long the quote holds (it ends 30 s
///   before the quote does);
/// - the destination as on the wallet's send: the address with its middle
///   shortened (a tap shows it whole), the copy button, and the coin and
///   the network under it;
/// - one panel with the rate, the fees and the usual time, and
///   the notes of the send at its foot, closed: the title of the notes
///   always says to check the network and the address, since a send to the
///   wrong one cannot be undone;
/// - "Powered by SideShift" under the panel.
///
/// The slide alone sits at the bottom; the app bar's back leads to the
/// form. An expired or used quote only offers a new one.
///
/// The screen cannot be left while the send runs: leaving would hide its
/// outcome.
class CrossChainSendReviewScreen extends ConsumerStatefulWidget {
  const CrossChainSendReviewScreen({super.key});

  @override
  ConsumerState<CrossChainSendReviewScreen> createState() =>
      _CrossChainSendReviewScreenState();
}

class _CrossChainSendReviewScreenState
    extends ConsumerState<CrossChainSendReviewScreen> {
  /// Ticks the countdown.
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  CrossChainSendController get _controller =>
      ref.read(crossChainSendControllerProvider.notifier);

  Future<void> _confirm() async {
    final moved = await _controller.confirm();
    if (!mounted) return;
    if (moved) {
      // The result replaces the review: nothing leads back to the slide.
      context.pushReplacement(CrossChainPaths.sendResult);
      return;
    }
    _showFailure();
  }

  Future<void> _refresh() async {
    final ready = await _controller.refreshQuote();
    if (!mounted || ready) return;
    _showFailure();
  }

  void _showFailure() {
    final state = ref.read(crossChainSendControllerProvider);
    final failure = state.failure;
    if (failure == null) return;
    // The backend refused the route: there is nothing left to review, and
    // the form asks for another one.
    if (state.network == null) context.pop();
    AppSnackBar.error(
      context,
      crossChainErrorText(AppLocalizations.of(context), failure),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final state = ref.watch(crossChainSendControllerProvider);
    final quote = state.quote;
    final network = state.network;
    final cutoff = state.quoteCutoff;

    if (quote == null || network == null || cutoff == null) {
      // The flow was reset under the screen: back to the form.
      return SendStatusScaffold(
        status: const SizedBox.shrink(),
        bottomAction: PrimaryButton(
          text: t.cross_chain_send_review_edit,
          onPressed: () => context.pop(),
        ),
      );
    }

    // The clock of the controller, so the slide and the countdown agree.
    final remaining = cutoff.difference(ref.read(clockProvider).now());
    final expired = remaining <= Duration.zero;
    final executing = state.phase == CrossChainSendPhase.executing;
    final quoting = state.phase == CrossChainSendPhase.quoting;
    final needsNewQuote = expired || state.quoteUsed;
    final maxFee = CrossChainSendController.maxFeeFor(quote.feeEstimateSat);
    // An earlier transfer of unknown outcome could be paid a second time:
    // the slide stays off until the core settles it. The banner says why.
    // Without L-BTC for the fee the quote only shows: the notice says why.
    final blocked =
        quote.lacksFee ||
        ref.watch(
              blockingOperationProvider((ChainId.liquid, SpendKind.crossChain)),
            ) !=
            null;

    return PopScope(
      canPop: !state.isBusy,
      child: SendFlowScaffold(
        title: t.cross_chain_send_review_title,
        canLeave: !state.isBusy,
        appBarActions: const [
          ServiceCompanyInfoButton(operation: ServiceOperation.crossChainSend),
        ],
        bottomAction: needsNewQuote
            ? PrimaryButton(
                key: const ValueKey('cross_chain_review_refresh'),
                text: t.cross_chain_send_review_refresh,
                isLoading: quoting,
                isEnabled: !state.isBusy,
                onPressed: state.isBusy ? null : _refresh,
              )
            // The send cannot be undone, so it takes a slide, not a tap.
            : SlideToConfirmButton(
                key: const ValueKey('cross_chain_review_slide'),
                text: t.cross_chain_send_review_confirm,
                isEnabled: !state.isBusy && !blocked,
                isLoading: executing,
                onSlideComplete: _confirm,
              ),
        children: [
          const PendingOperationBanner(
            wallet: ChainId.liquid,
            kind: SpendKind.crossChain,
          ),
          _AmountsHero(quote: quote, network: network),
          const SizedBox(height: 14),
          _Countdown(
            remaining: remaining,
            expired: expired,
            used: state.quoteUsed,
          ),
          const SizedBox(height: 20),
          if (quote.missingFeeSat case final missing?) ...[
            _FeeMissingNotice(missingSat: missing),
            const SizedBox(height: 20),
          ],
          if (state.quoteUsed) ...[
            SendNotice(
              key: const ValueKey('cross_chain_review_not_sent'),
              icon: PixIcons.warning,
              tone: PixTone.warning,
              message: t.cross_chain_send_review_not_sent,
            ),
            const SizedBox(height: 20),
          ],
          SendRecipient(
            key: const ValueKey('cross_chain_review_destination'),
            label: t.cross_chain_send_review_destination,
            address: state.address,
            badge: _RouteBadge(network: network),
          ),
          const SizedBox(height: 16),
          _QuoteSummary(quote: quote, network: network, maxFeeSat: maxFee),
          const SizedBox(height: 16),
          const CrossChainPoweredBy(),
        ],
      ),
    );
  }
}

/// The wallet has no L-BTC, or too little, for the Liquid fee: the review
/// shows the quote, and this says why the slide is off and where to get
/// L-BTC. The whole notice opens SWAP, like the one of the wallet's send.
class _FeeMissingNotice extends StatelessWidget {
  const _FeeMissingNotice({required this.missingSat});

  final int missingSat;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final linkColor = context.colors.textPrimary;
    return Semantics(
      button: true,
      child: SendNotice(
        key: const ValueKey('cross_chain_review_fee_missing'),
        icon: PixIcons.deposit,
        tone: PixTone.warning,
        title: t.wallet_send_lbtc_banner_title,
        message: t.cross_chain_send_review_fee_missing(
          formatSats(t, missingSat),
        ),
        onTap: () => context.go('/swap'),
        body: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  t.wallet_send_lbtc_banner_action,
                  style: context.textTheme.labelLarge?.copyWith(
                    color: linkColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              PixIcon(PixIcons.chevronRight, size: 16, color: linkColor),
            ],
          ),
        ),
      ),
    );
  }
}

/// The coin and the network of the destination, as one quiet pill under
/// the address, in place of the wallet's network badge.
class _RouteBadge extends StatelessWidget {
  const _RouteBadge({required this.network});

  final CrossChainNetworkInfo network;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Container(
      key: const ValueKey('cross_chain_review_route'),
      padding: const EdgeInsets.fromLTRB(6, 5, 10, 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: GlassStyle.of(context).lensFill,
        border: Border.all(color: AppSurfaces.hairline(context)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CrossChainNetworkIcon(network: network.network, size: 16),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              routeLabel(t, network),
              style: context.textTheme.labelMedium?.copyWith(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The top of the review: the USDT that leaves the wallet, and the coin
/// that should arrive on the network, each with its mark and a quiet line.
/// What arrives is an estimate: SideShift settles it when the USDT lands.
class _AmountsHero extends StatelessWidget {
  const _AmountsHero({required this.quote, required this.network});

  final CrossChainQuote quote;
  final CrossChainNetworkInfo network;

  static const double _markSize = 36;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Column(
      key: const ValueKey('cross_chain_review_hero'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AmountLeg(
          key: const ValueKey('cross_chain_review_paid'),
          mark: const CrossChainRouteMark(
            coin: CrossChainCoin.usdt,
            network: CrossChainNetwork.liquid,
            size: _markSize,
          ),
          digits: formatUsdtDigits(t, quote.depositUnits),
          unit: CrossChainCoin.usdt.ticker,
          caption: t.cross_chain_send_review_leaving,
        ),
        // The arrow sits under the middle of the marks.
        Padding(
          padding: const EdgeInsetsDirectional.only(
            start: _markSize / 2 - 9,
            top: 6,
            bottom: 6,
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: ExcludeSemantics(
              child: Icon(
                Icons.arrow_downward_rounded,
                size: 18,
                color: context.colors.textTertiary,
              ),
            ),
          ),
        ),
        _AmountLeg(
          key: const ValueKey('cross_chain_review_arrives'),
          mark: CrossChainRouteMark(
            coin: quote.coin,
            network: network.network,
            size: _markSize,
          ),
          digits: t.cross_chain_send_review_approx(
            localizeDecimal(t, quote.settleAmount),
          ),
          unit: quote.coin.ticker,
          caption: t.cross_chain_send_review_arriving(network.displayName),
        ),
      ],
    );
  }
}

/// One amount of [_AmountsHero]: the mark, the large amount and its line,
/// read as one by screen readers.
class _AmountLeg extends StatelessWidget {
  const _AmountLeg({
    super.key,
    required this.mark,
    required this.digits,
    required this.unit,
    required this.caption,
  });

  final Widget mark;
  final String digits;
  final String unit;
  final String caption;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Row(
        children: [
          mark,
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SendHeroAmount(digits: digits, unit: unit),
                SendQuietText(caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The network, the rate, the fees and the time. The amounts are in the
/// hero on top.
class _QuoteSummary extends StatelessWidget {
  const _QuoteSummary({
    required this.quote,
    required this.network,
    required this.maxFeeSat,
  });

  final CrossChainQuote quote;
  final CrossChainNetworkInfo network;
  final int maxFeeSat;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return SendSummaryPanel(
      key: const ValueKey('cross_chain_review_summary'),
      footer: const _ReviewNotes(),
      rows: [
        SendSummaryRow(
          label: t.cross_chain_send_review_rate,
          value: t.cross_chain_send_review_rate_value(
            localizeDecimal(t, quote.rate),
            quote.coin.ticker,
          ),
        ),
        if (quote.missingFeeSat case final missing?)
          SendSummaryRow(
            label: t.cross_chain_send_review_liquid_fee,
            value: t.cross_chain_send_review_liquid_fee_missing,
            detail: SendQuietText(
              t.cross_chain_send_review_liquid_fee_missing_detail(
                formatSats(t, missing),
              ),
              textAlign: TextAlign.end,
            ),
          )
        else
          SendSummaryRow(
            label: t.cross_chain_send_review_liquid_fee,
            value: t.cross_chain_send_review_liquid_fee_value(
              formatSats(t, quote.feeEstimateSat),
            ),
            detail: SendQuietText(
              t.cross_chain_send_review_liquid_fee_max(
                formatSats(t, maxFeeSat),
              ),
              textAlign: TextAlign.end,
            ),
          ),
        SendSummaryRow(
          label: t.cross_chain_send_review_time,
          value: crossChainSendTimeText(t, quote.network),
        ),
      ],
    );
  }
}

/// The notes of the send at the foot of the panel, closed at first so the
/// review stays short. The title stays in view either way, with the warning
/// icon: check the network and the address. Opened, it says why (a send to
/// the wrong one cannot be undone) and that the SideShift network fee is in
/// the rate. "Powered by SideShift" under the panel says who converts.
class _ReviewNotes extends StatelessWidget {
  const _ReviewNotes();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return CrossChainNotes(
      key: const ValueKey('cross_chain_review_notes'),
      bodyKey: const ValueKey('cross_chain_review_notes_body'),
      title: t.cross_chain_send_review_notes_title,
      notes: [
        CrossChainNote(
          icon: PixIcons.warning,
          warning: true,
          text: t.cross_chain_send_review_notes_irreversible,
        ),
        CrossChainNote(
          icon: PixIcons.info,
          text: t.cross_chain_send_review_fee_note,
        ),
      ],
    );
  }
}

/// Time left to send the quote, or why it cannot be sent any more, right
/// under what arrives at the destination.
///
/// Tabular figures keep the line still as it counts down. An expired quote
/// shows an alert icon with the error color.
class _Countdown extends StatelessWidget {
  const _Countdown({
    required this.remaining,
    required this.expired,
    required this.used,
  });

  final Duration remaining;
  final bool expired;
  final bool used;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    if (used) return const SizedBox.shrink();
    final color = expired
        ? context.colors.negativeColor
        : context.colors.textSecondary;
    return Row(
      key: const ValueKey('cross_chain_review_countdown'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: PixIcon(
            expired ? PixIcons.error : PixIcons.clock,
            size: 16,
            color: color,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            expired
                ? t.cross_chain_send_review_expired
                : t.cross_chain_send_review_expires_in(
                    formatCountdown(remaining),
                  ),
            style: context.textTheme.bodySmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w500,
              fontFeatures: sendTabularFigures,
            ),
          ),
        ),
      ],
    );
  }
}
