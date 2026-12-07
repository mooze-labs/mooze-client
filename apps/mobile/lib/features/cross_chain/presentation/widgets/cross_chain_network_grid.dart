import 'package:flutter/material.dart';

import '../../domain/entities/cross_chain_network.dart';
import 'receive/cross_chain_network_option.dart';

/// The networks of the chosen coin as a choice, two per row; one per row
/// where a large text leaves no room for two. Used by the send and the
/// receive steps.
class CrossChainNetworkGrid extends StatelessWidget {
  const CrossChainNetworkGrid({
    super.key,
    required this.routes,
    required this.selected,
    required this.onSelected,
    required this.keyOf,
    this.enabled = true,
  });

  final List<CrossChainNetworkInfo> routes;

  /// The chosen route, compared by coin and network.
  final CrossChainNetworkInfo? selected;
  final ValueChanged<CrossChainNetworkInfo> onSelected;

  /// The key of each tile, for tests and for keeping its element.
  final Key Function(CrossChainNetworkInfo info) keyOf;
  final bool enabled;

  /// Width a row of two tiles needs at the normal text size.
  static const double pairWidth = 300;

  bool _isSelected(CrossChainNetworkInfo info) {
    final chosen = selected;
    return chosen != null &&
        chosen.network == info.network &&
        chosen.coin == info.coin;
  }

  Widget _tile(CrossChainNetworkInfo info, {required bool compact}) =>
      CrossChainNetworkOption(
        key: keyOf(info),
        info: info,
        selected: _isSelected(info),
        compact: compact,
        onTap: enabled ? () => onSelected(info) : null,
      );

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < pairWidth * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < routes.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _tile(routes[i], compact: false),
              ],
            ],
          );
        }
        return Column(
          children: [
            for (var i = 0; i < routes.length; i += 2) ...[
              if (i > 0) const SizedBox(height: 8),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _tile(routes[i], compact: true)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: i + 1 < routes.length
                          ? _tile(routes[i + 1], compact: true)
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
