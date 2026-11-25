import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where this process stands on the identity of the user.
enum AuthStatus {
  /// Boot has not decided yet.
  unknown,

  /// No wallet behind a PIN: none yet, its setup is not finished, or it was
  /// just deleted. The onboarding is open.
  noWallet,

  /// A wallet exists and its PIN is needed: before the first unlock of the
  /// process, or while the session lock covers the app.
  locked,

  /// The PIN, a biometric or the device credential was confirmed in this
  /// process.
  authenticated,
}

/// The authentication state of the process, which the route guard reads.
///
/// It lives in memory only: a new process starts [AuthStatus.unknown], so a
/// cold start always passes the PIN. Boot (the splash), the PIN screens, the
/// session lock, the end of onboarding and the deletion of the wallet move
/// it; see each method.
class AppAuthState extends ChangeNotifier {
  AppAuthState();

  /// The state of this process.
  static final AppAuthState instance = AppAuthState();

  AuthStatus _status = AuthStatus.unknown;
  bool _unlockedThisProcess = false;
  bool _finishingOnboarding = false;
  String? _pendingLocation;

  AuthStatus get status => _status;

  bool get isAuthenticated => _status == AuthStatus.authenticated;

  /// The session lock covers pages that were opened after an unlock of this
  /// process. The lock overlay takes every input until the PIN, and the
  /// pages stay as they were, so the user comes back where they left.
  bool get lockedBehindOverlay =>
      _status == AuthStatus.locked && _unlockedThisProcess;

  /// The first PIN of the wallet was just set, or the wallet of an earlier
  /// installation was just opened by its PIN: the last steps of the
  /// onboarding (biometrics, the loading of the wallet) may open.
  bool get finishingOnboarding => _finishingOnboarding;

  /// Boot found no wallet behind a PIN, or the wallet was deleted. Forgets
  /// the unlock of the process and any pending location.
  void setNoWallet() {
    _unlockedThisProcess = false;
    _finishingOnboarding = false;
    _pendingLocation = null;
    _set(AuthStatus.noWallet);
  }

  /// Boot found a wallet: the PIN is needed before any wallet page. A hard
  /// lock: pages opened before it need the PIN again.
  void lock() {
    _unlockedThisProcess = false;
    _finishingOnboarding = false;
    _set(AuthStatus.locked);
  }

  /// The session lock covers the app after an unlock. Before one, there is
  /// nothing to cover and nothing changes.
  void lockSession() {
    if (_status != AuthStatus.authenticated) return;
    _set(AuthStatus.locked);
  }

  /// The PIN, a biometric or the device credential was confirmed.
  void authenticate() {
    _unlockedThisProcess = true;
    _set(AuthStatus.authenticated);
  }

  /// The first PIN of the wallet was saved: the user who set it is
  /// authenticated, and the onboarding has its last steps to show.
  void completeInitialPinSetup() {
    _finishingOnboarding = true;
    authenticate();
  }

  /// The user chose the wallet an earlier installation left, and its PIN
  /// was confirmed: it opens as a new wallet does, through the loading of
  /// the wallet, while it connects and its balances arrive. Before the PIN
  /// it opens nothing.
  void openPreviousWallet() {
    if (_status != AuthStatus.authenticated) return;
    _finishingOnboarding = true;
  }

  /// The onboarding is over: its last steps close.
  void endOnboarding() => _finishingOnboarding = false;

  /// Keeps [location] to open once the PIN is confirmed. Only an internal
  /// location (a path, no scheme, no host) is kept: external input is never
  /// replayed as a route.
  void rememberPendingLocation(String location) {
    final uri = Uri.tryParse(location);
    final internal =
        uri != null &&
        uri.scheme.isEmpty &&
        !uri.hasAuthority &&
        location.startsWith('/');
    _pendingLocation = internal ? location : null;
  }

  /// The location kept by [rememberPendingLocation], once.
  String? takePendingLocation() {
    final location = _pendingLocation;
    _pendingLocation = null;
    return location;
  }

  void _set(AuthStatus status) {
    if (_status == status) return;
    _status = status;
    notifyListeners();
  }
}

/// The authentication state of the process. Tests override it with their
/// own [AppAuthState].
final appAuthStateProvider = Provider<AppAuthState>(
  (ref) => AppAuthState.instance,
);
