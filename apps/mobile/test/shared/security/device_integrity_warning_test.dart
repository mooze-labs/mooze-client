import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/status_banner.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';
import 'package:mooze_mobile/shared/security/device_integrity_warning.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/device_check_fakes.dart';

void main() {
  late SharedPreferences preferences;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  /// A launch of the app with the banner under a stand-in for the home
  /// header, after the device check of a release build answered [rooted]
  /// and [realDevice]. Launches share the preferences of the device.
  Future<void> launch(
    WidgetTester tester, {
    bool rooted = false,
    bool realDevice = true,
    Object? error,
    Locale locale = const Locale('pt'),
  }) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // A new scope is a new launch: the check runs again.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          deviceCheckOverride(
            fakeDeviceCheck(
              rooted: rooted,
              realDevice: realDevice,
              error: error,
            ),
          ),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Text('header'), DeviceIntegrityBanner()],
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
    await launch(tester);

    expect(find.byType(StatusBanner), findsNothing);
    expect(find.text(t.device_integrity_title), findsNothing);
  });

  testWidgets('a check that fails shows nothing', (tester) async {
    await launch(tester, error: StateError('no plugin'));

    expect(find.byType(StatusBanner), findsNothing);
  });

  testWidgets('a rooted or jailbroken device shows the reason, and that Pix '
      'is closed', (tester) async {
    await launch(tester, rooted: true);

    expect(find.byType(StatusBanner), findsOneWidget);
    expect(find.text(t.device_integrity_title), findsOneWidget);
    expect(
      find.text(
        '${t.device_integrity_rooted} ${t.device_integrity_pix_unavailable}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('an emulator shows its reason, and that Pix is closed', (
    tester,
  ) async {
    await launch(tester, realDevice: false);

    expect(
      find.text(
        '${t.device_integrity_emulator} ${t.device_integrity_pix_unavailable}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a tap opens the sheet with every reason, that Pix is closed, '
      'the risk and the limits of the check; continue puts the notice '
      'away', (tester) async {
    await launch(tester, rooted: true, realDevice: false);

    await tester.tap(find.text(t.device_integrity_title));
    await tester.pumpAndSettle();

    final sheet = find.byType(DeviceIntegritySheet);
    Finder inSheet(Finder f) => find.descendant(of: sheet, matching: f);
    expect(sheet, findsOneWidget);
    expect(inSheet(find.text(t.device_integrity_rooted)), findsOneWidget);
    expect(inSheet(find.text(t.device_integrity_emulator)), findsOneWidget);
    expect(
      inSheet(find.text(t.device_integrity_pix_unavailable)),
      findsOneWidget,
    );
    expect(inSheet(find.text(t.device_integrity_body)), findsOneWidget);
    expect(inSheet(find.text(t.device_integrity_advisory)), findsOneWidget);

    await tester.tap(inSheet(find.text(t.common_continue)));
    await tester.pumpAndSettle();

    expect(sheet, findsNothing);
    expect(find.byType(StatusBanner), findsNothing);

    await launch(tester, rooted: true, realDevice: false);
    expect(find.byType(StatusBanner), findsNothing);
  });

  testWidgets('the close button of the sheet keeps the notice', (tester) async {
    await launch(tester, rooted: true);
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

  testWidgets('the notice shows on the next launch until the user puts it '
      'away', (tester) async {
    await launch(tester, rooted: true);
    await launch(tester, rooted: true);

    expect(find.byType(StatusBanner), findsOneWidget);
  });

  testWidgets('the close button of the banner puts the notice away for good '
      'on this install', (tester) async {
    await launch(tester, rooted: true);

    await tester.tap(find.byTooltip(t.common_close));
    await tester.pumpAndSettle();

    expect(find.byType(StatusBanner), findsNothing);
    expect(
      preferences.getBool(DeviceIntegrityNoticeDismissed.preferenceKey),
      isTrue,
    );

    await launch(tester, realDevice: false);
    expect(find.byType(StatusBanner), findsNothing);
  });

  for (final language in ['en', 'es']) {
    testWidgets('$language: the notice and its reason are translated', (
      tester,
    ) async {
      final tl = lookupAppLocalizations(Locale(language));
      await launch(tester, rooted: true, locale: Locale(language));

      expect(find.text(tl.device_integrity_title), findsOneWidget);
      expect(
        find.text(
          '${tl.device_integrity_rooted} '
          '${tl.device_integrity_pix_unavailable}',
        ),
        findsOneWidget,
      );
      expect(tl.device_integrity_rooted, isNot(t.device_integrity_rooted));
      expect(
        tl.device_integrity_pix_unavailable,
        isNot(t.device_integrity_pix_unavailable),
      );
    });
  }
}
