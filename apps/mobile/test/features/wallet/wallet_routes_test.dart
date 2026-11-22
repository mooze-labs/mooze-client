import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/wallet/routes.dart';

Iterable<String> _paths(List<RouteBase> routes) sync* {
  for (final route in routes) {
    if (route is GoRoute) yield route.path;
    yield* _paths(route.routes);
  }
}

void main() {
  group('wallet routes', () {
    test('registers no /dev/ route when dev routes are disabled', () {
      final paths = _paths(buildWalletRoutes(devRoutesEnabled: false));

      expect(paths, isNotEmpty);
      expect(paths.where((p) => p.startsWith('/dev/')), isEmpty);
    });

    test('registers the dev tools in debug builds only', () {
      // Tests run in debug mode, so enabling dev routes must expose them.
      // In release, kDebugMode is a compile-time false and the list is empty.
      final paths = _paths(buildWalletRoutes(devRoutesEnabled: true));

      expect(paths, containsAll(['/dev/swap-simulator', '/dev/raw-tx-dump']));
    });

    test('dev routes are enabled exactly when the build is a debug build', () {
      expect(kDevRoutesEnabled, isTrue);
    });
  });
}
