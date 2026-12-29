import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/splash/presentation/splash_look.dart';

void main() {
  tearDown(() => SplashArt.debugSetRibbonsShownNatively(false));

  /// The ribbons on a phone, decoded first. [reducedMotion] asks the system
  /// for no animation.
  Future<void> pumpRibbons(
    WidgetTester tester, {
    bool reducedMotion = false,
  }) async {
    await tester.runAsync(SplashArt.preload);
    expect(SplashArt.ribbons, isNotNull);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: const Size(390, 844),
          disableAnimations: reducedMotion,
        ),
        child: const SplashRibbons(),
      ),
    );
  }

  double opacity(WidgetTester tester) => tester
      .widget<Opacity>(
        find.descendant(
          of: find.byType(SplashRibbons),
          matching: find.byType(Opacity),
        ),
      )
      .opacity;

  testWidgets('where the native launch screen showed them, the ribbons are '
      'there from the first frame', (tester) async {
    SplashArt.debugSetRibbonsShownNatively(true);

    await pumpRibbons(tester);

    expect(opacity(tester), 1);
  });

  testWidgets('where it had none, on Android 12+, they fade in once', (
    tester,
  ) async {
    SplashArt.debugSetRibbonsShownNatively(false);

    await pumpRibbons(tester);
    expect(opacity(tester), 0);

    await tester.pump(const Duration(milliseconds: 200));
    expect(opacity(tester), allOf(greaterThan(0), lessThan(1)));

    await tester.pump(const Duration(milliseconds: 200));
    expect(opacity(tester), 1);

    // A splash opened again keeps them: they fade in once.
    await tester.pumpWidget(const SizedBox());
    await pumpRibbons(tester);
    expect(opacity(tester), 1);
  });

  testWidgets('with reduced motion they show at once', (tester) async {
    SplashArt.debugSetRibbonsShownNatively(false);

    await pumpRibbons(tester, reducedMotion: true);

    expect(opacity(tester), 1);
  });

  test('they fill the display where the launch background of older Android '
      'stretched them, and cover it elsewhere', () {
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      SplashArt.debugSetRibbonsShownNatively(true);
      expect(SplashArt.ribbonsFit, BoxFit.fill);

      SplashArt.debugSetRibbonsShownNatively(false);
      expect(SplashArt.ribbonsFit, BoxFit.cover);

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      SplashArt.debugSetRibbonsShownNatively(true);
      expect(SplashArt.ribbonsFit, BoxFit.cover);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
