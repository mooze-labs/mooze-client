import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'pending_payment_link.dart';

/// Catches links opened from outside the app before the router sees them.
///
/// The engine delivers a link opened while the app runs as pushed route
/// information. Observers get it in the order they were added, so once this
/// one is installed before `runApp`, it answers first: a location with a
/// scheme is captured as a pending payment link (when it is one) and
/// reported as handled. The router never navigates, and the pages on the
/// stack keep their arguments. The router's own redirect remains as the
/// backstop, and covers the cold-start link that arrives as the initial
/// route.
class ExternalLinkInterceptor with WidgetsBindingObserver {
  ExternalLinkInterceptor._();

  static final ExternalLinkInterceptor _instance = ExternalLinkInterceptor._();
  static bool _installed = false;

  /// Adds the interceptor to the binding. Call once, before `runApp`.
  static void install() {
    if (_installed) return;
    _installed = true;
    WidgetsBinding.instance.addObserver(_instance);
  }

  @visibleForTesting
  static void uninstall() {
    if (!_installed) return;
    _installed = false;
    WidgetsBinding.instance.removeObserver(_instance);
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    final uri = routeInformation.uri;
    if (uri.scheme.isEmpty) return SynchronousFuture(false);
    PendingPaymentLink.tryCapture(uri);
    return SynchronousFuture(true);
  }
}
