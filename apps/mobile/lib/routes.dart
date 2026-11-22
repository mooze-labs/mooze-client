import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/address_explorer/routes.dart';
import 'package:mooze_mobile/features/favorite_payers/routes.dart';
import 'package:mooze_mobile/features/merchant/routes.dart';
import 'package:mooze_mobile/features/pix/routes.dart';
import 'package:mooze_mobile/features/settings/routes.dart';
import 'package:mooze_mobile/features/transaction_history/routes.dart';
import 'package:mooze_mobile/features/wallet/routes.dart';
import 'package:mooze_mobile/features/wallet_level/routes.dart';
import 'package:mooze_mobile/shared/deep_links/pending_payment_link.dart';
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
  ],
);

/// Builds the app router around [routes].
GoRouter createAppRouter({
  required List<RouteBase> routes,
  GlobalKey<NavigatorState>? navigatorKey,
}) {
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
    redirect: (context, state) =>
        externalUriRedirect(state.uri, lastGoodLocation),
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
