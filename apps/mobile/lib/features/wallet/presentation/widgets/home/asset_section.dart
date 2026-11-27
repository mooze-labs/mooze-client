import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/asset_market_card.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/all_assets/all_assets_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'asset_row.dart';
import 'section_header.dart';

class AssetSection extends StatelessWidget {
  const AssetSection({super.key, this.firstRowKey, this.wide = false});

  /// See [AssetRowList.firstRowKey].
  final GlobalKey? firstRowKey;

  /// A wide tablet: each favourite asset in a card with the chart of its
  /// day, instead of a row with a sparkline.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Column(
      children: [
        SectionHeader(
          onAction: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const AllAssetsScreen()),
            );
          },
          title: t.wallet_assets_section_title,
          actionDescription: t.wallet_section_see_more,
        ),
        if (wide)
          _AssetMarketCards(firstRowKey: firstRowKey)
        else
          AssetRowList(firstRowKey: firstRowKey),
        const SizedBox(height: 24),
      ],
    );
  }
}

/// The favourite assets of the home, one [AssetMarketCard] each, in the
/// order of the home.
class _AssetMarketCards extends ConsumerWidget {
  const _AssetMarketCards({this.firstRowKey});

  final GlobalKey? firstRowKey;

  /// Space between two cards.
  static const double _gap = 12;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(favoriteAssetsProvider);
    return Column(
      children: [
        for (final (i, asset) in favorites.indexed) ...[
          if (i > 0) const SizedBox(height: _gap),
          AssetMarketCard(asset: asset, rowKey: i == 0 ? firstRowKey : null),
        ],
      ],
    );
  }
}
