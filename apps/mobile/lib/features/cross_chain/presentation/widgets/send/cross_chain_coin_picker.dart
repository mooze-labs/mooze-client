import 'package:flutter/material.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../domain/entities/cross_chain_network.dart';
import '../receive/cross_chain_coin_mark.dart';
import 'cross_chain_choice_option.dart';

/// The coin that arrives, USDT or USDC, as two options side by side.
///
/// The wallet always pays USDT on Liquid: the quiet line of each option
/// says whether the coin stays USDT or is converted. Same look as the
/// network picker, so the two choices read as one step.
class CrossChainCoinPicker extends StatelessWidget {
  const CrossChainCoinPicker({
    super.key,
    required this.coins,
    required this.selected,
    required this.onSelected,
    this.enabled = true,
  });

  /// The coins that have routes, in display order.
  final List<CrossChainCoin> coins;
  final CrossChainCoin? selected;
  final ValueChanged<CrossChainCoin> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    // Both options keep the height of the taller one when a line wraps.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, coin) in coins.indexed) ...[
            if (index > 0) const SizedBox(width: 10),
            Expanded(
              child: CrossChainChoiceOption(
                key: ValueKey('cross_chain_coin_${coin.name}'),
                title: coin.ticker,
                leading: CrossChainCoinMark(coin: coin, size: 28),
                subtitle: switch (coin) {
                  CrossChainCoin.usdt => t.cross_chain_send_coin_same,
                  CrossChainCoin.usdc => t.cross_chain_send_coin_converted,
                },
                selected: coin == selected,
                minWidth: 0,
                fill: true,
                onTap: enabled ? () => onSelected(coin) : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
