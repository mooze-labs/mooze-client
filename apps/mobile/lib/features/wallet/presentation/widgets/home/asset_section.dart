import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/all_assets/all_assets_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'asset_row.dart';
import 'section_header.dart';

class AssetSection extends StatelessWidget {
  const AssetSection({super.key, this.firstRowKey});

  /// See [AssetRowList.firstRowKey].
  final GlobalKey? firstRowKey;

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
        AssetRowList(firstRowKey: firstRowKey),
        const SizedBox(height: 24),
      ],
    );
  }
}
