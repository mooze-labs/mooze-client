import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:intl/intl.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:shimmer/shimmer.dart';

import 'package:mooze_mobile/shared/entities/asset.dart' as core;
import 'package:mooze_mobile/features/settings/presentation/providers/advanced_settings_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/fee_speed_selector.dart';
import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/swap_deal_card.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../domain/entities/peg.dart';
import '../../domain/entities/peg_error.dart';
import '../helpers/peg_error_text.dart';
import '../../domain/usecases/peg_orchestrator.dart';
import '../providers/peg_quote_controller.dart';

/// Confirms a peg on the live quote of the swap screen.
///
/// A peg has no TTL, so the sheet asks for no quote when it opens. It asks
/// for one only when the user picks another fee speed for a peg-in.
class BtcLbtcConfirmBottomSheet extends ConsumerStatefulWidget {
  final BigInt amount;
  final bool isPegIn;
  final PegOrchestrator orchestrator;

  /// The live quote of the swap screen. A peg-in was priced at
  /// [feeSpeed].
  final PegQuote quote;

  /// The Bitcoin fee rates [quote] was priced with. Null for a peg-out, or
  /// when no rate could be fetched: the sheet then shows no fee speeds.
  final BitcoinFeeEstimate? feeEstimate;

  /// The speed the sheet opens on: the economic one when the advanced
  /// settings turn it on, else the normal one. Null with no [feeEstimate].
  final FeeSpeed? feeSpeed;

  /// Funds the peg. The sheet closes with its result.
  final Future<Either<PegError, PegExecution>> Function(
    int? feeRateSatPerVByte,
    PegQuote quote,
  )
  onConfirm;
  final VoidCallback? onCancel;
  final bool drain;

  const BtcLbtcConfirmBottomSheet({
    super.key,
    required this.amount,
    required this.isPegIn,
    required this.orchestrator,
    required this.quote,
    this.feeEstimate,
    this.feeSpeed,
    required this.onConfirm,
    this.onCancel,
    this.drain = false,
  });

  /// The sheet [show] has open, if any. One at a time: a double tap on Swap
  /// would otherwise stack two sheets, each able to fund a peg.
  static Object? _openSheet;

  /// Frees the guard of [sheet], unless a newer sheet holds it.
  static void _release(Object sheet) {
    if (identical(_openSheet, sheet)) _openSheet = null;
  }

  /// Opens the sheet. Its future completes with the result of the peg the
  /// user confirmed, or `null` when the sheet closed without one.
  ///
  /// While the peg runs, nothing closes the sheet: it waits for the result.
  /// While a sheet is open, a second call opens nothing and completes with
  /// `null` at once.
  static Future<Either<PegError, PegExecution>?> show(
    BuildContext context, {
    required BigInt amount,
    required bool isPegIn,
    required PegOrchestrator orchestrator,
    required PegQuote quote,
    BitcoinFeeEstimate? feeEstimate,
    FeeSpeed? feeSpeed,
    required Future<Either<PegError, PegExecution>> Function(
      int? feeRateSatPerVByte,
      PegQuote quote,
    )
    onConfirm,
    VoidCallback? onCancel,
    bool drain = false,
  }) async {
    // Taken before the first await, so a second call in the same frame
    // finds it.
    if (_openSheet != null) return null;
    final sheet = Object();
    _openSheet = sheet;
    try {
      return await showModalBottomSheet<Either<PegError, PegExecution>>(
        context: context,
        isScrollControlled: true,
        // Closed with its button: a tap outside or a drag could end it
        // while the peg runs.
        isDismissible: false,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (context) => _ReleaseOnDispose(
          sheet: sheet,
          child: BtcLbtcConfirmBottomSheet(
            amount: amount,
            isPegIn: isPegIn,
            orchestrator: orchestrator,
            quote: quote,
            feeEstimate: feeEstimate,
            feeSpeed: feeSpeed,
            onConfirm: onConfirm,
            onCancel: onCancel,
            drain: drain,
          ),
        ),
      ).whenComplete(() => onCancel?.call());
    } finally {
      // Every close pops the route and lands here, as does a sheet that
      // failed to open.
      _release(sheet);
    }
  }

  @override
  ConsumerState<BtcLbtcConfirmBottomSheet> createState() =>
      _BtcLbtcConfirmBottomSheetState();
}

class _BtcLbtcConfirmBottomSheetState
    extends ConsumerState<BtcLbtcConfirmBottomSheet> {
  bool _isConfirming = false;
  bool _isLoadingFees = false;
  bool _feesExpanded = false;
  // The speed the screen priced the quote at, so the highlighted segment
  // matches the total fees.
  late FeeSpeed _selectedFeeSpeed = widget.feeSpeed ?? FeeSpeed.medium;
  late PegQuote? _currentQuote = widget.quote;
  String? _quoteError;

  PegDirection get _direction =>
      widget.isPegIn ? PegDirection.pegIn : PegDirection.pegOut;

  Future<void> _onFeeSpeedChanged(FeeSpeed speed) async {
    setState(() {
      _selectedFeeSpeed = speed;
      _isLoadingFees = true;
    });
    await _requote(_getSelectedFeeRate());
  }

  Future<void> _requote(int? feeRate) async {
    final result = await widget.orchestrator
        .quote(
          direction: _direction,
          amountSat: widget.amount,
          feeRateSatPerVByte: feeRate,
          drain: widget.drain,
        )
        .run();

    if (!mounted) return;
    setState(() {
      result.match(
        (error) {
          _quoteError = pegErrorText(AppLocalizations.of(context), error);
          _currentQuote = null;
        },
        (quote) {
          _quoteError = null;
          _currentQuote = quote;
        },
      );
      _isLoadingFees = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(canPop: !_isConfirming, child: _sheet(context));
  }

  Widget _sheet(BuildContext context) {
    final t = AppLocalizations.of(context);
    final fromAsset = widget.isPegIn ? core.Asset.btc : core.Asset.lbtc;
    final toAsset = widget.isPegIn ? core.Asset.lbtc : core.Asset.btc;

    final quote = _currentQuote;
    final feeEstimate = widget.feeEstimate;
    final serviceFeeSat = quote?.serviceFeeSat;
    final networkFeeSat = quote?.networkFeeSat;
    final totalFeeSat = quote?.totalFeeSat;

    final int? sendAmountSats =
        quote?.amountSat.toInt() ??
        (widget.drain ? null : widget.amount.toInt());
    final receiveAmountSats = quote?.estimatedReceiveSat.toInt();

    final canConfirm =
        !_isConfirming && !_isLoadingFees && _currentQuote != null;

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
                  // Off while the peg runs: the sheet stays until its result.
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
                    // Like the refresh of the Confirm Swap sheet: a new fee
                    // speed dims the values it reprices and keeps them
                    // visible.
                    AnimatedOpacity(
                      opacity: _isLoadingFees ? 0.55 : 1.0,
                      duration: const Duration(milliseconds: 220),
                      child: SwapDealCard(
                        sendAsset: fromAsset,
                        sendAmountSats: sendAmountSats,
                        receiveAsset: toAsset,
                        receiveAmountSats: receiveAmountSats,
                        isLoadingSend: sendAmountSats == null,
                        isLoadingReceive: quote == null,
                        sendLabel: t.swap_you_send,
                        receiveLabel: t.swap_you_receive,
                        // A lens inside the glass sheet.
                        backgroundColor: GlassStyle.of(context).lensFill,
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Divider(),
                    const SizedBox(height: 16),
                    if (widget.isPegIn && feeEstimate != null) ...[
                      FeeSpeedSelector(
                        selectedSpeed: _selectedFeeSpeed,
                        // false hides the economic speed. A peg-in offers
                        // it only when the user turned it on in the
                        // advanced settings, after a warning.
                        lowFeeLoading: ref.watch(pegLowFeeEnabledProvider),
                        onSpeedChanged: _onFeeSpeedChanged,
                        lowFeeSatPerVByte: feeEstimate.lowFeeSatPerVByte,
                        mediumFeeSatPerVByte: feeEstimate.mediumFeeSatPerVByte,
                        fastFeeSatPerVByte: feeEstimate.fastFeeSatPerVByte,
                      ),
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 8),
                    ],

                    AnimatedOpacity(
                      opacity: _isLoadingFees ? 0.55 : 1.0,
                      duration: const Duration(milliseconds: 220),
                      child: _buildFeeBreakdown(
                        serviceFeeSat: serviceFeeSat,
                        networkFeeSat: networkFeeSat,
                        totalFeeSat: totalFeeSat,
                        isLoading: quote == null,
                      ),
                    ),

                    if (_quoteError != null) ...[
                      const SizedBox(height: 12),
                      _QuoteErrorNotice(message: _quoteError!),
                    ],

                    const SizedBox(height: 16),
                    Center(
                      child: Text(
                        'Powered by sideswap.io',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: context.colors.textTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            SlideToConfirmButton(
              text: _isConfirming ? t.common_confirming : t.swap_confirm_title,
              isLoading: _isConfirming || _isLoadingFees,
              onSlideComplete: canConfirm ? _handleConfirm : () {},
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildFeeBreakdown({
    required BigInt? serviceFeeSat,
    required BigInt? networkFeeSat,
    required BigInt? totalFeeSat,
    required bool isLoading,
  }) {
    final t = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toString();

    String formatSats(BigInt s) =>
        '${NumberFormat('#,##0', locale).format(s.toInt())} sats';

    // ── Total fees row (collapsible) ──────────────────────────────────
    // Mirrors `_FeesSection` in `confirm_swap_bottom_sheet.dart`:
    // one row showing the total, tap to expand → server + tx breakdown.
    // The "sending" / "receiving" rows that used to live here have
    // been removed because the SwapDealCard already surfaces both
    // amounts above this section.
    final Widget totalValue = (isLoading || totalFeeSat == null)
        ? _ShimmerBlock(width: 80, height: 16)
        : Text(
            formatSats(totalFeeSat),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Estimate — kept as a small helper because peg swaps take
        // minutes (unlike Sideswap asset swaps which are instant), so
        // users still need this context.
        Row(
          children: [
            Icon(
              Icons.schedule,
              size: 14,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
            const SizedBox(width: 6),
            Text(
              '${t.swap_confirm_estimate} · ${_getEstimatedTime()}',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: isLoading
                ? null
                : () => setState(() => _feesExpanded = !_feesExpanded),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.receipt_long_outlined,
                        size: 16,
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.6,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        t.swap_confirm_total_fees_short,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                      const Spacer(),
                      totalValue,
                      const SizedBox(width: 4),
                      if (!isLoading)
                        AnimatedRotation(
                          turns: _feesExpanded ? 0.5 : 0.0,
                          duration: const Duration(milliseconds: 180),
                          child: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 18,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.6,
                            ),
                          ),
                        ),
                    ],
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child:
                        (_feesExpanded &&
                            !isLoading &&
                            serviceFeeSat != null &&
                            networkFeeSat != null)
                        ? Padding(
                            padding: const EdgeInsets.only(top: 10, left: 24),
                            child: Column(
                              children: [
                                _BreakdownRow(
                                  label: t.swap_confirm_server_fee,
                                  value: formatSats(serviceFeeSat),
                                ),
                                const SizedBox(height: 6),
                                _BreakdownRow(
                                  label: t.swap_confirm_tx_fee,
                                  value: formatSats(networkFeeSat),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _getEstimatedTime() {
    // A peg-out settles once the Liquid deposit confirms — minutes, and it
    // does not vary with the Bitcoin fee rate the selector controls.
    if (!widget.isPegIn) return '~10 minutos';

    switch (_selectedFeeSpeed) {
      case FeeSpeed.low:
        return '~60+ minutos';
      case FeeSpeed.medium:
        return '~30 minutos';
      case FeeSpeed.fast:
        return '~10 minutos';
    }
  }

  /// The rate of the selected speed, or null when the wallet chose it.
  int? _getSelectedFeeRate() {
    final fees = widget.feeEstimate;
    return fees == null ? null : feeRateFor(fees, _selectedFeeSpeed);
  }

  Future<void> _handleConfirm() async {
    if (_isConfirming) return;

    setState(() => _isConfirming = true);

    try {
      // The slider is inert until a quote exists, so this is non-null in
      // practice. Default to zero just to keep the callback total.
      // `canConfirm` gates the slider on a non-null quote, so this cannot be
      // null here — and if it somehow were, confirming with invented figures
      // is worse than doing nothing.
      final quote = _currentQuote;
      if (quote == null) return;
      final result = await widget.onConfirm(_getSelectedFeeRate(), quote);
      if (!mounted) return;
      setState(() => _isConfirming = false);
      _close(result);
    } finally {
      if (mounted && _isConfirming) {
        setState(() => _isConfirming = false);
      }
    }
  }

  /// Closes this sheet with [result]: its own route only, never one pushed
  /// on top of it, nor the page it is placed on outside a sheet.
  void _close(Either<PegError, PegExecution>? result) {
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

/// Frees the guard of [BtcLbtcConfirmBottomSheet.show] when the sheet
/// leaves the tree. A sheet whose navigator goes away is disposed without a
/// pop, so its future never completes: the guard would stay taken, and no
/// peg sheet would open again.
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
    BtcLbtcConfirmBottomSheet._release(widget.sheet);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Inline notice for a failed quote, so the sheet explains itself instead of
/// sitting with a permanently inert slider.
class _QuoteErrorNotice extends StatelessWidget {
  final String message;
  const _QuoteErrorNotice({required this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.error.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 16, color: theme.colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Single breakdown row inside the expanded fees panel
/// ("Server fee · 100 sats", "Transaction fee · 26 sats"). Mirrors
/// `_SubFeeRow` in the Sideswap asset-swap confirm sheet.
class _BreakdownRow extends StatelessWidget {
  final String label;
  final String value;
  const _BreakdownRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
        const Spacer(),
        Text(
          value,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
          ),
        ),
      ],
    );
  }
}

/// Shimmer placeholder used while fees are being estimated. Matches the
/// shape used by the Sideswap confirm sheet's `_ShimmerBlock` so both
/// loading states feel like the same component.
class _ShimmerBlock extends StatelessWidget {
  final double width;
  final double height;

  const _ShimmerBlock({required this.width, required this.height});

  @override
  Widget build(BuildContext context) {
    final base = context.colors.baseColor;
    final highlight = context.colors.highlightColor;
    return Shimmer.fromColors(
      baseColor: base,
      highlightColor: highlight,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: base,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
  }
}
