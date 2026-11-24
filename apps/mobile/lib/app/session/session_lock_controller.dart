import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/features/merchant/external/datasources/merchant_mode_local_datasource.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_provider.dart';
import 'package:mooze_mobile/shared/clock/monotonic_clock.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

import 'auth_prompt_controller.dart';
import 'session_lock_state.dart';

/// Where both clocks stood at one moment.
typedef _Instant = ({DateTime wall, Duration monotonic});

/// Decides whether returning to the foreground requires re-authentication.
///
/// Concerned only with the auth decision — covering the screen is the privacy
/// shield's job. All transitions are synchronous so the decision is committed
/// before the first foreground frame. Gated by the user's "Use Biometric/PIN
/// Lock" preference and the configurable "Lock After" timeout, both read
/// synchronously from the settings providers.
class SessionLockController extends Notifier<SessionLockState> {
  /// How far the wall clock may fall behind the monotonic one before the
  /// time away counts as unknown. Covers the rounding of two clocks read
  /// side by side and the small steps of a network time sync; a clock set
  /// back by hand moves much more.
  static const clockSkewTolerance = Duration(seconds: 1);

  /// When the app last truly backgrounded (`paused` / `hidden`). In-memory only;
  /// a cold start is gated by the splash → verify-PIN flow instead. Distinct
  /// from a transient `inactive` so a glance at control center never starts the
  /// lock timer.
  _Instant? _backgroundedAt;

  /// Test-only override for the configured timeout, so the within-window branch
  /// can be exercised without seeding prefs. Null in production (the value is
  /// read from [sessionLockTimeoutProvider]).
  Duration? _timeoutOverride;

  @override
  SessionLockState build() => SessionLockState.unlocked;

  bool get _enabled => ref.read(sessionLockEnabledProvider);

  bool get _isMerchant =>
      ref
          .read(sharedPreferencesProvider)
          .getBool(MerchantModeLocalDataSource.merchantModeActiveKey) ??
      false;

  Duration get _timeout =>
      _timeoutOverride ?? ref.read(sessionLockTimeoutProvider).duration;

  _Instant _now() => (
    wall: ref.read(clockProvider).now(),
    monotonic: ref.read(monotonicClockProvider).elapsed(),
  );

  /// Records the moment the app truly backgrounded. Called on `paused` /
  /// `hidden` only.
  void onBackgrounded() {
    if (!_enabled) return;
    if (state == SessionLockState.locked) return;
    // A native auth prompt backgrounds the app on some platforms (notably
    // Android, where BiometricPrompt fires `paused`). That is not a real
    // backgrounding — recording it would lock the session the instant the
    // prompt is dismissed.
    if (ref.read(authPromptActiveProvider)) return;
    _backgroundedAt = _now();
  }

  /// Resolves the lock on resume, synchronously, before the first foreground
  /// frame.
  void onResumed() {
    final backgroundedAt = _backgroundedAt;
    _backgroundedAt = null;

    if (state == SessionLockState.locked) return;

    // Lock disabled, merchant mode, or never actually backgrounded → no auth.
    if (!_enabled || _isMerchant || backgroundedAt == null) {
      state = SessionLockState.unlocked;
      return;
    }

    if (_expiredSince(backgroundedAt)) {
      state = SessionLockState.locked;
      // The route guard learns the session is covered. The pages under the
      // overlay stay: the user comes back where they left.
      ref.read(appAuthStateProvider).lockSession();
    } else {
      state = SessionLockState.unlocked;
    }
  }

  /// Whether the time away since [departure] reached the timeout.
  ///
  /// The monotonic clock is the measure a changed device clock cannot
  /// shorten. The wall clock still counts: on Android the monotonic clock of
  /// Dart stops while the device sleeps, and only the wall clock covers that
  /// time. So a wall clock set forward locks as well, since it looks just
  /// like a sleep. A wall clock that went back, below zero or behind the
  /// monotonic one, was set back while away: the time away is unknown, and
  /// it locks.
  bool _expiredSince(_Instant departure) {
    final now = _now();
    final wall = now.wall.difference(departure.wall);
    final monotonic = now.monotonic - departure.monotonic;
    if (wall.isNegative || wall < monotonic - clockSkewTolerance) return true;
    return monotonic >= _timeout || wall >= _timeout;
  }

  /// Clears the lock after the embedded verify-PIN flow authenticates.
  void unlock() {
    state = SessionLockState.unlocked;
    ref.read(appAuthStateProvider).authenticate();
  }

  /// Seeds a background that began at [instant] by the wall clock, and now
  /// by the monotonic one, so the timeout branch of [onResumed] can be
  /// exercised deterministically in tests.
  @visibleForTesting
  void debugSetBackgroundedAt(DateTime instant) => _backgroundedAt = (
    wall: instant,
    monotonic: ref.read(monotonicClockProvider).elapsed(),
  );

  /// Overrides the configured timeout for tests.
  @visibleForTesting
  set debugTimeout(Duration value) => _timeoutOverride = value;
}

final sessionLockControllerProvider =
    NotifierProvider<SessionLockController, SessionLockState>(
      SessionLockController.new,
    );
