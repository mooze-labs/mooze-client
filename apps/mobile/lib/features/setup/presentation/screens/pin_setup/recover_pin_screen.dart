import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_screen_scaffold.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/mnemonic_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Lifts the PIN hard lock with the recovery phrase of the wallet.
///
/// The phrase proves more than the PIN does, so a match authenticates the
/// process and opens the new-PIN screen with a one-time change token. The
/// user then unlocks with the new PIN. A wrong phrase changes nothing, and
/// nothing is ever wiped.
class RecoverPinScreen extends ConsumerStatefulWidget {
  const RecoverPinScreen({super.key});

  @override
  ConsumerState<RecoverPinScreen> createState() => _RecoverPinScreenState();
}

class _RecoverPinScreenState extends ConsumerState<RecoverPinScreen> {
  final _phrase = TextEditingController();
  bool _checking = false;
  bool _mismatch = false;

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
      _mismatch = false;
    });
    final recovered = await ref
        .read(pinServiceProvider)
        .recoverWithPhrase(_phrase.text, ref.read(mnemonicStoreProvider));
    if (!mounted) return;
    if (!recovered) {
      setState(() {
        _checking = false;
        _mismatch = true;
      });
      return;
    }
    _phrase.clear();
    ref.read(pinLockoutRevisionProvider.notifier).state++;
    ref.read(appAuthStateProvider).authenticate();
    final authorization = ref
        .read(pinChangeAuthorizationProvider.notifier)
        .issue();
    context.pushReplacement('/setup/pin/new', extra: authorization);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return PinScreenScaffold(
      appBarTitle: t.pin_recover_title,
      onBack: () => context.pop(),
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
              if (_mismatch) setState(() => _mismatch = false);
            },
            decoration: InputDecoration(
              hintText: t.pin_recover_hint,
              errorText: _mismatch ? t.pin_recover_mismatch : null,
            ),
          ),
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
