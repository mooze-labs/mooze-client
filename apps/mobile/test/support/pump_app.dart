import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/buttons/slide_to_confirm_button.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_clock.dart';
import 'fake_wallet.dart';

/// The routes a test app opened that only record their opening.
class StubRoutes {
  final List<String> locations = [];
  final List<Object?> extras = [];

  String? get last => locations.isEmpty ? null : locations.last;

  /// A route at [path] that records that it opened and shows its path.
  GoRoute route(String path) => GoRoute(
    path: path,
    builder: (_, state) {
      locations.add(state.uri.toString());
      extras.add(state.extra);
      return Scaffold(body: Text('stub $path'));
    },
  );
}

/// An app pumped by [pumpApp].
class TestApp {
  TestApp._(this.container, this.router, this.stubs, this.clock, this.wallet);

  final ProviderContainer container;
  final GoRouter router;

  /// The stub routes the app opened.
  final StubRoutes stubs;

  /// The clock of the providers, the wallet's when there is one.
  final FakeClock clock;

  final FakeWallet? wallet;

  T read<T>(ProviderListenable<T> provider) => container.read(provider);

  /// Pumps [frames] frames of [step], enough for a route transition and
  /// the async work the screens start.
  Future<void> settle(
    WidgetTester tester, {
    int frames = 10,
    Duration step = const Duration(milliseconds: 100),
  }) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(step);
    }
  }

  /// Unmounts the app and disposes its providers, which own the timers of
  /// the screens, then lets the last timers run out.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await wallet?.dispose();
    await tester.pump(const Duration(minutes: 10));
  }
}

/// Pumps the app of a widget test: the dark theme, Portuguese texts, a
/// phone-sized view, preferences in memory and a router.
///
/// [home] is the screen at `/`; [routes] are the app's other routes;
/// [stubs] are paths that only record that they opened. A [wallet] brings
/// its providers and clock; without one, the providers get [clock], or a new
/// [FakeClock]. Pass the same clock to a second app to restart on it.
/// [before] runs on the container before the first frame, to set the state
/// a screen reads as it builds. [around] wraps the app, as `main.dart`
/// wraps it in its listeners; [navigatorKey] is the router's.
Future<TestApp> pumpApp(
  WidgetTester tester, {
  Widget? home,
  List<RouteBase> routes = const [],
  String initialLocation = '/',
  List<String> stubs = const [],
  FakeWallet? wallet,
  FakeClock? clock,
  List<Override> overrides = const [],
  Map<String, Object> preferences = const {},
  Size size = const Size(390, 844),
  Locale locale = const Locale('pt'),
  void Function(ProviderContainer container)? before,
  GlobalKey<NavigatorState>? navigatorKey,
  Widget Function(Widget app)? around,
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues(preferences);
  final prefs = await SharedPreferences.getInstance();
  final time = wallet?.clock ?? clock ?? FakeClock();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      if (wallet != null)
        ...wallet.overrides
      else
        v2.clockProvider.overrideWithValue(time),
      ...overrides,
    ],
  );
  before?.call(container);

  final stubRoutes = StubRoutes();
  final router = GoRouter(
    navigatorKey: navigatorKey,
    initialLocation: initialLocation,
    routes: [
      if (home != null) GoRoute(path: '/', builder: (_, _) => home),
      ...routes,
      for (final path in stubs) stubRoutes.route(path),
    ],
  );
  addTearDown(router.dispose);

  final app = MaterialApp.router(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) =>
        Theme(data: AppTheme.darkTheme(context), child: child!),
    routerConfig: router,
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: around?.call(app) ?? app,
    ),
  );
  await tester.pump();
  return TestApp._(container, router, stubRoutes, time, wallet);
}

/// The thumb of the [SlideToConfirmButton] on screen.
final Finder slideThumb = find.descendant(
  of: find.byType(SlideToConfirmButton),
  matching: find.byWidgetPredicate(
    (widget) => widget is GestureDetector && widget.onHorizontalDragEnd != null,
  ),
);

/// Drags the slide-to-confirm thumb to the end of its track, as a user
/// confirms a send, a swap or a peg.
Future<void> slideToConfirm(WidgetTester tester) async {
  await tester.drag(slideThumb, const Offset(800, 0));
  await tester.pump();
}
