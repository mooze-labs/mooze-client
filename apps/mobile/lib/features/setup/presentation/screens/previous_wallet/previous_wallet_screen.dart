import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/delete_authorization_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_screen_scaffold.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// A recovery phrase in the Keychain outlived an earlier installation of
/// the app (see [PreviousInstall]). Nothing of that wallet opens until the
/// user chooses:
/// - use it: the PIN of that wallet, through `PinService` and its lockout;
/// - remove it: a warning that funds without a backup are lost, a typed
///   confirmation word, then the full wallet deletion.
class PreviousWalletScreen extends ConsumerStatefulWidget {
  const PreviousWalletScreen({super.key});

  @override
  ConsumerState<PreviousWalletScreen> createState() =>
      _PreviousWalletScreenState();
}

class _PreviousWalletScreenState extends ConsumerState<PreviousWalletScreen> {
  final _word = TextEditingController();

  /// The removal is being confirmed.
  bool _removing = false;

  /// The PIN check is being prepared.
  bool _opening = false;

  @override
  void dispose() {
    _word.dispose();
    super.dispose();
  }

  bool _wordTyped(AppLocalizations t) =>
      _word.text.trim().toUpperCase() ==
      t.previous_wallet_remove_word.toUpperCase();

  Future<void> _use() async {
    if (_opening) return;
    setState(() => _opening = true);
    final previous = ref.read(previousInstallProvider);
    final auth = ref.read(appAuthStateProvider);
    final hasPin = await ref.read(pinServiceProvider).hasPin();
    if (!mounted) return;
    setState(() => _opening = false);
    if (!hasPin) {
      // Its setup never ended: it goes on with a new PIN, as the splash
      // does for a wallet without one.
      await previous.resolve();
      if (!mounted) return;
      auth.setNoWallet();
      context.go('/setup/pin/new');
      return;
    }
    await context.push(
      '/setup/pin/verify',
      extra: VerifyPinArgs(
        forceAuth: true,
        onPinConfirmed: () => _opened(previous, auth),
      ),
    );
  }

  /// The PIN screen is done. Only a confirmed PIN authenticated the
  /// process, and only then is the wallet this installation's.
  Future<void> _opened(PreviousInstall previous, AppAuthState auth) async {
    if (!auth.isAuthenticated) return;
    await previous.resolve();
    if (!mounted) return;
    context.go(auth.takePendingLocation() ?? '/home');
  }

  void _askRemove() => setState(() => _removing = true);

  void _cancelRemove() {
    _word.clear();
    setState(() => _removing = false);
  }

  /// Hands the deletion its token. It is issued only while the choice is
  /// pending: it deletes the wallet without its PIN.
  void _remove() {
    if (!_wordTyped(AppLocalizations.of(context))) return;
    if (!ref.read(previousInstallProvider).walletPending) return;
    final authorization = ref
        .read(deleteAuthorizationProvider.notifier)
        .issue();
    context.push('/setup/previous-wallet/removing', extra: authorization);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return PopScope(
      // Nothing leaves this screen but a choice.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _removing) _cancelRemove();
      },
      child: PinScreenScaffold(
        appBarTitle: _removing ? t.previous_wallet_remove_title : null,
        onBack: _removing ? _cancelRemove : null,
        child: _removing ? _confirmRemoval(t) : _choice(t),
      ),
    );
  }

  Widget _choice(AppLocalizations t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Icon(
          Icons.account_balance_wallet_outlined,
          size: 40,
          color: context.colors.textSecondary,
        ),
        const SizedBox(height: 16),
        Semantics(
          header: true,
          child: Text(
            t.previous_wallet_title,
            style: context.textTheme.headlineSmall?.copyWith(
              color: context.colors.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          t.previous_wallet_body,
          style: context.textTheme.bodyLarge?.copyWith(
            color: context.colors.textSecondary,
            height: 1.4,
          ),
        ),
        const Spacer(),
        PrimaryButton(
          text: t.previous_wallet_use,
          onPressed: _use,
          isEnabled: !_opening,
          isLoading: _opening,
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: _askRemove,
          style: TextButton.styleFrom(
            minimumSize: const Size(double.infinity, 48),
            foregroundColor: context.colors.textPrimary,
          ),
          child: Text(t.previous_wallet_remove),
        ),
      ],
    );
  }

  Widget _confirmRemoval(AppLocalizations t) {
    final word = t.previous_wallet_remove_word;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        GlassPanel(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: context.colors.errorColor,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  t.previous_wallet_remove_warning,
                  style: context.textTheme.bodyMedium?.copyWith(
                    color: context.colors.textPrimary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text(
          t.previous_wallet_remove_prompt(word),
          style: context.textTheme.bodyLarge?.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _word,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(hintText: word),
        ),
        const Spacer(),
        PrimaryButton(
          text: t.previous_wallet_remove_confirm,
          onPressed: _remove,
          isEnabled: _wordTyped(t),
          color: context.colors.errorColor,
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: _cancelRemove,
          style: TextButton.styleFrom(
            minimumSize: const Size(double.infinity, 48),
            foregroundColor: context.colors.textPrimary,
          ),
          child: Text(t.common_cancel),
        ),
      ],
    );
  }
}
