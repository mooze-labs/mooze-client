import 'package:flutter/material.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_network.dart';
import 'cross_chain_coin_mark.dart';

/// One coin the sender can pay with, as a choice of a pair: the coin mark,
/// the ticker and how many networks carry it, and a mark when chosen.
///
/// It has the shape of the network options below it, so the two choices
/// read as one form. The chosen tile takes a brand rim and a check, so the
/// choice never depends on color alone.
class CrossChainCoinOption extends StatelessWidget {
  const CrossChainCoinOption({
    super.key,
    required this.coin,
    required this.networkCount,
    required this.selected,
    required this.onTap,
  });

  final CrossChainCoin coin;

  /// Routes of [coin] the app offers.
  final int networkCount;
  final bool selected;

  /// Null while the choice is locked.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final primary = context.colors.primaryColor;
    final duration = Motion.of(context, Motion.durationFast);
    const radius = BorderRadius.all(Radius.circular(16));
    final networks = t.cross_chain_receive_coin_networks(networkCount);

    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: '${coin.ticker}, $networks',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: AnimatedContainer(
            duration: duration,
            curve: Motion.curveMove,
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            decoration: BoxDecoration(
              borderRadius: radius,
              color: selected
                  ? primary.withValues(alpha: 0.08)
                  : GlassStyle.of(context).lensFill,
              border: Border.all(
                color: selected ? primary : AppSurfaces.hairline(context),
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                CrossChainCoinMark(coin: coin),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        coin.ticker,
                        style: context.textTheme.titleSmall?.copyWith(
                          color: context.colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        networks,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedSwitcher(
                  duration: duration,
                  child: selected
                      ? Icon(
                          Icons.check_circle_rounded,
                          key: const ValueKey('on'),
                          size: 22,
                          color: primary,
                        )
                      : Icon(
                          Icons.radio_button_unchecked_rounded,
                          key: const ValueKey('off'),
                          size: 22,
                          color: context.colors.textTertiary,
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
