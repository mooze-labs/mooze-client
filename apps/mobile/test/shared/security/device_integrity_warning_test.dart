import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/status_banner.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';
import 'package:mooze_mobile/shared/security/device_integrity_warning.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

import '../../infra/core/core_test_fixtures.dart';

void main() {
  /// The banner under a stand-in for the home header, after the device
  /// check of a release build answered [rooted], [realDevice] and
  /// [externalStorage]. A press on "Pix" stands for the flows the old
  /// check blocked.
  Future<void> pump(
    WidgetTester tester, {
    bool rooted = false,
    bool realDevice = true,
    bool externalStorage = false,
    Locale locale = const Locale('pt'),
    VoidCallback? onPix,
  }) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceIntegrityCheckProvider.overrideWithValue(
            DeviceIntegrityCheck(
              logger: MemoryLogger(),
              releaseMode: true,
              probe: DeviceIntegrityProbe(
                isRooted: () async => rooted,
                isRealDevice: () async => realDevice,
                isOnExternalStorage: () async => externalStorage,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('header'),
                  const DeviceIntegrityBanner(),
                  TextButton(onPressed: onPix, child: const Text('Pix')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final t = lookupAppLocalizations(const Locale('pt'));

  testWidgets('a clean device shows nothing', (tester) async {
    await pump(tester);

    expect(find.byType(StatusBanner), findsNothing);
    expect(find.text(t.device_integrity_title), findsNothing);
  });

  testWidgets('a rooted or jailbroken device shows the warning with the '
      'reason, and the flows stay open', (tester) async {
    var pix = 0;
    await pump(tester, rooted: true, onPix: () => pix++);

    expect(find.byType(StatusBanner), findsOneWidget);
    expect(find.text(t.device_integrity_title), findsOneWidget);
    expect(find.text(t.device_integrity_rooted), findsOneWidget);

    await tester.tap(find.text('Pix'));
    expect(pix, 1);
  });

  testWidgets('an emulator shows the warning with its reason', (tester) async {
    await pump(tester, realDevice: false);

    expect(find.text(t.device_integrity_emulator), findsOneWidget);
    expect(find.text(t.device_integrity_rooted), findsNothing);
  });

  testWidgets('the app on external storage shows the warning with its '
      'reason', (tester) async {
    await pump(tester, externalStorage: true);

    expect(find.text(t.device_integrity_external_storage), findsOneWidget);
  });

  testWidgets('a tap opens the sheet with every reason, the risk and that '
      'the check is only a warning; continue puts the warning away', (
    tester,
  ) async {
    await pump(tester, rooted: true, realDevice: false);

    await tester.tap(find.text(t.device_integrity_title));
    await tester.pumpAndSettle();

    final sheet = find.byType(DeviceIntegritySheet);
    Finder inSheet(Finder f) => find.descendant(of: sheet, matching: f);
    expect(sheet, findsOneWidget);
    expect(inSheet(find.text(t.device_integrity_rooted)), findsOneWidget);
    expect(inSheet(find.text(t.device_integrity_emulator)), findsOneWidget);
    expect(inSheet(find.text(t.device_integrity_body)), findsOneWidget);
    expect(inSheet(find.text(t.device_integrity_advisory)), findsOneWidget);

    await tester.tap(inSheet(find.text(t.common_continue)));
    await tester.pumpAndSettle();

    expect(sheet, findsNothing);
    expect(find.byType(StatusBanner), findsNothing);
  });

  testWidgets('the close button of the sheet keeps the warning', (
    tester,
  ) async {
    await pump(tester, rooted: true);
    await tester.tap(find.text(t.device_integrity_title));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(DeviceIntegritySheet),
        matching: find.byTooltip(t.common_close),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DeviceIntegritySheet), findsNothing);
    expect(find.byType(StatusBanner), findsOneWidget);
  });

  testWidgets('the close button of the banner puts the warning away', (
    tester,
  ) async {
    await pump(tester, rooted: true);

    await tester.tap(find.byTooltip(t.common_close));
    await tester.pumpAndSettle();

    expect(find.byType(StatusBanner), findsNothing);
  });

  for (final language in ['en', 'es']) {
    testWidgets('$language: the warning and its reason are translated', (
      tester,
    ) async {
      final tl = lookupAppLocalizations(Locale(language));
      await pump(tester, rooted: true, locale: Locale(language));

      expect(find.text(tl.device_integrity_title), findsOneWidget);
      expect(find.text(tl.device_integrity_rooted), findsOneWidget);
      expect(tl.device_integrity_rooted, isNot(t.device_integrity_rooted));
    });
  }
}
