import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/app_resumed.dart';
import 'package:mooze_mobile/app/session/auth_prompt_controller.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/pin_check_purpose.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/widgets/biometric_scene.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/widgets/biometric_seal.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_entry_view.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_keypad.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_screen_scaffold.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/auth.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_error_text.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';
import 'package:mooze_mobile/shared/diagnostics/boot_tracer.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_lockout.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/providers/pin_service_provider.dart';
import 'package:mooze_mobile/utils/store_mode.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/stage/stage_haptics.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// What kind of UI is currently being shown. Splitting these out — instead of
/// conditionally hiding pieces of a single scaffold — prevents the PIN Pinput
/// from building (and flashing) while the native biometric prompt is up.
enum _AuthMode {
  /// Initial state: deciding which authentication path to take.
  loading,

  /// Native biometric prompt is up (or about to be). The biometric seal
  /// follows it: it scans while the prompt is up, shakes when it fails,
  /// and shows a check when it succeeds.
  biometric,

  /// Biometric is unavailable, declined, or the user chose PIN entry.
  pin,
}

class VerifyPinScreen extends ConsumerStatefulWidget {
  final Function() onPinConfirmed;

  /// Asks even when a valid session or the store mode would let the check
  /// through. It says nothing about the device passcode: see [purpose].
  final bool forceAuth;
  final bool isAppResuming;
  final bool canGoBack;

  /// Why the PIN is asked. It decides what the biometric and the device
  /// passcode may do under the hard lock, and keeps the device passcode
  /// off the wallet of an earlier installation. A caller that names no
  /// purpose is a sensitive action.
  final PinCheckPurpose purpose;

  /// Opens the recovery with the phrase under a hard lock. Without it, the
  /// recovery route opens on the router. The lock of the session lives
  /// above the router, so it shows the recovery itself.
  final VoidCallback? onRecoverWithPhrase;

  /// Start directly on the PIN keypad and do not auto-trigger biometrics. Used
  /// when the user chose "Use PIN" from the lock overlay's biometric step;
  /// re-prompting biometrics here would undo that choice. The in-screen "use
  /// biometrics" button still works.
  final bool startInPinMode;

  const VerifyPinScreen({
    super.key,
    required this.onPinConfirmed,
    this.forceAuth = false,
    this.isAppResuming = false,
    this.canGoBack = true,
    this.purpose = PinCheckPurpose.sensitiveAction,
    this.onRecoverWithPhrase,
    this.startInPinMode = false,
  });

  @override
  ConsumerState<VerifyPinScreen> createState() => VerifyPinScreenState();
}

class VerifyPinScreenState extends ConsumerState<VerifyPinScreen>
    with TickerProviderStateMixin, StageHaptics<VerifyPinScreen> {
  final TextEditingController _pinController = TextEditingController();
  late final BiometricSeal _seal = BiometricSeal(
    vsync: this,
    finale: BiometricFinale.check,
  );
  final AuthenticationService _authService = AuthenticationService();

  _AuthMode _mode = _AuthMode.loading;
  bool _isVerifying = false;

  /// Number of digits of the PIN. The last one checks it: there is no
  /// button to press.
  static const int _pinLength = 6;

  /// Whether the PIN was accepted. The screen stays on view while the
  /// wallet comes in (the route moves on, or the lock fades away): the form
  /// is done, so the keypad takes no more digits.
  bool _pinAccepted = false;

  /// The PIN lockout as of the last check. While it blocks, the keypad is
  /// off; under a hard lock only the recovery phrase lifts it (see
  /// [_biometricAllowedUnder] for the biometric).
  PinLockoutStatus _lockout = PinLockoutStatus.open;

  /// Counts the wait down while a delay holds.
  Timer? _lockoutTicker;

  /// Number of wrong PINs. Each rise shakes the PIN dots.
  int _errorCount = 0;

  // Resolved once during _checkSession, then fixed for this screen instance.
  BiometricCapabilities _capabilities = BiometricCapabilities.none;
  bool _biometricEnabled = false;
  bool _isBiometricLoading = false;

  /// Whether the biometric succeeded: the seal shows its check, then the
  /// screen goes on.
  bool _confirmed = false;

  @override
  Animation<double> get stageAnimation => _seal.success;

  @override
  List<StageBeat> get stageBeats => _seal.beats;

  @override
  void initState() {
    super.initState();
    _pinController.addListener(() {
      if (_pinController.text.length == _pinLength) _verifyPin();
    });
    _checkSession();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _seal.still = Motion.isReduced(context);
  }

  @override
  void dispose() {
    _lockoutTicker?.cancel();
    _seal.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _checkSession() async {
    BootTracer.mark('pin.check_session.begin');
    final pins = ref.read(pinServiceProvider);
    final biometricService = ref.read(biometricServiceProvider);
    // Read at once: none needs another, and the screen shows nothing until
    // they are all in. The biometric ones only read, so reading them for a
    // check that ends at once costs nothing.
    final (
      hasValidSession,
      isPinSetup,
      isStoreMode,
      capabilities,
      isEnabled,
      lockout,
    ) = await (
      _authService.hasValidSession(),
      pins.hasPin(),
      StoreModeHandler().isStoreMode(),
      biometricService.capabilities().run(),
      biometricService.isEnabled().run(),
      pins.status(),
    ).wait;
    BootTracer.mark('pin.check_session.done', {
      'has_session': hasValidSession,
      'pin_setup': isPinSetup,
      'store_mode': isStoreMode,
    });

    if ((isStoreMode && !widget.forceAuth) ||
        (hasValidSession && !widget.forceAuth) ||
        !isPinSetup) {
      BootTracer.mark('pin.confirmed.session_short_circuit');
      widget.onPinConfirmed();
      return;
    }

    // Pick the auth mode before any UI is shown so we never build the PIN form
    // just to immediately hide it behind a biometric prompt.
    if (!mounted) return;

    // Auto-trigger biometrics only when the user opted in and a biometric is
    // enrolled. If the preference is on but biometrics were removed, fall back
    // to PIN — never to the device passcode.
    final shouldUseBiometric =
        isEnabled &&
        capabilities.hasBiometrics &&
        !widget.startInPinMode &&
        _biometricAllowedUnder(lockout);

    _showLockout(lockout);
    setState(() {
      _capabilities = capabilities;
      _biometricEnabled = isEnabled;
      _mode = shouldUseBiometric ? _AuthMode.biometric : _AuthMode.pin;
    });

    if (shouldUseBiometric) {
      // The seal is there with the prompt, whole: a check of the user waits
      // for no entrance.
      _seal.show();
      _authWithBiometrics();
    }
  }

  /// Checks the PIN once its last digit is typed.
  void _verifyPin() async {
    if (_isVerifying ||
        _pinAccepted ||
        _pinController.text.length != _pinLength ||
        _lockout.blocked) {
      return;
    }

    setState(() {
      _isVerifying = true;
    });

    final t = AppLocalizations.of(context);

    try {
      final check = await ref
          .read(pinServiceProvider)
          .verify(_pinController.text);

      switch (check) {
        case PinAccepted():
          BootTracer.mark('pin.authenticated.manual');
          // Set before the spinner goes in `finally`: without it, the
          // keypad turned active again under the route transition. The
          // dots turn to the positive color at once, while the wallet
          // comes in.
          _pinAccepted = true;
          if (mounted) setState(() {});
          await _authService.markAuthenticated();
          await Future.delayed(const Duration(seconds: 1));
          BootTracer.mark('pin.confirmed.manual');
          _confirmIdentity();
        case PinRejected(:final status):
          if (!mounted) return;
          setState(() => _errorCount++);
          _showLockout(status);
          _pinController.clear();
        case PinLockedOut(:final status):
          if (!mounted) return;
          _showLockout(status);
          _pinController.clear();
        case PinUnavailable(:final reason):
          if (!mounted) return;
          // The storage failure stays in the log, never on the screen.
          AppLoggerService().warning('VerifyPin', 'PIN check failed: $reason');
          AppSnackBar.error(context, t.pin_check_unavailable);
          _pinController.clear();
      }
    } finally {
      // Always reset the spinner. Keeping it up across the route transition to
      // /home reads as a UI freeze because the home screen's first build does
      // enough synchronous work to stall it; clearing it lets the transition
      // handle visual continuity. After an accepted PIN, [_pinAccepted]
      // keeps the keypad off without the wave of the dots.
      if (mounted) {
        setState(() {
          _isVerifying = false;
        });
      }
    }
  }

  /// Shows [status] and, while a delay holds, counts it down; at its end
  /// the keypad opens again.
  void _showLockout(PinLockoutStatus status) {
    _lockoutTicker?.cancel();
    _lockoutTicker = null;
    if (!mounted) return;
    setState(() => _lockout = status);
    if (status.hardLocked || status.wait <= Duration.zero) return;
    _lockoutTicker = Timer.periodic(const Duration(seconds: 1), (_) async {
      final left = _lockout.wait - const Duration(seconds: 1);
      if (left > Duration.zero) {
        if (mounted) {
          setState(
            () => _lockout = PinLockoutStatus(
              failures: _lockout.failures,
              wait: left,
              hardLocked: false,
            ),
          );
        }
        return;
      }
      _lockoutTicker?.cancel();
      _lockoutTicker = null;
      final now = await ref.read(pinServiceProvider).status();
      if (mounted) _showLockout(now);
    });
  }

  /// The recovery phrase lifts the hard lock. The recovery screen moves
  /// [pinLockoutRevisionProvider] on, and this screen reads the lockout
  /// again.
  void _recoverWithPhrase() {
    final recover = widget.onRecoverWithPhrase;
    if (recover != null) {
      recover();
    } else {
      context.push('/setup/pin/recover');
    }
  }

  Future<void> _reloadLockout() async {
    final status = await ref.read(pinServiceProvider).status();
    if (mounted) _showLockout(status);
  }

  /// Triggers the native biometric prompt. On failure or cancel we stay on the
  /// biometric view — its inline PIN input lets the user finish without a mode
  /// switch.
  Future<void> _authWithBiometrics() async {
    if (_isBiometricLoading || !_biometricAllowedUnder(_lockout)) return;

    setState(() => _isBiometricLoading = true);
    _seal.scan();

    final t = AppLocalizations.of(context);
    final biometricService = ref.read(biometricServiceProvider);
    // Captured before the await so it can be cleared even if this widget is
    // disposed by the time the prompt resolves.
    final authPrompt = ref.read(authPromptActiveProvider.notifier);

    // `whenComplete` clears the flag even if the prompt throws — a stuck `true`
    // would suppress the privacy shield forever.
    authPrompt.begin();
    final result = await biometricService
        .unlockWithBiometric(
          reason: t.pin_biometric_access_reason,
          cancelLabel: t.pin_use_pin,
        )
        .run()
        .whenComplete(authPrompt.end);

    if (!mounted) return;

    result.fold(
      (error) {
        _seal.fail();
        AppSnackBar.error(context, biometricErrorText(t, error));
        setState(() => _isBiometricLoading = false);
      },
      (authenticated) {
        if (authenticated) {
          BootTracer.mark('pin.confirmed.biometric');
          // The owner is back: wrong PINs typed before no longer count.
          unawaited(ref.read(pinServiceProvider).forgiveFailures());
          _succeed();
          return;
        }
        // User dismissed the prompt — stay put, the inline PIN input is there.
        _seal.stopScanning();
        setState(() => _isBiometricLoading = false);
      },
    );
  }

  /// The seal shows a check, and the screen goes on while its shockwave
  /// still spreads.
  Future<void> _succeed() async {
    setState(() => _confirmed = true);
    await _seal.succeed();
    // The wallet shows only once the app is active again: after Face ID
    // the app stays inactive a while, and the app switcher shows this
    // screen.
    await untilAppResumed();
    if (mounted) _confirmIdentity();
  }

  /// The user proved who they are (PIN, biometric or device credential):
  /// the process is authenticated before the caller moves on, so the route
  /// guard opens the wallet. The session short-circuit in [_checkSession]
  /// proves nothing and does not come here.
  void _confirmIdentity() {
    ref.read(appAuthStateProvider).authenticate();
    widget.onPinConfirmed();
  }

  /// Whether the biometric may stand in for the PIN under [lockout].
  ///
  /// The hard lock blocks guessing the PIN. To open the app the biometric
  /// is the owner, so it stays, as on the lock of the session. A sensitive
  /// action under the hard lock takes the recovery phrase alone.
  bool _biometricAllowedUnder(PinLockoutStatus lockout) =>
      !lockout.hardLocked || widget.purpose == PinCheckPurpose.unlockApp;

  /// Whether this check may take the device passcode instead of the PIN.
  ///
  /// Only while the user allows it: an owner whose passcode others know
  /// turns it off, and then the app PIN or the biometric alone go through.
  /// Under the hard lock it follows the biometric: it still opens the app,
  /// and a sensitive action takes the recovery phrase alone. Never for the
  /// wallet of an earlier installation, whose reinstall erased the choice.
  bool get _deviceCredentialAllowed =>
      widget.purpose != PinCheckPurpose.earlierInstallation &&
      ref.read(devicePasscodeUnlockProvider) &&
      _biometricAllowedUnder(_lockout);

  /// Test hook: runs the device-passcode fallback as its button would.
  @visibleForTesting
  Future<void> debugAuthWithDeviceCredential() => _authWithDeviceCredential();

  /// Lets a user who forgot the PIN go on with the device credential, where
  /// [_deviceCredentialAllowed]. It sits next to the biometric, which may be
  /// off or fail.
  Future<void> _authWithDeviceCredential() async {
    if (!_deviceCredentialAllowed) return;
    final t = AppLocalizations.of(context);
    final biometricService = ref.read(biometricServiceProvider);
    final authPrompt = ref.read(authPromptActiveProvider.notifier);

    if (!_capabilities.hasAnyAuth) {
      AppSnackBar.warning(context, t.pin_biometric_unavailable);
      return;
    }

    // Routes through the native CredentialAuthBridge on Android so the
    // BIOMETRIC_WEAK | DEVICE_CREDENTIAL mask is used (the only combination
    // that works on API 28-29 and survives Xiaomi/MIUI's replacement prompt).
    // Falls through to KeyguardManager.createConfirmDeviceCredentialIntent if
    // the prompt refuses to launch.
    authPrompt.begin();
    final result = await biometricService
        .unlockWithDeviceCredential(
          reason: t.pin_reset_biometric_reason,
          title: t.pin_reset_biometric_reason,
        )
        .run()
        .whenComplete(authPrompt.end);

    if (!mounted) return;

    result.fold(
      (error) => AppSnackBar.error(context, biometricErrorText(t, error)),
      (authenticated) async {
        if (!authenticated) return;
        BootTracer.mark('pin.confirmed.device_credential');
        unawaited(ref.read(pinServiceProvider).forgiveFailures());
        // As after Face ID: the wallet shows once the app is active again.
        await untilAppResumed();
        if (mounted) _confirmIdentity();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final canGoBack = widget.canGoBack;
    ref.listen(pinLockoutRevisionProvider, (_, _) => _reloadLockout());

    return PopScope(
      canPop: canGoBack,
      child: PinScreenScaffold(
        // One title for every mode: the screen opens loading and may go on
        // to biometrics or the PIN, and a title that changed with it would
        // read as a glitch.
        appBarTitle: t.pin_validate_security,
        onBack: canGoBack ? () => context.pop() : null,
        // Each mode change cross-fades, so the view never snaps from the
        // loading state to the PIN or biometric view.
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.durationBase),
          switchInCurve: Motion.curveEnter,
          switchOutCurve: Motion.curveExit,
          child: KeyedSubtree(
            key: ValueKey(_mode),
            child: switch (_mode) {
              _AuthMode.loading => const _DelayedProgress(),
              _AuthMode.biometric => _buildBiometricView(context, t),
              _AuthMode.pin => _buildPinView(context, t),
            },
          ),
        ),
      ),
    );
  }

  /// The biometric seal, shown while the native biometric prompt is up.
  Widget _buildBiometricView(BuildContext context, AppLocalizations t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Spacer(),
        BiometricSealView(seal: _seal, kind: BiometricKind.of(_capabilities)),
        const SizedBox(height: 8),
        Text(
          t.pin_biometric_access_reason,
          textAlign: TextAlign.center,
          style: context.textTheme.titleMedium?.copyWith(
            color: context.colors.textPrimary,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
        ),
        const Spacer(flex: 2),
        const SizedBox(height: 32),
        PrimaryButton(
          text: t.pin_use_biometric,
          onPressed: () => _authWithBiometrics(),
          isEnabled: !_isBiometricLoading,
          isLoading: _isBiometricLoading,
        ),
        const SizedBox(height: 4),
        PinTextAction(
          label: t.pin_use_pin,
          onPressed: _confirmed
              ? null
              : () => setState(() => _mode = _AuthMode.pin),
        ),
      ],
    );
  }

  /// What the header says about the lockout, or the usual prompt.
  String _lockoutText(AppLocalizations t) {
    if (_lockout.hardLocked) return t.pin_hard_locked;
    if (_lockout.wait > Duration.zero) {
      return t.pin_locked_wait(formatPinWait(_lockout.wait));
    }
    if (_lockout.failures >= 5) {
      return t.pin_attempts_left(_lockout.attemptsLeft);
    }
    return t.pin_validate_body;
  }

  /// The PIN is checked or accepted: no other way in may start meanwhile.
  bool get _checking => _isVerifying || _pinAccepted;

  Widget _buildPinView(BuildContext context, AppLocalizations t) {
    final canUseBiometric =
        _biometricEnabled &&
        _capabilities.hasBiometrics &&
        _biometricAllowedUnder(_lockout);

    return PinEntryView(
      controller: _pinController,
      length: _pinLength,
      errorCount: _errorCount,
      enabled: !_checking && !_lockout.blocked,
      busy: _isVerifying && !_pinAccepted,
      accepted: _pinAccepted,
      header: PinHeader(
        title: t.pin_validate_action,
        highlight: t.pin_word,
        subtitle: _lockoutText(t),
      ),
      // Re-trigger the prompt, switching back to the biometric splash so
      // the PIN form doesn't sit visible behind the native dialog.
      leadingKey: canUseBiometric
          ? PinKeypadKey.icon(
              icon: Icons.fingerprint_rounded,
              semanticLabel: t.pin_use_biometric,
              onPressed: _isBiometricLoading || _checking
                  ? null
                  : () {
                      setState(() => _mode = _AuthMode.biometric);
                      _seal.show();
                      _authWithBiometrics();
                    },
            )
          : null,
      footer: _buildFooter(context, t),
    );
  }

  /// Under a hard lock, the recovery phrase, the way back to the PIN. Where
  /// allowed, the device passcode for a user who forgot the PIN, with or
  /// without the biometric key, and to open the app under a hard lock too.
  Widget? _buildFooter(BuildContext context, AppLocalizations t) {
    final recover = _lockout.hardLocked
        ? TextButton(
            onPressed: _checking ? null : _recoverWithPhrase,
            style: TextButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            child: Text(
              t.pin_recover_action,
              textAlign: TextAlign.center,
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          )
        : null;
    final devicePasscode = _deviceCredentialAllowed
        ? TextButton(
            onPressed: _checking ? null : _authWithDeviceCredential,
            style: TextButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${t.pin_forgot} ',
                    style: TextStyle(color: context.colors.textSecondary),
                  ),
                  TextSpan(
                    text: t.pin_use_device_password,
                    style: TextStyle(
                      color: context.colors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
              style: context.textTheme.bodyMedium,
            ),
          )
        : null;
    if (recover == null && devicePasscode == null) return null;
    // The texts carry their own colors, so the off state dims them here.
    return AnimatedOpacity(
      opacity: _checking ? 0.4 : 1,
      duration: Motion.of(context, Motion.durationFast),
      curve: Motion.curveMove,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [?recover, ?devicePasscode],
      ),
    );
  }
}

/// A progress indicator that shows only when the session check is slow.
///
/// The check usually ends within a few frames. An indicator that appears
/// and goes at once reads as a flash, so it waits [Motion.durationSlow]
/// and then fades in.
class _DelayedProgress extends StatefulWidget {
  const _DelayedProgress();

  @override
  State<_DelayedProgress> createState() => _DelayedProgressState();
}

class _DelayedProgressState extends State<_DelayedProgress> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(Motion.durationSlow, () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: AnimatedOpacity(
        opacity: _visible ? 1 : 0,
        duration: Motion.of(context, Motion.durationBase),
        curve: Motion.curveEnter,
        child: const CircularProgressIndicator(),
      ),
    );
  }
}

/// [wait] as `m:ss`, or `h:mm:ss` from one hour.
String formatPinWait(Duration wait) {
  final seconds = wait.inSeconds + (wait.inMilliseconds % 1000 > 0 ? 1 : 0);
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}
