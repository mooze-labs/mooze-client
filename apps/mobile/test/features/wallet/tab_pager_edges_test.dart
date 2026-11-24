import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/features/pix/receive_pix/data/models/pix_status_event.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/wallet/routes.dart';
import 'package:mooze_mobile/shared/widgets/bottom_nav_bar/custom_bottom_nav_bar.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../shared/fake_core_sync_helpers.dart';
import '../../support/device_check_fakes.dart';
import '../../support/fake_wallet.dart';
import '../../support/pump_app.dart';

/// The deposits of mooze-core, as the shell around the tabs follows them.
class _QuietDeposits extends Fake implements PixRepository {
  @override
  Stream<PixStatusEvent> get statusUpdates => const Stream.empty();
}

/// The pager of the five tabs. The Swap tab has a pager of its own, built
/// below this one.
final _pager = find.byType(PageView).first;

/// What the pager and the lens of the bar went through during a drag.
class _Drag {
  /// Every offset of the pager, from before the drag to the end of its
  /// settling.
  final List<double> pixels = [];

  /// Every position of the lens of the bar, in tabs.
  final List<double> lens = [];

  /// The push past an end that the pager refused, from its overscroll
  /// notifications.
  final List<double> refused = [];

  late double maxPixels;
}

void main() {
  useCoreSyncHelpers();

  late List<double> refused;

  /// Opens the real tabs of the app at [location].
  Future<TestApp> openTabs(WidgetTester tester, String location) async {
    PackageInfo.setMockInitialValues(
      appName: 'Mooze',
      packageName: 'app.mooze',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    refused = [];
    final wallet = await FakeWallet.connect();
    final app = await pumpApp(
      tester,
      routes: buildWalletRoutes(devRoutesEnabled: false),
      initialLocation: location,
      wallet: wallet,
      // The test font is wider than the app's: the rows of the menu need
      // more room than a phone gives them.
      size: const Size(600, 844),
      overrides: [
        deviceCheckOverride(fakeDeviceCheck()),
        pixRepositoryProvider.overrideWithValue(_QuietDeposits()),
        v2.syncStateProvider.overrideWith((ref) => const Stream.empty()),
      ],
      around: (app) => NotificationListener<OverscrollNotification>(
        onNotification: (notification) {
          if (notification.depth == 0 &&
              notification.metrics.axis == Axis.horizontal) {
            refused.add(notification.overscroll);
          }
          return false;
        },
        child: app,
      ),
    );
    await app.settle(tester);
    return app;
  }

  /// Drags the pager by [dx] in small steps, holds still so the release
  /// carries no speed, lets go and waits for the pager to settle.
  Future<_Drag> dragPager(WidgetTester tester, TestApp app, double dx) async {
    final controller = tester.widget<PageView>(_pager).controller!;
    final lens = tester
        .widget<CustomBottomNavBar>(find.byType(CustomBottomNavBar))
        .pagePosition!;
    final record = _Drag()
      ..pixels.add(controller.position.pixels)
      ..lens.add(lens.value)
      ..maxPixels = controller.position.maxScrollExtent;
    void onPager() => record.pixels.add(controller.position.pixels);
    void onLens() => record.lens.add(lens.value);
    controller.addListener(onPager);
    lens.addListener(onLens);
    refused.clear();

    final gesture = await tester.startGesture(tester.getCenter(_pager));
    for (var step = 0; step < 10; step++) {
      await gesture.moveBy(Offset(dx / 10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await app.settle(tester);

    controller.removeListener(onPager);
    lens.removeListener(onLens);
    record.refused.addAll(refused);
    return record;
  }

  double pageOf(WidgetTester tester) =>
      tester.widget<PageView>(_pager).controller!.page!;

  String locationOf(TestApp app) =>
      app.router.routerDelegate.currentConfiguration.uri.path;

  const platforms = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });

  testWidgets(
    'a drag to the right on the first tab leaves the pager on it',
    (tester) async {
      final app = await openTabs(tester, '/home');

      final drag = await dragPager(tester, app, 300);

      expect(drag.pixels, everyElement(greaterThanOrEqualTo(0)));
      expect(drag.lens, everyElement(greaterThanOrEqualTo(0)));
      // The drag did reach the pager, which refused the push past its start.
      expect(drag.refused, isNotEmpty);
      expect(pageOf(tester), 0);
      expect(drag.lens.last, 0);
      expect(locationOf(app), '/home');
      await app.close(tester);
    },
    variant: platforms,
  );

  testWidgets(
    'a drag to the left on the last tab leaves the pager on it',
    (tester) async {
      final app = await openTabs(tester, '/menu');

      final drag = await dragPager(tester, app, -300);

      expect(drag.pixels, everyElement(lessThanOrEqualTo(drag.maxPixels)));
      expect(drag.lens, everyElement(lessThanOrEqualTo(4)));
      // The drag did reach the pager, which refused the push past its end.
      expect(drag.refused, isNotEmpty);
      expect(pageOf(tester), 4);
      expect(drag.lens.last, 4);
      expect(locationOf(app), '/menu');
      await app.close(tester);
    },
    variant: platforms,
  );

  testWidgets(
    'a swipe still moves to the next tab, with the lens under the finger',
    (tester) async {
      final app = await openTabs(tester, '/home');

      final drag = await dragPager(tester, app, -400);

      expect(pageOf(tester), 1);
      expect(locationOf(app), '/asset');
      expect(drag.lens.last, 1);
      // The lens went along with the finger, between the two tabs.
      expect(drag.lens.where((tab) => tab > 0.2 && tab < 0.8), isNotEmpty);
      expect(drag.lens, everyElement(inInclusiveRange(0, 1)));
      await app.close(tester);
    },
    variant: platforms,
  );

  testWidgets('a short drag springs back to the tab it started on', (
    tester,
  ) async {
    final app = await openTabs(tester, '/home');

    final drag = await dragPager(tester, app, -120);

    expect(drag.pixels, contains(greaterThan(0)));
    expect(pageOf(tester), 0);
    expect(drag.lens.last, 0);
    expect(locationOf(app), '/home');
    await app.close(tester);
  }, variant: platforms);

  testWidgets(
    'Android keeps its stretch at the ends, and iOS shows none',
    (tester) async {
      final app = await openTabs(tester, '/home');

      final stretch = find.descendant(
        of: _pager,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is StretchingOverscrollIndicator &&
              axisDirectionToAxis(widget.axisDirection) == Axis.horizontal,
        ),
      );
      final glow = find.descendant(
        of: _pager,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is GlowingOverscrollIndicator &&
              axisDirectionToAxis(widget.axisDirection) == Axis.horizontal,
        ),
      );
      final android = defaultTargetPlatform == TargetPlatform.android;
      expect(stretch, android ? findsOneWidget : findsNothing);
      expect(glow, findsNothing);
      await app.close(tester);
    },
    variant: platforms,
  );
}
