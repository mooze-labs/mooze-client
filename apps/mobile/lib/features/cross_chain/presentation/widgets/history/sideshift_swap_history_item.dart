import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/visibility_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart'
    show TransactionDates;
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_transfer.dart';
import '../../../domain/entities/sideshift_swap.dart';
import '../../../routes.dart' show CrossChainPaths;
import '../swap/sideshift_swap_labels.dart';
import '../transfer/cross_chain_timeline.dart';

/// Mask that replaces the amounts while the balance is hidden.
const _amountMask = '•••••••';

/// A swap through SideShift as a row of the transaction lists.
///
/// It looks like the other swap rows: the two coins, "Swap: BTC para
/// USDT", the phase and the time, and on the right what the wallet gave
/// with what arrives below it. It lives above the rows of the wallet, as
/// the sends to other networks do, and a tap opens the details of the swap.
class SideshiftSwapHistoryItem extends ConsumerWidget {
  const SideshiftSwapHistoryItem({super.key, required this.swap});

  final SideshiftSwapTransfer swap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    // True when the balance is hidden.
    final hidden = ref.watch(isVisibleProvider);
    final phase = swap.phase;
    final color = crossChainPhaseColor(context, phase);
    final phaseLabel = sideshiftSwapPhaseLabel(t, phase);
    final title = t.wallet_tx_swap_pair(
      swap.pair.from.ticker,
      swap.pair.to.ticker,
    );
    final amounts = SideshiftSwapAmounts.of(t, swap, short: true);
    final given = switch (amounts.sent) {
      final sent? => '-${sent.text}',
      null => null,
    };
    // What arrives, while it can still arrive or once it did.
    final arriving = switch (amounts.settle) {
      final settle?
          when sideshiftSwapRuns(phase) || phase == CrossChainPhase.completed =>
        '+${settle.text}',
      _ => null,
    };
    final time = TransactionDates(
      context,
      t,
    ).dayAndTime(swap.createdAt.toLocal());
    final problem =
        phase == CrossChainPhase.needsAttention ||
        phase == CrossChainPhase.failed;
    // Money that did not move, or came back, reads as struck through.
    final struck =
        phase == CrossChainPhase.failed ||
        phase == CrossChainPhase.expired ||
        phase == CrossChainPhase.refunded;
    final secondary = context.textTheme.bodySmall?.copyWith(
      color: context.colors.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    var amountStyle = context.textTheme.bodyLarge?.copyWith(
      color: context.colors.textPrimary,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    if (struck) {
      final muted = context.colors.textTertiary;
      amountStyle = amountStyle?.copyWith(
        color: muted,
        decoration: TextDecoration.lineThrough,
        decorationColor: muted,
      );
    }

    return Semantics(
      button: true,
      label: [
        title,
        phaseLabel,
        if (given != null && !hidden) given,
        if (arriving != null && !hidden) arriving,
        time,
      ].join(', '),
      hint: t.cross_chain_history_open,
      excludeSemantics: true,
      child: InkWell(
        onTap: () => context.push(CrossChainPaths.swapOf(swap.id)),
        child: Container(
          color: Colors.transparent,
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                _SwapCoins(from: swap.pair.from, to: swap.pair.to),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: context.textTheme.bodyLarge?.copyWith(
                          color: context.colors.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (problem)
                            Icon(Icons.error_outline, size: 12, color: color)
                          else
                            _Dot(color: color),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              '$phaseLabel · $time',
                              style: context.textTheme.bodySmall?.copyWith(
                                color: context.colors.textSecondary,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // The amounts take at most 45% of the row, as on the other
                // rows. A wider amount scales down.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.45,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (given != null)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(
                            hidden ? _amountMask : given,
                            style: amountStyle,
                            maxLines: 1,
                          ),
                        ),
                      if (arriving != null && !hidden) ...[
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(arriving, style: secondary, maxLines: 1),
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
    );
  }
}

/// Two overlapping coins: the asset given on top left, the asset received
/// on bottom right. Same metrics as the swap icon of the transaction rows.
class _SwapCoins extends StatelessWidget {
  const _SwapCoins({required this.from, required this.to});

  final Asset from;
  final Asset to;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 40,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 1,
              child: ClipOval(
                child: SvgPicture.asset(from.iconPath, width: 27, height: 27),
              ),
            ),
            Positioned(
              right: 0,
              bottom: 1,
              child: ClipOval(
                child: SvgPicture.asset(to.iconPath, width: 27, height: 27),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}
