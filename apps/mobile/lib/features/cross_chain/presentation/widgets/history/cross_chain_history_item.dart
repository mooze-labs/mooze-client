import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/visibility_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart'
    show TransactionDates;
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_network.dart';
import '../../../domain/entities/cross_chain_transfer.dart';
import '../../../routes.dart' show CrossChainPaths;
import '../transfer/cross_chain_timeline.dart';
import '../transfer/cross_chain_transfer_labels.dart';
import '../cross_chain_icons.dart';
import '../send/cross_chain_send_format.dart';

/// Mask that replaces the amount while the balance is hidden.
const _amountMask = '•••••••';

/// A cross-chain transfer as a row of the transaction lists.
///
/// It looks like the other rows: the USDT coin with a direction badge, the
/// title and the phase, and the signed USDT amount with its time on the
/// right. A pill names the direction and the coin on the other network
/// ("Para USDC · Base"): the wallet's side is always USDT. The row lives
/// above the rows of the wallet, as the swaps in progress do, and a tap
/// opens the details of the transfer.
class CrossChainHistoryItem extends ConsumerWidget {
  const CrossChainHistoryItem({super.key, required this.transfer});

  final CrossChainTransfer transfer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    // True when the balance is hidden.
    final hidden = ref.watch(isVisibleProvider);
    final phase = transfer.phase;
    final color = crossChainPhaseColor(context, phase);
    final phaseLabel = crossChainPhaseLabel(t, phase);
    final asset = crossChainAssetName(transfer.coin, transfer.network);
    final isSend = transfer.direction == CrossChainDirection.send;
    final towards = isSend
        ? t.cross_chain_history_to(asset)
        : t.cross_chain_history_from(asset);
    final amount = _amount(ref, t);
    final time = TransactionDates(
      context,
      t,
    ).dayAndTime(transfer.createdAt.toLocal());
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
        t.cross_chain_history_title,
        towards,
        phaseLabel,
        if (amount != null && !hidden) amount,
        time,
      ].join(', '),
      hint: t.cross_chain_history_open,
      excludeSemantics: true,
      child: InkWell(
        onTap: () => context.push(CrossChainPaths.transferOf(transfer.id)),
        child: Container(
          color: Colors.transparent,
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                _CoinWithNetwork(network: transfer.network),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t.cross_chain_history_title,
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
                              phaseLabel,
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
                      const SizedBox(height: 4),
                      _NetworkPill(label: towards),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.4,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (amount != null)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(
                            hidden ? _amountMask : amount,
                            style: amountStyle,
                            maxLines: 1,
                          ),
                        ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerEnd,
                        child: Text(time, style: secondary, maxLines: 1),
                      ),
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

  /// The signed amount of the transfer in the wallet, always USDT: what a
  /// send paid, what a receive settled. Null while it is unknown: a receive
  /// waits for its deposit to know it. An estimate reads "~".
  String? _amount(WidgetRef ref, AppLocalizations t) {
    final units = transfer.amountUnits;
    String? formatted(int? units) => units == null
        ? null
        : ref.read(crossChainAddressRulesProvider).formatUnits(units);
    switch (transfer.direction) {
      case CrossChainDirection.send:
        final paid = formatted(units) ?? transfer.depositAmount;
        return paid == null ? null : '-${localizeDecimal(t, paid)} USDT';
      case CrossChainDirection.receive:
        final settled = formatted(units);
        if (settled != null) return '+${localizeDecimal(t, settled)} USDT';
        final estimate = transfer.settleAmount;
        return estimate == null
            ? null
            : '~${localizeDecimal(t, estimate)} USDT';
    }
  }
}

/// The wallet's USDT with the logo of the other network as its badge. The
/// sign of the amount and the pill say the direction.
class _CoinWithNetwork extends StatelessWidget {
  const _CoinWithNetwork({required this.network});

  final CrossChainNetwork network;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 40,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            SvgPicture.asset(Asset.usdt.iconPath, width: 40, height: 40),
            Positioned(
              right: -4,
              bottom: -4,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color:
                      GlassPanel.maybeToneOf(context) ??
                      AppSurfaces.panel(context).color!,
                ),
                child: CrossChainNetworkIcon(network: network, size: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The direction, the coin and the other network, as a quiet pill: "Para
/// USDC · Base".
class _NetworkPill extends StatelessWidget {
  const _NetworkPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: GlassStyle.of(context).lensFill,
        border: Border.all(color: AppSurfaces.hairline(context)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.textTheme.labelSmall?.copyWith(
          color: context.colors.textPrimary,
          fontWeight: FontWeight.w600,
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
