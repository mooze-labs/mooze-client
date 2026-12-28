import 'package:flutter/material.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_network.dart';
import '../cross_chain_coin_mark.dart';

/// A card that opens a step-by-step cross-chain flow from a wallet screen:
/// a globe, [title], three of the networks of [routes] ("TRON, Solana,
/// Ethereum e mais"), and the coins of [routes].
class CrossChainEntryCard extends StatelessWidget {
  const CrossChainEntryCard({
    super.key,
    required this.title,
    required this.routes,
    required this.onTap,
  });

  final String title;
  final List<CrossChainNetworkInfo> routes;
  final VoidCallback onTap;

  /// How many network names the card lists before "e mais".
  static const shownNetworks = 3;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final names = <String>[];
    for (final route in routes) {
      if (!names.contains(route.displayName)) names.add(route.displayName);
    }
    final coins = {for (final route in routes) route.coin}.toList();
    final listed = names.take(shownNetworks).join(', ');
    final description = names.length > shownNetworks
        ? t.cross_chain_entry_card_networks(listed)
        : listed;
    const radius = BorderRadius.all(Radius.circular(16));

    return Padding(
      padding: const EdgeInsets.only(top: 20),
      // One button for screen readers: the texts below are excluded, so the
      // tap is set here too.
      child: Semantics(
        button: true,
        label: '$title. $description',
        onTap: onTap,
        excludeSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Container(
              constraints: const BoxConstraints(minHeight: 64),
              padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
              decoration: BoxDecoration(
                borderRadius: radius,
                color: GlassStyle.of(context).lensFill,
                border: Border.all(color: AppSurfaces.hairline(context)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: context.colors.actionButtonBackground,
                    ),
                    child: Icon(
                      Icons.language_rounded,
                      size: 20,
                      color: context.colors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: context.textTheme.bodyLarge?.copyWith(
                            color: context.colors.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          description,
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.colors.textSecondary,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _CoinStack(coins: coins),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: context.colors.textTertiary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The coins of the routes, overlapping: USDT, then USDC.
class _CoinStack extends StatelessWidget {
  const _CoinStack({required this.coins});

  final List<CrossChainCoin> coins;

  static const double _size = 26;
  static const double _overlap = 10;

  @override
  Widget build(BuildContext context) {
    final ring = context.colors.backgroundColor;
    return SizedBox(
      width: _size + (coins.length - 1) * (_size - _overlap) + 2,
      height: _size + 2,
      child: Stack(
        children: [
          for (var i = 0; i < coins.length; i++)
            Positioned(
              left: i * (_size - _overlap),
              child: Container(
                padding: const EdgeInsets.all(1),
                decoration: BoxDecoration(shape: BoxShape.circle, color: ring),
                child: CrossChainCoinMark(coin: coins[i], size: _size),
              ),
            ),
        ],
      ),
    );
  }
}
