import 'package:mooze_mobile/app/session/app_auth_state.dart';

/// Who may open a route.
enum RouteClass {
  /// Always: boot and the PIN screen.
  public,

  /// Without a wallet behind a PIN; see [guardRedirect] for the exceptions.
  onboarding,

  /// Before the PIN, while the wallet of an earlier installation awaits the
  /// user's choice.
  previousWallet,

  /// In merchant mode, or after the PIN.
  merchant,

  /// In a debug build, after the PIN.
  debug,

  /// After the PIN. Every route the table does not name.
  authenticated,
}

/// The policy table: exact paths.
const Map<String, RouteClass> _exactRoutes = {
  '/splash': RouteClass.public,
  '/setup/pin/verify': RouteClass.public,
  // Lifts the PIN hard lock with the recovery phrase.
  '/setup/pin/recover': RouteClass.public,
  '/setup/first-access': RouteClass.onboarding,
  '/setup/onboarding': RouteClass.onboarding,
  '/setup/import-wallet': RouteClass.onboarding,
  '/setup/import-wallet/seed-qr': RouteClass.onboarding,
  '/setup/wallet-import-loading': RouteClass.onboarding,
  '/setup/pin/new': RouteClass.onboarding,
  '/setup/pin/confirm': RouteClass.onboarding,
  '/setup/biometric': RouteClass.onboarding,
  // Use or remove the wallet an earlier installation left in the Keychain.
  '/setup/previous-wallet': RouteClass.previousWallet,
  '/setup/previous-wallet/removing': RouteClass.previousWallet,
  '/merchant': RouteClass.merchant,
  '/merchant/exit': RouteClass.merchant,
};

/// The policy table: path prefixes, for nested and parameterised routes.
const Map<String, RouteClass> _routePrefixes = {
  '/setup/create-wallet/': RouteClass.onboarding,
  // The merchant charge shows the Pix payment screen.
  '/pix/payment/': RouteClass.merchant,
  '/dev/': RouteClass.debug,
};

/// The PIN screens a PIN change goes through.
const Set<String> _pinChangeRoutes = {'/setup/pin/new', '/setup/pin/confirm'};

/// The steps of the onboarding after the first PIN is saved.
const Set<String> _onboardingEndRoutes = {
  '/setup/biometric',
  '/setup/wallet-import-loading',
};

const String _splash = '/splash';
const String _merchantExit = '/merchant/exit';

/// The class of [path] in the policy table. A route the table does not name
/// needs the PIN, so a new screen is closed until it is classified.
RouteClass classifyRoute(String path) {
  final exact = _exactRoutes[path];
  if (exact != null) return exact;
  for (final MapEntry(key: prefix, value: routeClass)
      in _routePrefixes.entries) {
    if (path.startsWith(prefix)) return routeClass;
  }
  return RouteClass.authenticated;
}

/// What the guard knows when it decides.
class RouteAccess {
  const RouteAccess({
    required this.status,
    this.lockedBehindOverlay = false,
    this.finishingOnboarding = false,
    this.merchantMode = false,
    this.pinChangeAuthorized = false,
    this.previousWalletPending = false,
    this.debugBuild = false,
  });

  final AuthStatus status;

  /// See [AppAuthState.lockedBehindOverlay].
  final bool lockedBehindOverlay;

  /// See [AppAuthState.finishingOnboarding].
  final bool finishingOnboarding;

  /// Merchant mode is on: the device is a kiosk until the exit PIN.
  final bool merchantMode;

  /// The navigation carries the outstanding PIN change token.
  final bool pinChangeAuthorized;

  /// A wallet found in the Keychain may come from an earlier installation,
  /// and the user has not chosen yet (`PreviousInstall`).
  final bool previousWalletPending;

  final bool debugBuild;

  /// The pages of the wallet may show: after the PIN, or under the session
  /// lock that followed it.
  bool get unlocked =>
      status == AuthStatus.authenticated || lockedBehindOverlay;
}

/// Where the router goes instead of [location], or `null` to let it open.
///
/// | Class         | Opens when                                          | Else            |
/// |---------------|-----------------------------------------------------|-----------------|
/// | public        | always                                              | —               |
/// | onboarding    | no wallet; the PIN screens with a PIN change token; | `/splash`       |
/// |               | biometrics and loading right after the first PIN    |                 |
/// | previousWallet| before the first PIN, while the wallet of an        | `/splash`       |
/// |               | earlier installation awaits the user's choice       |                 |
/// | merchant      | merchant mode, or unlocked                          | `/splash`       |
/// | debug         | debug build and unlocked                            | `/splash`       |
/// | authenticated | unlocked                                            | `/splash`       |
///
/// In merchant mode every route outside public, merchant and (with no
/// wallet) onboarding goes to the exit screen, whose way out needs the PIN.
/// The query string never changes a decision.
String? guardRedirect(String location, RouteAccess access) {
  final path = Uri.tryParse(location)?.path ?? location;
  final blocked = access.merchantMode ? _merchantExit : _splash;
  switch (classifyRoute(path)) {
    case RouteClass.public:
      return null;
    case RouteClass.onboarding:
      if (access.status == AuthStatus.noWallet) return null;
      final authenticated = access.status == AuthStatus.authenticated;
      if (authenticated && !access.merchantMode) {
        if (access.pinChangeAuthorized && _pinChangeRoutes.contains(path)) {
          return null;
        }
        if (access.finishingOnboarding && _onboardingEndRoutes.contains(path)) {
          return null;
        }
      }
      return blocked;
    case RouteClass.previousWallet:
      final beforePin =
          access.status == AuthStatus.locked && !access.lockedBehindOverlay;
      return access.previousWalletPending && beforePin && !access.merchantMode
          ? null
          : blocked;
    case RouteClass.merchant:
      return access.merchantMode || access.unlocked ? null : _splash;
    case RouteClass.debug:
      return access.debugBuild && access.unlocked && !access.merchantMode
          ? null
          : blocked;
    case RouteClass.authenticated:
      return access.unlocked && !access.merchantMode ? null : blocked;
  }
}
