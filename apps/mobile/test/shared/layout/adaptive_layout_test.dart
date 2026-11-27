import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';

/// The adaptive layout of the screens: a phone keeps its layout, a tablet
/// keeps the content at a readable width, and a wide tablet splits a
/// dashboard into two columns.
void main() {
  group('gutterFor', () {
    test('a phone keeps the phone margin', () {
      for (final width in [320.0, 375.0, 393.0, 412.0, 440.0, 599.0]) {
        expect(
          AdaptiveLayout.gutterFor(
            width,
            maxWidth: AdaptiveLayout.singleColumnWidth,
          ),
          20,
          reason: 'width $width',
        );
      }
    });

    test('a wider screen centres the content at the maximum width', () {
      expect(
        AdaptiveLayout.gutterFor(
          800,
          maxWidth: AdaptiveLayout.singleColumnWidth,
        ),
        80,
      );
      expect(
        AdaptiveLayout.gutterFor(1376, maxWidth: AdaptiveLayout.twoColumnWidth),
        168,
      );
    });

    test('a tablet a little narrower than the content keeps a tablet '
        'margin', () {
      expect(
        AdaptiveLayout.gutterFor(1032, maxWidth: AdaptiveLayout.twoColumnWidth),
        AdaptiveLayout.tabletGutter,
      );
      expect(
        AdaptiveLayout.gutterFor(
          600,
          maxWidth: AdaptiveLayout.singleColumnWidth,
        ),
        AdaptiveLayout.tabletGutter,
      );
    });

    test('a custom phone margin stays the floor', () {
      expect(AdaptiveLayout.gutterFor(340, maxWidth: 560, gutter: 16), 16);
    });
  });

  group('columns', () {
    Future<bool> twoColumnsAt(WidgetTester tester, double width) async {
      late bool result;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: Size(width, 900)),
          child: Builder(
            builder: (context) {
              result = AdaptiveLayout.twoColumns(context);
              return const SizedBox();
            },
          ),
        ),
      );
      return result;
    }

    testWidgets('phones and narrow tablets keep one column', (tester) async {
      expect(await twoColumnsAt(tester, 440), isFalse);
      expect(await twoColumnsAt(tester, 800), isFalse);
      expect(await twoColumnsAt(tester, 839), isFalse);
    });

    testWidgets('from the expanded width a dashboard has two columns', (
      tester,
    ) async {
      expect(await twoColumnsAt(tester, 840), isTrue);
      expect(await twoColumnsAt(tester, 1376), isTrue);
    });
  });

  group('AdaptiveWidth', () {
    testWidgets('on a phone its child takes the whole width', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const key = Key('content');

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: AdaptiveWidth(
            maxWidth: AdaptiveLayout.singleColumnWidth,
            child: SizedBox.expand(key: key),
          ),
        ),
      );

      expect(
        tester.getRect(find.byKey(key)),
        const Rect.fromLTWH(0, 0, 390, 844),
      );
    });

    testWidgets('on a tablet its child is centred at the maximum width', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const key = Key('content');

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: AdaptiveWidth(
            maxWidth: AdaptiveLayout.singleColumnWidth,
            child: SizedBox.expand(key: key),
          ),
        ),
      );

      expect(
        tester.getRect(find.byKey(key)),
        const Rect.fromLTWH(192, 0, 640, 768),
      );
    });

    testWidgets('on a tablet a little narrower than the content its child '
        'keeps a tablet margin beside its own', (tester) async {
      tester.view.physicalSize = const Size(700, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const key = Key('content');

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: AdaptiveWidth(
            maxWidth: AdaptiveLayout.twoColumnWidth,
            child: SizedBox.expand(key: key),
          ),
        ),
      );

      const extra = AdaptiveLayout.tabletGutter - AdaptiveLayout.phoneGutter;
      expect(
        tester.getRect(find.byKey(key)),
        const Rect.fromLTWH(extra, 0, 700 - extra * 2, 900),
      );
    });
  });
}
