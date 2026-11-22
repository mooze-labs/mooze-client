import 'package:mooze_mobile/features/settings/domain/entities/session_lock_timeout.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The unlock session: how long a confirmed PIN keeps the app open.
///
/// The PIN itself (hash, lockout, recovery) is [PinService]'s.
class AuthenticationService {
  /// Starts a session: the user just proved who they are.
  Future<void> markAuthenticated() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt("lastAuthTime", DateTime.now().millisecondsSinceEpoch);
  }

  /// Unconditionally clears the current session so the next app open always
  /// requires PIN entry.
  ///
  /// Must be called after any operation that changes the PIN so the old
  /// session cannot bypass the new PIN.
  Future<void> invalidateSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove("lastAuthTime");
  }

  Future<bool> hasValidSession() async {
    final prefs = await SharedPreferences.getInstance();
    final lastAuthTime = prefs.getInt("lastAuthTime");

    if (lastAuthTime == null) {
      return false;
    }

    final lastAuth = DateTime.fromMillisecondsSinceEpoch(lastAuthTime);
    final diff = DateTime.now().difference(lastAuth);

    // Honour the user-configurable "Lock After" timeout. A zero duration means
    // any prior session is already invalid, so a cold open re-authenticates.
    return diff < SessionLockTimeout.fromPrefs(prefs).duration;
  }
}
