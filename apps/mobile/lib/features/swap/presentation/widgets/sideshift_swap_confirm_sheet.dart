import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/cross_chain_powered_by.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../helpers/sideshift_swap_error_text.dart';
import '../providers/sideshift_swap_quote_controller.dart';
import '../utils/sideshift_swap_format.dart';
import 'confirm_sheet_hold.dart';
import 'swap_deal_card.dart';

/// What the user confirmed in the sheet, and what its deposit did.
class SideshiftSwapConfirmation {
  const SideshiftSwapConfirmation({required this.quote, required this.result});

  final SideshiftSwapQuote quote;
  final Either<CrossChainFailure, SideshiftSwapResult> result;
}

/// Confirms a swap through SideShift on the quote of the swap screen.
///
/// The quote is fixed: the user receives exactly what it says, until
/// [sideshiftSwapExpirySafety] before it expires. The sheet counts down to
/// that moment; past it, the slide is off and the user asks a new quote.
class SideshiftSwapConfirmSheet extends ConsumerStatefulWidget {
  const SideshiftSwapConfirmSheet({
    super.key,
    required this.request,
    required this.onConfirm,
  });

  /// The amount of the swap screen. The sheet shows the quote of it that
  /// [sideshiftSwapQuoteControllerProvider] holds.
  final SideshiftSwapQuoteRequest request;

  /// Pays the deposit of the confirmed quote. The sheet closes with its
  /// result.
  final Future<Either<CrossChainFailure, SideshiftSwapResult>> Function(
    SideshiftSwapQuote quote,
  )
  onConfirm;

  /// The sheet [show] has open, if any. One at a time: a double tap on Swap
  /// would otherwise stack two sheets, each able to pay a deposit.
  static Object? _openSheet;

  static void _release(Object sheet) {
    if (identical(_openSheet, sheet)) _openSheet = null;
  }

  /// Opens the sheet. Its future completes with what the user confirmed,
  /// or `null` when the sheet closed without a swap, or when another sheet
  /// is already open.
  static Future<SideshiftSwapConfirmation?> show(
    BuildContext context, {
    required SideshiftSwapQuoteRequest request,
    required Future<Either<CrossChainFailure, SideshiftSwapResult>> Function(
      SideshiftSwapQuote quote,
    )
    onConfirm,
  }) async {
    // Taken before the first await, so a second call in the same frame
    // finds it.
    if (_openSheet != null) return null;
    final sheet = Object();
    _openSheet = sheet;
    try {
      return await showModalBottomSheet<SideshiftSwapConfirmation>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (context) => _ReleaseOnDispose(
          sheet: sheet,
          child: SideshiftSwapConfirmSheet(
            request: request,
            onConfirm: onConfirm,
          ),
        ),
      );
    } finally {
      _release(sheet);
    }
  }

  @override
  ConsumerState<SideshiftSwapConfirmSheet> createState() =>
      _SideshiftSwapConfirmSheetState();
}

class _SideshiftSwapConfirmSheetState
    extends ConsumerState<SideshiftSwapConfirmSheet> {
  bool _isConfirming = false;

  /// Redraws the countdown each second.
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    // A quote about to run out is asked again before the user slides.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = ref.read(sideshiftSwapQuoteControllerProvider);
      final quote = state.quoteFor(widget.request);
      final now = ref.read(clockProvider).now();
      if (quote == null ||
          quote.expiresAt.difference(now) <= sideshiftSwapRefreshLead) {
        unawaited(
          ref.read(sideshiftSwapQuoteControllerProvider.notifier).refresh(),
        );
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConfirmSheetHold(held: _isConfirming, child: _sheet(context));
  }

  Widget _sheet(BuildContext context) {
    final t = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final request = widget.request;
    final pair = request.pair;
    final state = ref.watch(sideshiftSwapQuoteControllerProvider);
    final controller = ref.read(sideshiftSwapQuoteControllerProvider.notifier);
    final now = ref.read(clockProvider).now();

    final quote = state.quoteFor(request);
    final loading = state.isLoadingFor(request);
    final failure = state.failureFor(request);
    final cutoff = state.cutoff;
    final left = cutoff?.difference(now);
    final expired =
        quote != null &&
        state.isReadyFor(request) &&
        (left == null || left <= Duration.zero);
    final canConfirm = !_isConfirming && state.canConfirm(request, now);

    return PlatformSafeArea(
      child: GlassSheet(
        constraints: BoxConstraints(
          minHeight: MediaQuery.of(context).size.height * 0.5,
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                // Balances the close button, so the title stays centred.
                const SizedBox(width: 48),
                Expanded(
                  child: Text(
                    t.swap_confirm_title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  // Off while the deposit is paid: the sheet stays until
                  // its result.
                  onPressed: _isConfirming ? null : () => _close(null),
                  tooltip: t.swap_close,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    const SizedBox(height: 16),
                    // A new quote dims the values it replaces and keeps
                    // them visible.
                    AnimatedOpacity(
                      opacity: loading ? 0.55 : 1.0,
                      duration: const Duration(milliseconds: 220),
                      child: Column(
                        children: [
                          SwapDealCard(
                            sendAsset: pair.from,
                            sendAmountSats: request.depositUnits,
                            receiveAsset: pair.to,
                            receiveAmountSats: quote?.settleUnits,
                            isLoadingReceive: quote == null,
                            sendLabel: t.swap_you_send,
                            receiveLabel: t.swap_you_receive,
                            // A lens inside the glass sheet.
                            backgroundColor: GlassStyle.of(context).lensFill,
                          ),
                          if (quote != null) ...[
                            const SizedBox(height: 14),
                            _InfoLine(
                              icon: Icons.swap_horiz,
                              text:
                                  '${t.swap_rate_label} · '
                                  '${t.swap_rate_line(pair.from.ticker, SideshiftSwapFormat.rate(quote, locale), pair.to.displayUnit)}',
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Divider(),
                    const SizedBox(height: 12),
                    AnimatedOpacity(
                      opacity: loading ? 0.55 : 1.0,
                      duration: const Duration(milliseconds: 220),
                      child: _FeeRow(
                        label: t.swap_sideshift_network_fee,
                        value: quote == null
                            ? null
                            : SideshiftSwapFormat.fee(quote, locale),
                      ),
                    ),
                    if (quote?.paysFeeInAsset ?? false) ...[
                      const SizedBox(height: 8),
                      _InfoLine(
                        icon: Icons.info_outline,
                        text: t.swap_sideshift_fee_in_asset_note(
                          pair.from.ticker,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    _InfoLine(
                      icon: Icons.verified_outlined,
                      text: t.swap_sideshift_refund_note,
                    ),
                    if (failure != null) ...[
                      const SizedBox(height: 12),
                      _Notice(
                        message: sideshiftSwapErrorText(t, failure),
                        action: t.common_retry,
                        onAction: controller.refresh,
                      ),
                    ] else if (expired) ...[
                      const SizedBox(height: 12),
                      _Notice(
                        message: t.cross_chain_error_quote_expired,
                        action: t.swap_refresh_action,
                        onAction: controller.refresh,
                      ),
                    ] else if (quote != null && left != null) ...[
                      const SizedBox(height: 12),
                      _Countdown(
                        left: left,
                        total: _lifetime(state, cutoff),
                        loading: loading,
                        label: t.swap_sideshift_quote_valid_for(
                          SideshiftSwapFormat.timeLeft(left),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const CrossChainPoweredBy(),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            SlideToConfirmButton(
              text: _isConfirming ? t.common_confirming : t.swap_confirm_title,
              isLoading: _isConfirming || loading,
              isEnabled: canConfirm || _isConfirming,
              onSlideComplete: canConfirm ? _confirm : () {},
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  /// The time the quote could be confirmed in, from its arrival to its
  /// cutoff, for the ring of the countdown.
  Duration? _lifetime(SideshiftSwapQuoteState state, DateTime? cutoff) {
    final quotedAt = state.quotedAt;
    if (quotedAt == null || cutoff == null) return null;
    final lifetime = cutoff.difference(quotedAt);
    return lifetime > Duration.zero ? lifetime : null;
  }

  Future<void> _confirm() async {
    if (_isConfirming) return;
    final state = ref.read(sideshiftSwapQuoteControllerProvider);
    final quote = state.quoteFor(widget.request);
    // Checked again at the slide: the countdown redraws once a second.
    if (quote == null ||
        !state.canConfirm(widget.request, ref.read(clockProvider).now())) {
      return;
    }
    setState(() => _isConfirming = true);
    try {
      final result = await widget.onConfirm(quote);
      if (!mounted) return;
      setState(() => _isConfirming = false);
      _close(SideshiftSwapConfirmation(quote: quote, result: result));
    } finally {
      if (mounted && _isConfirming) setState(() => _isConfirming = false);
    }
  }

  /// Closes this sheet with [result]: its own route only, never one pushed
  /// on top of it.
  void _close(SideshiftSwapConfirmation? result) {
    final route = ModalRoute.of(context);
    if (route is! PopupRoute) return;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop(result);
    } else if (route.isActive) {
      navigator.removeRoute(route, result);
    }
  }
}

/// Frees the guard of [SideshiftSwapConfirmSheet.show] when the sheet
/// leaves the tree without a pop, as when its navigator goes away.
class _ReleaseOnDispose extends StatefulWidget {
  const _ReleaseOnDispose({required this.sheet, required this.child});

  final Object sheet;
  final Widget child;

  @override
  State<_ReleaseOnDispose> createState() => _ReleaseOnDisposeState();
}

class _ReleaseOnDisposeState extends State<_ReleaseOnDispose> {
  @override
  void dispose() {
    SideshiftSwapConfirmSheet._release(widget.sheet);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The network fee of the deposit; a dash until the quote arrives.
class _FeeRow extends StatelessWidget {
  const _FeeRow({required this.label, required this.value});

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(
          Icons.receipt_long_outlined,
          size: 16,
          color: context.colors.textSecondary,
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
        const Spacer(),
        Text(
          value ?? '—',
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.textSecondary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 14, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// A quote that failed or expired, with the action that asks a new one.
class _Notice extends StatelessWidget {
  const _Notice({
    required this.message,
    required this.action,
    required this.onAction,
  });

  final String message;
  final String action;
  final Future<void> Function() onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = context.appColors.warning;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => onAction(),
            style: TextButton.styleFrom(
              foregroundColor: color,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(action),
          ),
        ],
      ),
    );
  }
}

/// The time left to confirm the quote: a ring that fills as it runs out,
/// in the tones of the other confirm sheet.
class _Countdown extends StatelessWidget {
  const _Countdown({
    required this.left,
    required this.total,
    required this.loading,
    required this.label,
  });

  final Duration left;
  final Duration? total;
  final bool loading;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = left >= const Duration(minutes: 1)
        ? theme.colorScheme.tertiary
        : left >= const Duration(seconds: 15)
        ? context.appColors.warning
        : theme.colorScheme.error;
    final full = total;
    final progress = full == null
        ? null
        : (1.0 - left.inMilliseconds / full.inMilliseconds).clamp(0.0, 1.0);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            value: loading ? null : progress,
            strokeWidth: 2,
            backgroundColor: color.withValues(alpha: 0.15),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
