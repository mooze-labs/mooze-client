import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart' show Either, Right;

import 'package:mooze_mobile/features/settings/domain/entities/security_settings_authorization.dart';
import 'package:mooze_mobile/features/settings/domain/entities/session_lock_timeout.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/security_settings_authorization_provider.dart';
import 'package:mooze_mobile/shared/authentication/providers/biometric_service_provider.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

/// Security preferences, persisted via SharedPreferences and read synchronously
/// in `build()`. Synchronous reads matter: the privacy shield and session lock
/// consult these providers from inside lifecycle callbacks and must decide
/// within a single frame. `sharedPreferencesProvider` is overridden at startup
/// with an already-loaded instance, so the reads never block.
///
/// A change that lowers the protection writes only with a fresh
/// [SecuritySettingsAuthorization], which it consumes: whoever holds the
/// unlocked app for a moment cannot quietly open it for later. A change that
/// raises the protection needs none. Each setter returns whether it wrote.

/// Whether a change that [weakens] the protection may go ahead. Redeems
/// [authorization] when it does weaken it.
bool _mayChange(
  Ref ref, {
  required bool weakens,
  required SecuritySettingsAuthorization? authorization,
}) {
  if (!weakens) return true;
  return ref
      .read(securitySettingsAuthorizationProvider.notifier)
      .redeem(authorization);
}

/// Master switch for the session lock — "Use Biometric/PIN Lock". When off,
/// returning to the foreground never requires re-authentication.
class SessionLockEnabledNotifier extends Notifier<bool> {
  static const _key = 'sessionLockEnabled';

  @override
  bool build() {
    // Default ON: preserve the historical re-authenticate-on-resume behavior
    // for existing users who never visit the new screen.
    return ref.read(sharedPreferencesProvider).getBool(_key) ?? true;
  }

  /// Turning the lock off takes [authorization]; turning it on, nothing.
  Future<bool> setEnabled(
    bool enabled, {
    SecuritySettingsAuthorization? authorization,
  }) async {
    final weakens = state && !enabled;
    if (!_mayChange(ref, weakens: weakens, authorization: authorization)) {
      return false;
    }
    await ref.read(sharedPreferencesProvider).setBool(_key, enabled);
    state = enabled;
    return true;
  }
}

final sessionLockEnabledProvider =
    NotifierProvider<SessionLockEnabledNotifier, bool>(
      SessionLockEnabledNotifier.new,
    );

/// "Protect App Switcher" — whether the branded privacy shield covers the app
/// while it is inactive/backgrounded. Independent of the session lock.
class PrivacyShieldEnabledNotifier extends Notifier<bool> {
  static const _key = 'privacyShieldEnabled';

  @override
  bool build() {
    // Default ON: the safe default for a wallet.
    return ref.read(sharedPreferencesProvider).getBool(_key) ?? true;
  }

  /// Turning the shield off takes [authorization]; turning it on, nothing.
  Future<bool> setEnabled(
    bool enabled, {
    SecuritySettingsAuthorization? authorization,
  }) async {
    final weakens = state && !enabled;
    if (!_mayChange(ref, weakens: weakens, authorization: authorization)) {
      return false;
    }
    await ref.read(sharedPreferencesProvider).setBool(_key, enabled);
    state = enabled;
    return true;
  }
}

final privacyShieldEnabledProvider =
    NotifierProvider<PrivacyShieldEnabledNotifier, bool>(
      PrivacyShieldEnabledNotifier.new,
    );

/// Whether the app is covered as it leaves the foreground: while the user
/// protects the app switcher, or while the session lock is on, which needs
/// a cover already in place to show its lock over on the way back. With
/// both off, nothing covers it, the native cover of iOS included.
final appCoveredProvider = Provider<bool>(
  (ref) =>
      ref.watch(privacyShieldEnabledProvider) ||
      ref.watch(sessionLockEnabledProvider),
);

/// "Lock After" — the grace period before a backgrounded session must
/// re-authenticate.
class SessionLockTimeoutNotifier extends Notifier<SessionLockTimeout> {
  @override
  SessionLockTimeout build() {
    return SessionLockTimeout.fromPrefs(ref.read(sharedPreferencesProvider));
  }

  /// A longer timeout takes [authorization]; a shorter one, nothing.
  Future<bool> setTimeout(
    SessionLockTimeout timeout, {
    SecuritySettingsAuthorization? authorization,
  }) async {
    final weakens = timeout.duration > state.duration;
    if (!_mayChange(ref, weakens: weakens, authorization: authorization)) {
      return false;
    }
    await ref
        .read(sharedPreferencesProvider)
        .setString(SessionLockTimeout.prefsKey, timeout.storageValue);
    state = timeout;
    return true;
  }
}

final sessionLockTimeoutProvider =
    NotifierProvider<SessionLockTimeoutNotifier, SessionLockTimeout>(
      SessionLockTimeoutNotifier.new,
    );

/// "Use the device passcode" — whether the PIN screens offer the device
/// passcode, for a user who forgot the PIN: those that open the app (cold
/// start, session lock) and those of a sensitive action (seed reveal,
/// deletion, PIN change, security settings, merchant mode exit).
///
/// Default ON, for new installs and updates alike: a user who forgets the
/// PIN must not lose the way to the funds. An owner whose passcode others
/// know (a family, a shop) turns it off, and keeps it off; then those
/// screens take the app PIN or the biometric alone. The choice lives in
/// the preferences, which a reinstall erases, so the wallet of an earlier
/// installation never offers it (`PinCheckPurpose.earlierInstallation`).
class DevicePasscodeUnlockNotifier extends Notifier<bool> {
  static const prefsKey = 'devicePasscodeUnlockAllowed';

  @override
  bool build() => ref.read(sharedPreferencesProvider).getBool(prefsKey) ?? true;

  /// Allowing the device passcode takes [authorization]; refusing it,
  /// nothing.
  Future<bool> setAllowed(
    bool allowed, {
    SecuritySettingsAuthorization? authorization,
  }) async {
    final weakens = allowed && !state;
    if (!_mayChange(ref, weakens: weakens, authorization: authorization)) {
      return false;
    }
    await ref.read(sharedPreferencesProvider).setBool(prefsKey, allowed);
    state = allowed;
    return true;
  }
}

final devicePasscodeUnlockProvider =
    NotifierProvider<DevicePasscodeUnlockNotifier, bool>(
      DevicePasscodeUnlockNotifier.new,
    );

/// "Biometric unlock" — whether Face ID or the fingerprint opens the app in
/// place of the PIN. The biometric service keeps it and
/// [isBiometricEnabledProvider] reads it.
///
/// Turning it on lets every face or finger enrolled on the device open the
/// app, so it takes [SecuritySettingsAuthorization] from a check of the app
/// PIN; turning it off, nothing. The setup turns it on through the service
/// right after the PIN is created, which is that check.
class BiometricUnlockSetting {
  BiometricUnlockSetting(this._ref);

  final Ref _ref;

  /// Writes [enabled]. Right(false) when the change was refused for want of
  /// a fresh authorization; Left when the storage failed.
  Future<Either<String, bool>> setEnabled(
    bool enabled, {
    SecuritySettingsAuthorization? authorization,
  }) async {
    if (!_mayChange(_ref, weakens: enabled, authorization: authorization)) {
      return const Right(false);
    }
    final saved = await _ref
        .read(biometricServiceProvider)
        .setEnabled(enabled)
        .run();
    return saved.map((_) {
      _ref.invalidate(isBiometricEnabledProvider);
      return true;
    });
  }
}

final biometricUnlockSettingProvider = Provider<BiometricUnlockSetting>(
  BiometricUnlockSetting.new,
);
