import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart'
    show PanelDivider;

import '../../../domain/entities/cross_chain_transfer.dart';
import 'cross_chain_history_item.dart';

/// The cross-chain transfers above the rows of the transaction history, on
/// one glass panel, as the home list shows them above its rows.
class CrossChainHistorySection extends StatelessWidget {
  const CrossChainHistorySection({super.key, required this.transfers});

  final List<CrossChainTransfer> transfers;

  /// Distance from the panel edge to the row text: dividers start there.
  static const double _textInset = 16 + 40 + 12;

  @override
  Widget build(BuildContext context) {
    if (transfers.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: GlassPanel(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            for (var i = 0; i < transfers.length; i++) ...[
              if (i > 0) const PanelDivider(indent: _textInset),
              CrossChainHistoryItem(transfer: transfers[i]),
            ],
          ],
        ),
      ),
    );
  }
}
