import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/router/route_policy.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/features/merchant/external/datasources/merchant_mode_local_datasource.dart';
import 'package:mooze_mobile/features/address_explorer/routes.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/favorite_payers/routes.dart';
import 'package:mooze_mobile/features/merchant/routes.dart';
import 'package:mooze_mobile/features/pix/routes.dart';
import 'package:mooze_mobile/features/settings/routes.dart';
import 'package:mooze_mobile/features/transaction_history/routes.dart';
import 'package:mooze_mobile/features/wallet/routes.dart';
import 'package:mooze_mobile/features/wallet_level/routes.dart';
import 'package:mooze_mobile/shared/deep_links/pending_payment_link.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import './features/setup/routes.dart';
import 'features/splash/presentation/splash_screen.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

final router = createAppRouter(
  navigatorKey: rootNavigatorKey,
  routes: [
    GoRoute(
      path: '/splash',
      pageBuilder:
          (context, state) => CustomTransitionPage(
            child: SplashScreen(),
            transitionsBuilder: (
              context,
              animation,
              secondaryAnimation,
              child,
            ) {
              return FadeTransition(opacity: animation, child: child);
            },
          ),
    ),
    ...setupRoutes,
    ...walletRoutes,
    ...transactionHistoryRoutes,
    ...pixRoutes,
    ...walletLevelsRoutes,
    ...settingsRoutes,
    ...merchantRoutes,
    ...addressExplorerRoutes,
    ...favoritePayersRoutes,
    ...crossChainRoutes,
  ],
);

/// Builds the app router around [routes], guarded by [authState] (the state
/// of this process unless a test passes its own).
GoRouter createAppRouter({
  required List<RouteBase> routes,
  GlobalKey<NavigatorState>? navigatorKey,
  AppAuthState? authState,
}) {
  final auth = authState ?? AppAuthState.instance;

  /// Last internal location that resolved to a real route. Used to return
  /// the user to where they were after an incoming link is captured.
  String? lastGoodLocation;

  late final GoRouter router;
  router = GoRouter(
    navigatorKey: navigatorKey,
    initialLocation: '/splash',
    // Boot always starts at the splash. The platform's initial route is
    // input from outside: another app can launch the Android activity with
    // any route (`--es route /settings/...`), and a plain path carries no
    // scheme for the redirect below to catch. Payment links reach Dart
    // through `PaymentLinkChannel`, not as a route.
    overridePlatformDefaultLocation: true,
    // Backstop. With Flutter deep linking off, the engine no longer hands
    // links opened from outside (`bitcoin:`, `liquidnetwork:`, `liquid:`) to
    // the router. Should one reach it as pushed route information anyway,
    // the router would match only the path, so
    // `bitcoin:/settings/delete-wallet/deleting` would open that screen.
    // External input is data, never a route: any location with a scheme is
    // captured as a pending payment link (when it is one) and the user stays
    // where they were.
    //
    // Then the route policy (`route_policy.dart`): no wallet page before the
    // PIN of this process, no setup page once a wallet exists, no way out of
    // the merchant kiosk without the exit PIN. A location it refuses before
    // the PIN is kept, and opened once the PIN is confirmed.
    //
    // No `refreshListenable`: a change of the state never moves the user by
    // itself. The flows that change it navigate right after, and the session
    // lock is an overlay that keeps the pages under it.
    redirect: (context, state) {
      final external = externalUriRedirect(state.uri, lastGoodLocation);
      if (external != null) return external;
      final location = state.uri.toString();
      final target = guardRedirect(location, _routeAccess(context, auth, state));
      if (target == '/splash' &&
          classifyRoute(state.uri.path) == RouteClass.authenticated) {
        auth.rememberPendingLocation(location);
      }
      return target;
    },
    // Unknown internal locations fall back instead of a dead error page.
    onException: (context, state, router) {
      router.go(lastGoodLocation ?? '/splash');
    },
    routes: routes,
  );
  router.routerDelegate.addListener(() {
    final config = router.routerDelegate.currentConfiguration;
    if (config.isError || config.uri.scheme.isNotEmpty) return;
    lastGoodLocation = config.uri.toString();
  });
  return router;
}

/// What the guard knows about this navigation.
RouteAccess _routeAccess(
  BuildContext context,
  AppAuthState auth,
  GoRouterState state,
) {
  final container = ProviderScope.containerOf(context, listen: false);
  final merchantMode =
      container
          .read(sharedPreferencesProvider)
          .getBool(MerchantModeLocalDataSource.merchantModeActiveKey) ??
      false;
  final token = pinChangeTokenOf(state.extra);
  return RouteAccess(
    status: auth.status,
    lockedBehindOverlay: auth.lockedBehindOverlay,
    finishingOnboarding: auth.finishingOnboarding,
    merchantMode: merchantMode,
    pinChangeAuthorized:
        token != null &&
        container.read(pinChangeAuthorizationProvider.notifier).accepts(token),
    previousWalletPending:
        container.read(previousInstallProvider).walletPending,
    debugBuild: kDebugMode,
  );
}

/// The PIN change token a navigation to the PIN screens carries: the extra
/// of `/setup/pin/new`, or the `authorization` of `/setup/pin/confirm`.
@visibleForTesting
PinChangeAuthorization? pinChangeTokenOf(Object? extra) => switch (extra) {
  final PinChangeAuthorization token => token,
  {'authorization': final PinChangeAuthorization token} => token,
  _ => null,
};

/// Where the router goes instead of [uri] when it came from outside the app.
///
/// Internal navigation has no scheme and passes through (`null`). Anything
/// with a scheme is captured as data when it is a payment link and replaced
/// by [lastGoodLocation], or the splash on cold start.
@visibleForTesting
String? externalUriRedirect(Uri uri, String? lastGoodLocation) {
  if (uri.scheme.isEmpty) return null;
  PendingPaymentLink.tryCapture(uri);
  return lastGoodLocation ?? '/splash';
}
