import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../routes.dart';
import 'cross_chain_receive_options.dart';

/// "Enviar para outra rede" on the wallet's send screen, under the asset
/// when it is USDT: one card that opens the step-by-step send. Nothing
/// shows for another asset, or where the feature is off.
class CrossChainSendOptions extends ConsumerWidget {
  const CrossChainSendOptions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(selectedAssetProvider) != Asset.usdt) {
      return const SizedBox.shrink();
    }
    final routes = ref.watch(crossChainNetworksProvider).valueOrNull;
    if (routes == null || routes.isEmpty) return const SizedBox.shrink();
    final t = AppLocalizations.of(context);
    return CrossChainEntryCard(
      key: const ValueKey('cross_chain_send_other_card'),
      title: t.cross_chain_send_other_card_title,
      routes: routes,
      onTap: () => context.push(CrossChainPaths.send),
    );
  }
}
