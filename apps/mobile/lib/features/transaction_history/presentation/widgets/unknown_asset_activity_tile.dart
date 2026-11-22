import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/features/wallet/domain/entities/unknown_asset_activity.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/unknown_asset_activity_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

/// One transfer of an asset Mooze does not know: the start of its id and
/// its raw units. No ticker, icon of a known asset or fiat value, so it can
/// never read as money.
class UnknownAssetActivityTile extends StatelessWidget {
  const UnknownAssetActivityTile({super.key, required this.activity});

  final UnknownAssetActivity activity;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final sign = activity.incoming ? '+' : '−';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        Icons.help_outline_rounded,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      title: Text(t.tx_unknown_asset_title(activity.assetIdPrefix)),
      subtitle: Text(
        MaterialLocalizations.of(context).formatShortDate(activity.timestamp),
      ),
      trailing: Text(
        t.tx_unknown_asset_amount('$sign${activity.amount}'),
        style: theme.textTheme.bodyMedium,
      ),
    );
  }
}

/// The transfers of unknown assets, under their own heading. Nothing when
/// there are none.
class UnknownAssetActivitySection extends ConsumerWidget {
  const UnknownAssetActivitySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = ref.watch(unknownAssetActivityProvider).valueOrNull;
    if (activity == null || activity.isEmpty) return const SizedBox.shrink();
    final t = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t.tx_unknown_assets_section,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final item in activity) UnknownAssetActivityTile(activity: item),
        ],
      ),
    );
  }
}
