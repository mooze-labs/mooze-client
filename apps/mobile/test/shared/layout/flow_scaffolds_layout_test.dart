import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_screen_scaffold.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/expanding_glass_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

/// The page shells of the send, receive, Pix and merchant flows, and the
/// expanding sheet of the market: a phone keeps its width, a tablet keeps
/// a form at the width of a form, centred.
void main() {
  const content = Key('content');
  const action = Key('action');

  Future<void> pump(WidgetTester tester, Size size, Widget page) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            Theme(data: AppTheme.darkTheme(context), child: child!),
        home: page,
      ),
    );
    // The entrances of the shells fade the content in.
    await tester.pumpAndSettle();
  }

  const block = SizedBox(key: content, width: double.infinity, height: 40);
  const button = SizedBox(key: action, width: double.infinity, height: 48);

  const info = Key('info');
  const infoButton = SizedBox(key: info, width: 48, height: 48);

  final shells = <String, Widget>{
    'PixScreenScaffold': const PixScreenScaffold(
      title: 'Pix',
      bottomAction: button,
      appBarActions: [infoButton],
      children: [block],
    ),
    'SendFlowScaffold': const SendFlowScaffold(
      title: 'Send',
      bottomAction: button,
      appBarActions: [infoButton],
      children: [block],
    ),
  };

  for (final MapEntry(key: name, value: page) in shells.entries) {
    testWidgets('$name: a phone keeps the content between its margins', (
      tester,
    ) async {
      await pump(tester, const Size(390, 844), page);

      expect(tester.getRect(find.byKey(content)).width, 350);
      expect(tester.getRect(find.byKey(action)).width, 350);
    });

    testWidgets('$name: a tablet keeps the form at the width of a form', (
      tester,
    ) async {
      await pump(tester, const Size(1024, 768), page);

      final rect = tester.getRect(find.byKey(content));
      expect(rect.width, AdaptiveLayout.formWidth);
      expect(rect.center.dx, 512);
      expect(
        tester.getRect(find.byKey(action)).width,
        AdaptiveLayout.formWidth,
      );
      // The actions of the app bar end where the form ends, less the margin
      // a phone keeps between them and the edge.
      const side = (1024 - AdaptiveLayout.formWidth) / 2;
      expect(
        tester.getRect(find.byKey(info)).right,
        1024 - (side - AdaptiveLayout.phoneGutter),
      );
    });

    testWidgets('$name: a phone keeps its actions at the edge', (tester) async {
      await pump(tester, const Size(390, 844), page);

      expect(tester.getRect(find.byKey(info)).right, 390);
    });
  }

  group('SendFlowScaffold: the safe area', () {
    const height = 844.0;
    const statusBar = 47.0;
    const homeIndicator = 34.0;
    const noAction = SendFlowScaffold(title: 'Send', children: [block]);
    const withAction = SendFlowScaffold(
      title: 'Send',
      bottomAction: button,
      children: [block],
    );
    final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
    final android = TargetPlatformVariant.only(TargetPlatform.android);

    /// A phone with a status bar on top and a home indicator at the bottom.
    Future<void> pumpPhone(WidgetTester tester, Widget page) async {
      const insets = FakeViewPadding(top: statusBar, bottom: homeIndicator);
      tester.view.padding = insets;
      tester.view.viewPadding = insets;
      await pump(tester, const Size(390, height), page);
    }

    final scroll = find.byType(SingleChildScrollView);

    /// The room the scroll view leaves after its last content.
    double scrollEnd(WidgetTester tester) => tester
        .widget<SingleChildScrollView>(scroll)
        .padding!
        .resolve(TextDirection.ltr)
        .bottom;

    testWidgets('on iOS, the content runs to the bottom edge and its end '
        'scrolls above the home indicator', (tester) async {
      await pumpPhone(tester, noAction);

      expect(tester.getRect(scroll).bottom, height);
      expect(scrollEnd(tester), 32 + homeIndicator);
      // The top still keeps off the status bar.
      expect(tester.getRect(scroll).top, greaterThanOrEqualTo(statusBar));
    }, variant: ios);

    testWidgets('on iOS, the pinned action stays clear of the home '
        'indicator', (tester) async {
      await pumpPhone(tester, withAction);

      expect(
        tester.getRect(find.byKey(action)).bottom,
        height - homeIndicator - 12,
      );
      expect(scrollEnd(tester), 16);
    }, variant: ios);

    testWidgets('on Android, the content keeps off the bottom system bar', (
      tester,
    ) async {
      await pumpPhone(tester, noAction);

      expect(tester.getRect(scroll).bottom, height - homeIndicator);
      expect(scrollEnd(tester), 32);
      expect(tester.getRect(scroll).top, greaterThanOrEqualTo(statusBar));
    }, variant: android);

    testWidgets('on Android, the pinned action sits above the bottom system '
        'bar', (tester) async {
      await pumpPhone(tester, withAction);

      expect(
        tester.getRect(find.byKey(action)).bottom,
        height - homeIndicator - 12,
      );
    }, variant: android);
  });

  testWidgets('SendStatusScaffold: a tablet keeps the action at the width '
      'of a form', (tester) async {
    await pump(
      tester,
      const Size(1024, 768),
      const SendStatusScaffold(status: Text('Done'), bottomAction: button),
    );

    final rect = tester.getRect(find.byKey(action));
    expect(rect.width, AdaptiveLayout.formWidth);
    expect(rect.center.dx, 512);
  });

  testWidgets('SendStatusScaffold: a phone keeps the action between its '
      'margins', (tester) async {
    await pump(
      tester,
      const Size(390, 844),
      const SendStatusScaffold(status: Text('Done'), bottomAction: button),
    );

    expect(tester.getRect(find.byKey(action)).width, 350);
  });

  group('expanding glass sheet', () {
    Future<Rect> openSheet(WidgetTester tester, Size size) async {
      await pump(
        tester,
        size,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showExpandingGlassSheet<void>(
                context,
                builder: (_) => const SizedBox(key: content, height: 300),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return tester.getRect(find.byKey(content));
    }

    testWidgets('on a phone it floats at the side margins', (tester) async {
      final rect = await openSheet(tester, const Size(390, 844));

      expect(rect.width, 390 - GlassSheet.sideMargin * 2);
      expect(rect.left, GlassSheet.sideMargin);
    });

    testWidgets('on a tablet it keeps the width of the other sheets, '
        'centred', (tester) async {
      final rect = await openSheet(tester, const Size(1376, 1032));

      expect(rect.width, AdaptiveLayout.sheetWidth);
      expect(rect.center.dx, 688);
    });
  });
}
