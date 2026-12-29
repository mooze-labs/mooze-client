import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/app_auth_state.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/features/splash/presentation/splash_look.dart';
import 'package:mooze_mobile/features/splash/presentation/splash_screen.dart';
import 'package:mooze_mobile/shared/key_management/providers/has_pin_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/mnemonic_provider.dart';
import 'package:mooze_mobile/themes/generated/app_palette.dart';

import '../../support/memory_key_store.dart';
import '../../support/pump_app.dart';

const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

void main() {
  /// The splash, under the dark theme of the app. [mnemonic] null keeps
  /// the wallet read waiting, so the splash stays.
  Future<TestApp> launch(WidgetTester tester, {String? mnemonic}) => pumpApp(
    tester,
    routes: [GoRoute(path: '/splash', builder: (_, _) => const SplashScreen())],
    initialLocation: '/splash',
    stubs: const ['/setup/pin/verify'],
    preferences: {PreviousInstall.installIdKey: 'install-1'},
    overrides: [
      mnemonicProvider.overrideWith(
        (_) => mnemonic == null
            ? Completer<Option<String>>().future
            : Future.value(Option.of(mnemonic)),
      ),
      hasPinProvider.overrideWith((_) async => true),
      keyStoreProvider.overrideWithValue(
        MemoryKeyStore({if (mnemonic != null) 'mnemonic_mainWallet': mnemonic}),
      ),
      appAuthStateProvider.overrideWithValue(AppAuthState()),
    ],
  );

  for (final (brightness, background, logo) in [
    (Brightness.light, AppPaletteLight.surfaceDim, AppPaletteLight.primary),
    (Brightness.dark, AppPaletteDark.surfaceDim, AppPaletteDark.onPrimary),
  ]) {
    testWidgets('a system in ${brightness.name} mode gets the launch screen '
        'of that mode, whatever the theme of the app', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      final app = await launch(tester);

      expect(
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        background,
      );
      expect(
        tester.widget<SplashLogoMark>(find.byType(SplashLogoMark)).color,
        logo,
      );
      expect(tester.getSize(find.byType(SplashLogoMark)), SplashLook.logoSize);
      await app.close(tester);
    });
  }

  testWidgets('a wallet goes on to its PIN without waiting for an animation', (
    tester,
  ) async {
    final app = await launch(tester, mnemonic: _phrase);

    await app.settle(tester, frames: 5, step: Duration.zero);

    expect(app.stubs.locations, ['/setup/pin/verify']);
    await app.close(tester);
  });

  group('the logo sits in the middle of the display', () {
    const marker = Key('logo');

    /// The center of the logo in a view of 390 x 800 on a display [display]
    /// high, the status bar [statusBar] high.
    Future<Offset> centerOf(
      WidgetTester tester, {
      required double display,
      double statusBar = 24,
    }) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(390, 800) * 3
        ..viewPadding = FakeViewPadding(top: statusBar * 3)
        ..display.size = Size(390, display) * 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: SplashDisplayCenter(
            child: SizedBox(key: marker, width: 10, height: 10),
          ),
        ),
      );
      return tester.getCenter(find.byKey(marker));
    }

    testWidgets('a view as tall as the display centers it', (tester) async {
      expect(await centerOf(tester, display: 800), const Offset(195, 400));
    });

    testWidgets('a view that stops above the navigation bar moves it down '
        'by half the bar, to the middle of the display', (tester) async {
      expect(await centerOf(tester, display: 848), const Offset(195, 424));
    });

    testWidgets('a gap taller than a bar, as in split screen, is no bar', (
      tester,
    ) async {
      expect(await centerOf(tester, display: 1700), const Offset(195, 400));
    });

    testWidgets('a view below the status bar is not moved', (tester) async {
      expect(
        await centerOf(tester, display: 848, statusBar: 0),
        const Offset(195, 400),
      );
    });
  });

  testWidgets('the logo decoded before the first frame is drawn in it', (
    tester,
  ) async {
    await tester.runAsync(SplashArt.preload);
    expect(SplashArt.logo, isNotNull);

    await tester.pumpWidget(
      const Center(child: SplashLogoMark(color: AppPaletteLight.primary)),
    );

    expect(find.byType(SvgPicture), findsNothing);
    expect(
      find.descendant(
        of: find.byType(SplashLogoMark),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(SplashLogoMark)), SplashLook.logoSize);
  });
}
