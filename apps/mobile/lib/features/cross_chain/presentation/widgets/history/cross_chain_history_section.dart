import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart'
    show PanelDivider;

import '../../../domain/entities/cross_chain_transfer.dart';
import '../../../domain/entities/sideshift_swap.dart';
import 'cross_chain_history_item.dart';
import 'sideshift_swap_history_item.dart';

/// The cross-chain transfers and the swaps through SideShift above the rows
/// of the transaction history, on one glass panel, as the home list shows
/// them above its rows.
class CrossChainHistorySection extends StatelessWidget {
  const CrossChainHistorySection({
    super.key,
    required this.transfers,
    this.swaps = const [],
  });

  final List<CrossChainTransfer> transfers;

  /// The swaps, below the transfers.
  final List<SideshiftSwapTransfer> swaps;

  /// Distance from the panel edge to the row text: dividers start there.
  static const double _textInset = 16 + 40 + 12;

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final transfer in transfers)
        CrossChainHistoryItem(transfer: transfer),
      for (final swap in swaps) SideshiftSwapHistoryItem(swap: swap),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: GlassPanel(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const PanelDivider(indent: _textInset),
              rows[i],
            ],
          ],
        ),
      ),
    );
  }
}
