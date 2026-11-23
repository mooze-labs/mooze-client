import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/router/route_policy.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/routes.dart';

/// The states the guard tells apart.
enum _State { unknown, noWallet, lockedCold, lockedOverlay, authenticated }

RouteAccess _access(
  _State state, {
  bool merchantMode = false,
  bool pinChangeAuthorized = false,
  bool finishingOnboarding = false,
  bool previousWalletPending = false,
  bool debugBuild = true,
}) => RouteAccess(
  status: switch (state) {
    _State.unknown => AuthStatus.unknown,
    _State.noWallet => AuthStatus.noWallet,
    _State.lockedCold || _State.lockedOverlay => AuthStatus.locked,
    _State.authenticated => AuthStatus.authenticated,
  },
  lockedBehindOverlay: state == _State.lockedOverlay,
  merchantMode: merchantMode,
  pinChangeAuthorized: pinChangeAuthorized,
  finishingOnboarding: finishingOnboarding,
  previousWalletPending: previousWalletPending,
  debugBuild: debugBuild,
);

/// Every full path the router knows.
List<String> _allPaths() {
  final paths = <String>[];
  void walk(List<RouteBase> routes, String parent) {
    for (final route in routes) {
      if (route is GoRoute) {
        final full = route.path.startsWith('/')
            ? route.path
            : (parent == '/' ? '/${route.path}' : '$parent/${route.path}');
        paths.add(full);
        walk(route.routes, full);
      } else if (route is ShellRouteBase) {
        walk(route.routes, parent);
      }
    }
  }

  walk(router.configuration.routes, '/');
  return paths;
}

void main() {
  group('classification of the routes of the app', () {
    const expected = {
      '/splash': RouteClass.public,
      '/setup/pin/verify': RouteClass.public,
      '/setup/pin/recover': RouteClass.public,
      '/setup/first-access': RouteClass.onboarding,
      '/setup/onboarding': RouteClass.onboarding,
      '/setup/create-wallet/configure-seeds': RouteClass.onboarding,
      '/setup/create-wallet/display-seeds': RouteClass.onboarding,
      '/setup/create-wallet/confirm-seeds': RouteClass.onboarding,
      '/setup/import-wallet': RouteClass.onboarding,
      '/setup/import-wallet/seed-qr': RouteClass.onboarding,
      '/setup/wallet-import-loading': RouteClass.onboarding,
      '/setup/pin/new': RouteClass.onboarding,
      '/setup/pin/confirm': RouteClass.onboarding,
      '/setup/biometric': RouteClass.onboarding,
      '/setup/previous-wallet': RouteClass.previousWallet,
      '/setup/previous-wallet/removing': RouteClass.previousWallet,
      '/merchant': RouteClass.merchant,
      '/merchant/exit': RouteClass.merchant,
      '/pix/payment/:transaction_id': RouteClass.merchant,
      '/dev/swap-simulator': RouteClass.debug,
      '/dev/raw-tx-dump': RouteClass.debug,
    };

    test('every route has the class of the policy table', () {
      final paths = _allPaths();
      expect(paths, containsAll(expected.keys), reason: 'table is current');
      for (final path in paths) {
        expect(
          classifyRoute(path),
          expected[path] ?? RouteClass.authenticated,
          reason: path,
        );
      }
    });

    test('a route the table does not name needs the PIN', () {
      expect(classifyRoute('/setup/new-step'), RouteClass.authenticated);
      expect(classifyRoute('/anything'), RouteClass.authenticated);
      expect(classifyRoute('/merchant/other'), RouteClass.authenticated);
      expect(classifyRoute('/pix/payment/abc'), RouteClass.merchant);
    });
  });

  group('decisions', () {
    /// Expected redirect per state, outside merchant mode.
    void expectRow(
      String path,
      Map<_State, String?> row, {
      bool pinChangeAuthorized = false,
      bool finishingOnboarding = false,
      bool previousWalletPending = false,
    }) {
      for (final MapEntry(key: state, value: target) in row.entries) {
        expect(
          guardRedirect(
            path,
            _access(
              state,
              pinChangeAuthorized: pinChangeAuthorized,
              finishingOnboarding: finishingOnboarding,
              previousWalletPending: previousWalletPending,
            ),
          ),
          target,
          reason: '$path in $state',
        );
      }
    }

    test('public routes are always open', () {
      for (final path in [
        '/splash',
        '/setup/pin/verify',
        '/setup/pin/recover',
      ]) {
        for (final state in _State.values) {
          expect(guardRedirect(path, _access(state)), isNull);
          expect(
            guardRedirect(path, _access(state, merchantMode: true)),
            isNull,
          );
        }
      }
    });

    test('onboarding is open only without a wallet', () {
      for (final path in [
        '/setup/first-access',
        '/setup/onboarding',
        '/setup/create-wallet/display-seeds',
        '/setup/import-wallet',
        '/setup/pin/new',
        '/setup/pin/confirm',
        '/setup/biometric',
        '/setup/wallet-import-loading',
      ]) {
        expectRow(path, {
          _State.unknown: '/splash',
          _State.noWallet: null,
          _State.lockedCold: '/splash',
          _State.lockedOverlay: '/splash',
          _State.authenticated: '/splash',
        });
      }
    });

    test('a PIN change opens the PIN screens for an authenticated user', () {
      for (final path in ['/setup/pin/new', '/setup/pin/confirm']) {
        expectRow(path, pinChangeAuthorized: true, {
          _State.unknown: '/splash',
          _State.noWallet: null,
          _State.lockedCold: '/splash',
          _State.lockedOverlay: '/splash',
          _State.authenticated: null,
        });
      }
      expectRow('/setup/first-access', pinChangeAuthorized: true, {
        _State.authenticated: '/splash',
      });
    });

    test('the end of onboarding opens its last two steps', () {
      for (final path in ['/setup/biometric', '/setup/wallet-import-loading']) {
        expectRow(path, finishingOnboarding: true, {
          _State.authenticated: null,
        });
      }
      expectRow('/setup/pin/new', finishingOnboarding: true, {
        _State.authenticated: '/splash',
      });
      expectRow('/setup/import-wallet', finishingOnboarding: true, {
        _State.authenticated: '/splash',
      });
    });

    test('the choice about the wallet of an earlier installation opens '
        'only before the PIN, while it is pending', () {
      for (final path in [
        '/setup/previous-wallet',
        '/setup/previous-wallet/removing',
      ]) {
        expectRow(path, previousWalletPending: true, {
          _State.unknown: '/splash',
          _State.noWallet: '/splash',
          _State.lockedCold: null,
          _State.lockedOverlay: '/splash',
          _State.authenticated: '/splash',
        });
        expectRow(path, {for (final state in _State.values) state: '/splash'});
        expect(
          guardRedirect(
            path,
            _access(
              _State.lockedCold,
              previousWalletPending: true,
              merchantMode: true,
            ),
          ),
          '/merchant/exit',
        );
      }
      // The pending choice opens nothing else.
      for (final path in ['/home', '/settings/delete-wallet/deleting']) {
        expectRow(path, previousWalletPending: true, {
          _State.lockedCold: '/splash',
        });
      }
    });

    test('the wallet needs the PIN of this process', () {
      for (final path in [
        '/home',
        '/settings',
        '/settings/delete-wallet/deleting',
        '/settings/view-mnemonic',
        '/send-asset',
      ]) {
        expectRow(path, {
          _State.unknown: '/splash',
          _State.noWallet: '/splash',
          _State.lockedCold: '/splash',
          _State.lockedOverlay: null,
          _State.authenticated: null,
        });
      }
    });

    test('developer tools need a debug build and the PIN', () {
      expectRow('/dev/swap-simulator', {
        _State.unknown: '/splash',
        _State.noWallet: '/splash',
        _State.lockedCold: '/splash',
        _State.lockedOverlay: null,
        _State.authenticated: null,
      });
      expect(
        guardRedirect(
          '/dev/swap-simulator',
          _access(_State.authenticated, debugBuild: false),
        ),
        '/splash',
      );
    });

    test('merchant screens open in merchant mode, or with the PIN', () {
      for (final path in ['/merchant', '/merchant/exit', '/pix/payment/x']) {
        expectRow(path, {
          _State.unknown: '/splash',
          _State.noWallet: '/splash',
          _State.lockedCold: '/splash',
          _State.lockedOverlay: null,
          _State.authenticated: null,
        });
        for (final state in _State.values) {
          expect(
            guardRedirect(path, _access(state, merchantMode: true)),
            isNull,
            reason: '$path in merchant mode, $state',
          );
        }
      }
    });

    test('merchant mode keeps everything else behind the exit screen', () {
      for (final path in [
        '/home',
        '/settings',
        '/send-asset',
        '/dev/raw-tx-dump',
        '/setup/first-access',
      ]) {
        for (final state in [
          _State.lockedCold,
          _State.lockedOverlay,
          _State.authenticated,
        ]) {
          expect(
            guardRedirect(path, _access(state, merchantMode: true)),
            '/merchant/exit',
            reason: '$path in merchant mode, $state',
          );
        }
      }
    });

    test('the query string does not change the decision', () {
      expect(
        guardRedirect('/home?tab=2', _access(_State.lockedCold)),
        '/splash',
      );
      expect(
        guardRedirect('/level-upgrade?oldLevel=1', _access(_State.unknown)),
        '/splash',
      );
    });
  });
}
