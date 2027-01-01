import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/shared/widgets/motion/fade_slide_in.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:mooze_mobile/themes/visual_effects.dart';

void main() {
  Widget app(Widget child, {required bool light, bool dark = true}) =>
      VisualEffects(
        light: light,
        child: Builder(
          builder: (context) => MaterialApp(
            theme: dark
                ? AppTheme.darkTheme(context)
                : AppTheme.lightTheme(context),
            home: Scaffold(body: Center(child: child)),
          ),
        ),
      );

  Finder glass() => find.byType(LiquidGlass);

  List<BoxShadow>? shadowsOf(WidgetTester tester) {
    final box = tester.widget<DecoratedBox>(
      find.descendant(of: glass(), matching: find.byType(DecoratedBox)).first,
    );
    return (box.decoration as BoxDecoration).boxShadow;
  }

  bool blurs(WidgetTester tester) => tester
      .widgetList<BackdropFilter>(find.byType(BackdropFilter))
      .any((filter) => filter.enabled);

  Paint? paintOf(List<dynamic> arguments) =>
      arguments.whereType<Paint>().firstOrNull;

  /// The shine inside the edge of the glass.
  bool isBlurredStroke(Symbol method, List<dynamic> arguments) {
    final paint = paintOf(arguments);
    return paint?.style == PaintingStyle.stroke && paint?.maskFilter != null;
  }

  bool isSharp(Symbol method, List<dynamic> arguments) =>
      paintOf(arguments)?.maskFilter == null;

  const bar = LiquidGlass(
    tintOpacity: LiquidGlass.barTintOpacity,
    blurSigma: LiquidGlass.barBlurSigma,
    child: SizedBox(width: 200, height: 60),
  );
  const card = GlassPanel(child: SizedBox(width: 200, height: 60));

  for (final dark in [true, false]) {
    group(dark ? 'dark' : 'light page', () {
      testWidgets('every effect: the bar blurs, the card shines', (
        tester,
      ) async {
        await tester.pumpWidget(app(bar, light: false, dark: dark));
        expect(blurs(tester), isTrue);
        expect(shadowsOf(tester), isNotEmpty);

        await tester.pumpWidget(app(card, light: false, dark: dark));
        expect(glass(), paints..something(isBlurredStroke));
      });

      testWidgets('light effects: nothing is blurred', (tester) async {
        for (final child in [bar, card]) {
          await tester.pumpWidget(app(child, light: true, dark: dark));
          expect(blurs(tester), isFalse);
          expect(shadowsOf(tester) ?? [], isEmpty);
          expect(glass(), paints..everything(isSharp));
        }
      });

      testWidgets('light effects: the bar hides what passes under it', (
        tester,
      ) async {
        /// The colors of the glass in the middle, over [behind].
        Future<List<int>> over(Color behind, Widget glass) async {
          final key = GlobalKey();
          await tester.pumpWidget(
            app(
              RepaintBoundary(
                key: key,
                child: ColoredBox(color: behind, child: glass),
              ),
              light: true,
              dark: dark,
            ),
          );
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final pixels = (await tester.runAsync(() async {
            final image = await boundary.toImage();
            final bytes = await image.toByteData();
            image.dispose();
            return bytes!;
          }))!;
          final middle = (30 * 200 + 100) * 4;
          return [for (var i = 0; i < 4; i++) pixels.getUint8(middle + i)];
        }

        expect(
          await over(const Color(0xFFFF0000), bar),
          await over(const Color(0xFF0000FF), bar),
        );
        // A card lets the backdrop through, as it always did.
        expect(
          await over(const Color(0xFFFF0000), card),
          isNot(await over(const Color(0xFF0000FF), card)),
        );
      });
    });
  }

  testWidgets('light effects: shadows given by the caller go too', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        const LiquidGlass(
          shadows: [BoxShadow(blurRadius: 6)],
          child: SizedBox(width: 40, height: 40),
        ),
        light: true,
      ),
    );
    expect(shadowsOf(tester) ?? [], isEmpty);
  });

  testWidgets('a section fades in with every effect, and is there at once '
      'with the light ones', (tester) async {
    Widget section() => const FadeSlideIn(
      animation: AlwaysStoppedAnimation(0),
      child: Text('section'),
    );
    double opacity(WidgetTester tester) => tester
        .widget<FadeTransition>(
          find.descendant(
            of: find.byType(FadeSlideIn),
            matching: find.byType(FadeTransition),
          ),
        )
        .opacity
        .value;

    await tester.pumpWidget(app(section(), light: false));
    expect(opacity(tester), 0);

    await tester.pumpWidget(app(section(), light: true));
    expect(opacity(tester), 1);
  });

  testWidgets(
    'the app turns the light effects on while the user types, and the text '
    'stays',
    (tester) async {
      Widget form() => const FadeSlideIn(
        animation: kAlwaysCompleteAnimation,
        child: LiquidGlass(child: SizedBox(width: 300, child: TextField())),
      );
      await tester.pumpWidget(app(form(), light: false));
      await tester.enterText(find.byType(TextField), '0,005');

      await tester.pumpWidget(app(form(), light: true));
      await tester.pumpAndSettle();
      expect(find.text('0,005'), findsOneWidget);
      expect(tester.testTextInput.hasAnyClients, isTrue);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  group('page transition', () {
    Future<void> push(WidgetTester tester, {required bool light}) async {
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const Text('next')),
              ),
              child: const Text('open'),
            ),
          ),
          light: light,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    Iterable<double> fades(WidgetTester tester) => tester
        .widgetList<FadeTransition>(
          find.ancestor(
            of: find.text('next'),
            matching: find.byType(FadeTransition),
          ),
        )
        .map((fade) => fade.opacity.value);

    testWidgets(
      'on Android, light effects slide the page with no fade',
      (tester) async {
        await push(tester, light: false);
        expect(fades(tester).any((opacity) => opacity < 1), isTrue);
        await tester.pumpWidget(const SizedBox());

        await push(tester, light: true);
        expect(fades(tester), everyElement(1));
        final moving = tester.getTopLeft(find.text('next')).dx;
        expect(moving, greaterThan(0));

        await tester.pumpAndSettle();
        expect(tester.getTopLeft(find.text('next')).dx, 0);

        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pumpAndSettle();
        expect(find.text('next'), findsNothing);
        expect(find.text('open'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'on iOS, the page keeps the slide of the system and its back gesture',
      (tester) async {
        await push(tester, light: true);
        expect(
          Theme.of(
            tester.element(find.text('next')),
          ).pageTransitionsTheme.builders[defaultTargetPlatform],
          isA<CupertinoPageTransitionsBuilder>(),
        );
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  });
}
