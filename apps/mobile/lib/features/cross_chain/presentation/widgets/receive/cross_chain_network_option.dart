import 'package:flutter/material.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_network.dart';
import 'cross_chain_coin_mark.dart';

/// One route the coin can come from, as a choice of a group: the coin
/// mark, the network name, the coin with the token standard that exchanges
/// print ("USDT · TRC-20"), and a mark when chosen.
///
/// The chosen tile takes a brand rim and a check, so the choice never
/// depends on color alone.
class CrossChainNetworkOption extends StatelessWidget {
  const CrossChainNetworkOption({
    super.key,
    required this.info,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final CrossChainNetworkInfo info;
  final bool selected;

  /// A tile for a grid of two per row: the marks on top, the name and the
  /// coin under them.
  final bool compact;

  /// Null while the choice is locked.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final primary = context.colors.primaryColor;
    final duration = Motion.of(context, Motion.durationFast);
    const radius = BorderRadius.all(Radius.circular(16));
    final standard = switch (info.tokenStandard) {
      final s? when s.isNotEmpty => s,
      _ => null,
    };
    final ticker = info.coin.ticker;
    final name = Text(
      info.displayName,
      style: context.textTheme.titleSmall?.copyWith(
        color: context.colors.textPrimary,
        fontWeight: FontWeight.w600,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final subtitle = Text(
      standard == null ? ticker : '$ticker · $standard',
      style: context.textTheme.bodySmall?.copyWith(
        color: context.colors.textSecondary,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final check = AnimatedSwitcher(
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
    );

    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: [info.displayName, ticker, ?standard].join(', '),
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
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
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
            child: compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CrossChainRouteMark(
                            coin: info.coin,
                            network: info.network,
                          ),
                          const Spacer(),
                          check,
                        ],
                      ),
                      const SizedBox(height: 10),
                      name,
                      subtitle,
                    ],
                  )
                : Row(
                    children: [
                      CrossChainRouteMark(
                        coin: info.coin,
                        network: info.network,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [name, subtitle],
                        ),
                      ),
                      const SizedBox(width: 12),
                      check,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
