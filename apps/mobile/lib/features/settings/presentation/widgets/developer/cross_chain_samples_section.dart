import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_dev_samples.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/developer/developer_action_grid.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_glass_section.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// "Demonstração entre redes" on the developer screen, debug and profile
/// builds only: opens the receive and the send to another network on the
/// fake data of the preview, so every step and animation can be seen, up
/// to the QR code of a receive and the result of a send. Nothing leaves the
/// phone and the wallet is never touched: see [crossChainDemoProvider].
/// The demo stays on, with its ribbon, until "Sair da demonstração".
class CrossChainDemoSection extends ConsumerWidget {
  const CrossChainDemoSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final on = ref.watch(crossChainDemoProvider);
    final demo = ref.read(crossChainDemoProvider.notifier);
    const divider = PanelDivider(indent: DeveloperActionRow.textInset);

    void open(String path) {
      demo.state = true;
      context.push(path);
    }

    return SettingsGlassSection(
      title: t.developer_section_cross_chain_demo,
      child: Column(
        children: [
          DeveloperActionRow(
            key: const ValueKey('developer_cross_chain_demo_receive'),
            icon: Icons.qr_code_2_rounded,
            label: t.developer_action_cross_chain_demo_receive,
            subtitle: t.developer_action_cross_chain_demo_receive_subtitle,
            tooltip: t.developer_action_cross_chain_demo_tooltip,
            showChevron: true,
            onPressed: () => open(CrossChainPaths.receive),
          ),
          divider,
          DeveloperActionRow(
            key: const ValueKey('developer_cross_chain_demo_send'),
            icon: Icons.send_rounded,
            label: t.developer_action_cross_chain_demo_send,
            subtitle: t.developer_action_cross_chain_demo_send_subtitle,
            tooltip: t.developer_action_cross_chain_demo_tooltip,
            showChevron: true,
            onPressed: () => open(CrossChainPaths.send),
          ),
          if (on) ...[
            divider,
            DeveloperActionRow(
              key: const ValueKey('developer_cross_chain_demo_stop'),
              icon: Icons.stop_circle_outlined,
              label: t.developer_action_cross_chain_demo_stop,
              subtitle: t.developer_action_cross_chain_demo_stop_subtitle,
              tooltip: t.developer_action_cross_chain_demo_tooltip,
              iconColor: context.colors.negativeColor,
              onPressed: () => demo.state = false,
            ),
          ],
        ],
      ),
    );
  }
}

/// "Entre redes" on the developer screen, debug and profile builds only:
/// adds example sends and receives of USDT and USDC on other networks to
/// the transaction lists, and removes them. Nothing is sent and the wallet
/// is never touched: see [crossChainDevSamplesProvider].
class CrossChainSamplesSection extends ConsumerWidget {
  const CrossChainSamplesSection({super.key});

  static const _historyPath = '/transactions-history';

  void _added(BuildContext context) {
    final t = AppLocalizations.of(context);
    final router = GoRouter.of(context);
    AppSnackBar.show(
      context,
      message: t.developer_cross_chain_samples_added,
      type: SnackBarType.success,
      action: SnackBarAction(
        label: t.developer_cross_chain_open_history,
        textColor: Colors.white,
        onPressed: () => router.push(_historyPath),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final count = ref.watch(crossChainDevSamplesProvider).length;
    final samples = ref.read(crossChainDevSamplesProvider.notifier);
    const divider = PanelDivider(indent: DeveloperActionRow.textInset);

    return SettingsGlassSection(
      title: t.developer_section_cross_chain,
      child: Column(
        children: [
          DeveloperActionRow(
            key: const ValueKey('developer_cross_chain_sends'),
            icon: Icons.call_made_rounded,
            label: t.developer_action_cross_chain_sends,
            subtitle: t.developer_action_cross_chain_sends_subtitle,
            tooltip: t.developer_action_cross_chain_tooltip,
            onPressed: () {
              samples.addSends();
              _added(context);
            },
          ),
          divider,
          DeveloperActionRow(
            key: const ValueKey('developer_cross_chain_receives'),
            icon: Icons.call_received_rounded,
            label: t.developer_action_cross_chain_receives,
            subtitle: t.developer_action_cross_chain_receives_subtitle,
            tooltip: t.developer_action_cross_chain_tooltip,
            onPressed: () {
              samples.addReceives();
              _added(context);
            },
          ),
          divider,
          DeveloperActionRow(
            key: const ValueKey('developer_cross_chain_clear'),
            icon: Icons.layers_clear_outlined,
            label: t.developer_action_cross_chain_clear,
            subtitle: t.developer_action_cross_chain_clear_subtitle(count),
            tooltip: t.developer_action_cross_chain_tooltip,
            enabled: count > 0,
            iconColor: context.colors.negativeColor,
            onPressed: () {
              samples.clear();
              AppSnackBar.success(
                context,
                t.developer_cross_chain_samples_cleared,
              );
            },
          ),
        ],
      ),
    );
  }
}
