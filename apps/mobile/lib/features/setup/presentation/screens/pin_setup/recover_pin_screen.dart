import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show loggerProvider;
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_screen_scaffold.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/log_redaction.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/mnemonic_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Lifts the PIN hard lock with the recovery phrase of the wallet.
///
/// The phrase proves more than the PIN does, so a match authenticates the
/// process and opens the new-PIN screen with a one-time change token that
/// does not expire. The user then unlocks with the new PIN. A wrong phrase
/// changes nothing, and nothing is ever wiped.
///
/// A storage failure is not a wrong phrase: the screen says the phrase
/// could not be checked, keeps the words, and offers a retry.
///
/// The lock of the session shows it above the router, so it takes the
/// next step and the way back from [onRecovered] and [onBack] there.
class RecoverPinScreen extends ConsumerStatefulWidget {
  const RecoverPinScreen({super.key, this.onRecovered, this.onBack});

  /// Takes the change token once the phrase matched. Without it, the
  /// new-PIN screen takes the place of this one on the router.
  final ValueChanged<PinChangeAuthorization>? onRecovered;

  /// Leaves the screen. Without it, the router pops it.
  final VoidCallback? onBack;

  @override
  ConsumerState<RecoverPinScreen> createState() => _RecoverPinScreenState();
}

/// What the last check left on screen.
enum _Problem { none, mismatch, storage }

class _RecoverPinScreenState extends ConsumerState<RecoverPinScreen> {
  final _phrase = TextEditingController();
  bool _checking = false;
  _Problem _problem = _Problem.none;

  @override
  void dispose() {
    _phrase.clear();
    _phrase.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_checking || _phrase.text.trim().isEmpty) return;
    setState(() {
      _checking = true;
      _problem = _Problem.none;
    });
    final logger = ref.read(loggerProvider);
    final check = await ref
        .read(pinServiceProvider)
        .recoverWithPhrase(_phrase.text, ref.read(mnemonicStoreProvider));
    if (!mounted) return;
    switch (check) {
      case PhraseAccepted():
        break;
      case PhraseRejected():
        setState(() {
          _checking = false;
          _problem = _Problem.mismatch;
        });
        return;
      case PhraseUnavailable(:final reason):
        logger.warn('pin.recover.storage_failed', {
          'reason': redactUntrustedText(reason),
        });
        setState(() {
          _checking = false;
          _problem = _Problem.storage;
        });
        return;
    }
    _phrase.clear();
    ref.read(pinLockoutRevisionProvider.notifier).state++;
    ref.read(appAuthStateProvider).authenticate();
    final authorization = ref
        .read(pinChangeAuthorizationProvider.notifier)
        .issueAfterRecovery();
    final onRecovered = widget.onRecovered;
    if (onRecovered != null) {
      onRecovered(authorization);
    } else {
      context.pushReplacement('/setup/pin/new', extra: authorization);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return PinScreenScaffold(
      appBarTitle: t.pin_recover_title,
      onBack: widget.onBack ?? () => context.pop(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          Text(
            t.pin_recover_body,
            style: context.textTheme.bodyLarge?.copyWith(
              color: context.colors.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _phrase,
            minLines: 3,
            maxLines: 5,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_problem != _Problem.none) {
                setState(() => _problem = _Problem.none);
              }
            },
            decoration: InputDecoration(
              hintText: t.pin_recover_hint,
              errorText: _problem == _Problem.mismatch
                  ? t.pin_recover_mismatch
                  : null,
            ),
          ),
          if (_problem == _Problem.storage) ...[
            const SizedBox(height: 16),
            _StorageFailed(onRetry: _confirm),
          ],
          const Spacer(),
          PrimaryButton(
            text: t.pin_recover_confirm,
            onPressed: _confirm,
            isEnabled: !_checking,
            isLoading: _checking,
          ),
        ],
      ),
    );
  }
}

/// The phrase could not be checked, with a retry of the same words. It is
/// no answer about the phrase, so the field is not marked wrong.
class _StorageFailed extends StatelessWidget {
  const _StorageFailed({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 20,
                color: context.appColors.warning,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  t.pin_recover_storage_error,
                  style: context.textTheme.bodyMedium?.copyWith(
                    color: context.colors.textSecondary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(onPressed: onRetry, child: Text(t.common_retry)),
          ),
        ],
      ),
    );
  }
}
