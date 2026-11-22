import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/delete_authorization_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/delete_wallet/delete_wallet_sign.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/settings/settings_page_scaffold.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/title_and_subtitle_create_wallet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';

class DeleteWalletScreen extends ConsumerStatefulWidget {
  const DeleteWalletScreen({super.key});

  @override
  ConsumerState<DeleteWalletScreen> createState() => _DeleteWalletScreenState();
}

class _DeleteWalletScreenState extends ConsumerState<DeleteWalletScreen> {
  bool _trustAware = false;
  bool _recoveryAware = false;

  /// The slide waits at its end while the PIN screen is open.
  bool _awaitingPin = false;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final confirmed = _trustAware && _recoveryAware;
    return SettingsPageScaffold(
      title: t.delete_wallet_title,
      bottomAction: SlideToConfirmButton(
        text: t.delete_wallet_button,
        isEnabled: confirmed,
        isLoading: _awaitingPin,
        onSlideComplete: () => _verifyAndDeleteWallet(context),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          SettingsPageScaffold.gutter,
          16,
          SettingsPageScaffold.gutter,
          24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TitleAndSubtitleCreateWallet(
              title: t.delete_wallet_warning_title,
              highlighted: t.delete_wallet_word,
              subtitle: t.delete_wallet_warning_subtitle,
            ),
            const SizedBox(height: 24),
            // Both risks sit in one panel. The slide stays off until the
            // user confirms each of them.
            GlassPanel(
              child: Column(
                children: [
                  DeleteWalletSign(
                    title: t.delete_wallet_pix_limits_title,
                    description: t.delete_wallet_pix_limits_desc,
                    isSelected: _trustAware,
                    onTap: () => setState(() => _trustAware = !_trustAware),
                  ),
                  const PanelDivider(indent: 16),
                  DeleteWalletSign(
                    title: t.delete_wallet_funds_loss_title,
                    description: t.delete_wallet_funds_loss_desc,
                    isSelected: _recoveryAware,
                    onTap: () =>
                        setState(() => _recoveryAware = !_recoveryAware),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _verifyAndDeleteWallet(BuildContext context) async {
    final verifyPinArgs = VerifyPinArgs(
      onPinConfirmed: () {
        if (!mounted) return;
        // The deleting screen takes the place of the PIN screen, whose push
        // then never returns. The slide comes back now, for when the user
        // comes back here after a failed delete.
        setState(() => _awaitingPin = false);
        // The deleting screen deletes only with this token, so no other way
        // into its route can delete the wallet.
        final authorization = ref
            .read(deleteAuthorizationProvider.notifier)
            .issue();
        context.pushReplacement(
          '/settings/delete-wallet/deleting',
          extra: authorization,
        );
      },
      forceAuth: true,
    );
    setState(() => _awaitingPin = true);
    await context.push('/setup/pin/verify', extra: verifyPinArgs);
    // The user left the PIN screen, and the wallet is still here.
    if (mounted) setState(() => _awaitingPin = false);
  }
}
