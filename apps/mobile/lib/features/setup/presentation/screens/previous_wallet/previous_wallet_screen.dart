import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart' show Left, Right;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/navigation_action.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/delete_authorization_provider.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/pin_check_purpose.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/previous_wallet/widgets/found_wallet_scene.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_screen_scaffold.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// A recovery phrase in the Keychain outlived an earlier installation of
/// the app (see [PreviousInstall]). Nothing of that wallet opens until the
/// user chooses, not even in the background: the boot waits
/// (`AppPhase.awaitingWalletChoice`) and starts once the user uses it.
/// - use it: the PIN of that wallet, through `PinService` and its lockout;
/// - remove it: a warning that funds without a backup are lost, a typed
///   confirmation word, the PIN of that wallet in the same way when it has
///   one, then the full wallet deletion.
///
/// A forgotten PIN is lifted with the recovery phrase, from the PIN
/// screen's hard lock; there is no other way around it.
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

  /// The removal looks for the PIN of the wallet.
  bool _confirming = false;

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
    final pin = await ref.read(pinServiceProvider).pinStored().run();
    if (!mounted) return;
    setState(() => _opening = false);
    switch (pin) {
      case Left():
        // Not knowing is not "no PIN": nothing opens without it.
        AppSnackBar.error(
          context,
          AppLocalizations.of(context).error_authentication_failed,
        );
      case Right(value: false):
        // Its setup never ended: it goes on with a new PIN, as the splash
        // does for a wallet without one.
        await _chosen(previous);
        if (!mounted) return;
        auth.setNoWallet();
        context.go('/setup/pin/new');
      case Right(value: true):
        await context.push(
          '/setup/pin/verify',
          extra: VerifyPinArgs(
            forceAuth: true,
            onPinConfirmed: () => _opened(previous, auth),
            purpose: PinCheckPurpose.earlierInstallation,
          ),
        );
    }
  }

  /// The PIN screen is done. Only a confirmed PIN authenticated the
  /// process, and only then is the wallet this installation's.
  ///
  /// It opens as a new wallet does: the loading of the wallet shows while
  /// it connects and its balances arrive, then the home, or the location a
  /// navigation asked for before the PIN.
  Future<void> _opened(PreviousInstall previous, AppAuthState auth) async {
    if (!auth.isAuthenticated) return;
    await _chosen(previous);
    if (!mounted) return;
    auth.openPreviousWallet();
    context.go('/setup/wallet-import-loading');
  }

  /// The user chose to use the wallet: it is this installation's now, and
  /// the boot that waited for the choice runs, in the background as on any
  /// launch.
  Future<void> _chosen(PreviousInstall previous) async {
    final app = ref.read(appLifecycleControllerProvider.future);
    await previous.resolve();
    unawaited((await app).start());
  }

  void _askRemove() => setState(() => _removing = true);

  void _cancelRemove() {
    _word.clear();
    setState(() => _removing = false);
  }

  /// The typed word, then the PIN of the wallet when it has one. A wallet
  /// whose setup never set a PIN is removed on the word alone.
  Future<void> _remove() async {
    final t = AppLocalizations.of(context);
    if (_confirming || !_wordTyped(t)) return;
    if (!ref.read(previousInstallProvider).walletPending) return;
    setState(() => _confirming = true);
    final pin = await ref.read(pinServiceProvider).pinStored().run();
    if (!mounted) return;
    setState(() => _confirming = false);
    switch (pin) {
      case Left():
        // Not knowing is not "no PIN": nothing is removed without it.
        AppSnackBar.error(context, t.error_authentication_failed);
      case Right(value: false):
        _handOverRemoval(replacingPinScreen: false);
      case Right(value: true):
        final auth = ref.read(appAuthStateProvider);
        context.push(
          '/setup/pin/verify',
          extra: VerifyPinArgs(
            forceAuth: true,
            onPinConfirmed: () => _removalConfirmed(auth),
            purpose: PinCheckPurpose.earlierInstallation,
          ),
        );
    }
  }

  /// The PIN screen is done. Only a confirmed PIN authenticated the
  /// process. That PIN proved the removal and opens nothing: the process
  /// is locked again, as the route of the deletion requires.
  void _removalConfirmed(AppAuthState auth) {
    if (!auth.isAuthenticated) return;
    auth.lock();
    if (!mounted) return;
    _handOverRemoval(replacingPinScreen: true);
  }

  /// Hands the deletion its token, issued only while the choice is
  /// pending. The deletion takes the place of the PIN screen, if any, so
  /// a failed one comes back here.
  void _handOverRemoval({required bool replacingPinScreen}) {
    if (!ref.read(previousInstallProvider).walletPending) return;
    final authorization = ref
        .read(deleteAuthorizationProvider.notifier)
        .issue();
    const removing = '/setup/previous-wallet/removing';
    if (replacingPinScreen) {
      context.pushReplacement(removing, extra: authorization);
    } else {
      context.push(removing, extra: authorization);
    }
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

  /// The question: the wallet on its stage, what it is, and the two ways
  /// out. Using it is the main action; removing it stays quiet below.
  Widget _choice(AppLocalizations t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The wallet and its words sit a little above the middle of the
        // room the actions leave.
        const SizedBox(height: 16),
        const Spacer(),
        const FoundWalletStage(),
        const SizedBox(height: 20),
        PinHeader(
          title: t.previous_wallet_title,
          highlight: t.previous_wallet_title_highlight,
          subtitle: t.previous_wallet_body,
          textAlign: TextAlign.center,
        ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        PrimaryButton(
          text: t.previous_wallet_use,
          onPressed: _use,
          isEnabled: !_opening,
          isLoading: _opening,
        ),
        const SizedBox(height: 4),
        PinTextAction(label: t.previous_wallet_remove, onPressed: _askRemove),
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
          isEnabled: _wordTyped(t) && !_confirming,
          isLoading: _confirming,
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
