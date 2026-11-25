import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/auth.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/diagnostics/boot_tracer.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/providers/has_pin_provider.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_entry_view.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_screen_scaffold.dart';

import '../../../di/providers/pin_setup_repository_provider.dart';

class ConfirmPinSetupScreen extends ConsumerStatefulWidget {
  const ConfirmPinSetupScreen({
    super.key,
    required this.pin,
    this.changeAuthorization,
  });
  final String pin;

  /// Set when the user changes the PIN; see [NewPinSetupScreen].
  final PinChangeAuthorization? changeAuthorization;

  bool get isChangingPin => changeAuthorization != null;

  @override
  ConsumerState<ConfirmPinSetupScreen> createState() =>
      _ConfirmPinSetupScreenState();
}

class _ConfirmPinSetupScreenState extends ConsumerState<ConfirmPinSetupScreen> {
  final TextEditingController _pinController = TextEditingController();
  bool isPinValid = false;

  /// Number of mismatched attempts. Each rise shakes the PIN dots.
  int _errorCount = 0;

  /// A save is under way. The PIN hash takes a moment (seconds in a debug
  /// build), and a second tap meanwhile would write again: on a change, its
  /// token is already spent, so it would report "nothing was changed" over
  /// a PIN that the first tap did change.
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _pinController.addListener(() {
      setState(() {
        isPinValid = _pinController.text.length == 6;
      });
    });
  }

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  void _onConfirmPressed() async {
    if (_saving) return;
    final t = AppLocalizations.of(context);
    final inputPin = _pinController.text;

    if (inputPin != widget.pin) {
      AppSnackBar.error(context, t.pin_mismatch);
      setState(() => _errorCount++);
      _pinController.clear();
      return;
    }

    setState(() => _saving = true);
    final pinSetupRepository = ref.read(pinSetupRepositoryProvider);
    BootTracer.mark('pin_confirm.create.begin');
    final result = await pinSetupRepository
        .createPin(
          inputPin,
          authorization:
              widget.changeAuthorization ?? const InitialPinSetup(),
        )
        .run();
    BootTracer.mark('pin_confirm.create.end', {'ok': result.isRight()});
    if (!mounted) return;

    // A refused or failed save lets the user try again. A saved PIN keeps
    // the button busy until the screen is left.
    if (result.isLeft()) setState(() => _saving = false);

    result.match((failure) {
      if (failure == PinService.unauthorized) {
        // The change was not confirmed with the current PIN in time, or
        // the route was opened without it: nothing was written.
        AppSnackBar.error(context, t.pin_change_unauthorized);
        if (widget.isChangingPin) context.pop();
        return;
      }
      // The storage failure stays in the log, never on the screen.
      AppLoggerService().warning('ConfirmPin', 'PIN not saved: $failure');
      AppSnackBar.error(context, t.pin_save_error);
    }, (_) async {
      if (!widget.isChangingPin) {
        final method = ref.read(analyticsSetupMethodProvider);
        if (method != null) {
          ref
              .read(analyticsProvider)
              .track(
                AnalyticsEvent('onboarding_completed', {'method': method}),
              );
          ref.read(analyticsSetupMethodProvider.notifier).state = null;
        }
      }
      // Invalidate hasPinProvider after PIN creation
      BootTracer.mark('pin_confirm.invalidate.has_pin');
      ref.invalidate(hasPinProvider);

      // Always clear the session after a PIN save so the next app open
      // requires the new PIN — whether this is initial setup or a change.
      // Without this, the old session allows bypassing PIN entry entirely.
      BootTracer.mark('pin_confirm.session_invalidate.begin');
      await AuthenticationService().invalidateSession();
      BootTracer.mark('pin_confirm.session_invalidate.end');

      if (!mounted) return;

      if (widget.isChangingPin) {
        context.pop();
      } else {
        // The first PIN of the wallet is saved: whoever set it is
        // authenticated, and the route guard opens the last steps of the
        // onboarding.
        ref.read(appAuthStateProvider).completeInitialPinSetup();
        // For new wallet setup, offer biometric opt-in only when a
        // biometric is enrolled: a device with just a passcode has nothing
        // to turn on. Otherwise go straight to the loading screen.
        final biometricService = ref.read(biometricServiceProvider);
        final capabilities = await biometricService.capabilities().run();

        if (!mounted) return;

        if (capabilities.hasBiometrics) {
          BootTracer.mark('pin_confirm.nav.biometric');
          // The biometric screen shows the enrolled kind from its first
          // frame.
          context.go('/setup/biometric', extra: capabilities);
        } else {
          BootTracer.mark('pin_confirm.nav.import_loading');
          context.go('/setup/wallet-import-loading');
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return PopScope(
      // Leaving a change withdraws its token, so the new PIN does not open
      // again with it. A saved PIN spent it already.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        ref
            .read(pinChangeAuthorizationProvider.notifier)
            .revoke(widget.changeAuthorization);
      },
      child: PinScreenScaffold(
        appBarTitle: t.pin_confirm_title,
        onBack: () => context.pop(),
        child: PinEntryView(
          controller: _pinController,
          errorCount: _errorCount,
          header: PinHeader(
            title: t.pin_confirm_yours,
            highlight: t.pin_word,
            subtitle:
                '${t.pin_confirm_instruction_1}${t.pin_confirm_instruction_2}'
                '${t.pin_confirm_instruction_3}',
          ),
          action: PrimaryButton(
            text: t.common_confirm,
            onPressed: _onConfirmPressed,
            isEnabled: isPinValid && !_saving,
            isLoading: _saving,
          ),
        ),
      ),
    );
  }
}
