// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/main_settings_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// The menu tab lists its sections in one column on a phone and a narrow
/// tablet, and in two columns on a wide tablet.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  Future<void> open(WidgetTester tester, Size size) async {
    PackageInfo.setMockInitialValues(
      appName: 'Mooze',
      packageName: 'app.mooze',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [isUsingCacheProvider.overrideWithValue(false)],
        child: MaterialApp(
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: const MainSettingsScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  Rect sectionOf(WidgetTester tester, String title) =>
      tester.getRect(find.text(title.toUpperCase()).first);

  testWidgets('on a phone the external links come below the merchant', (
    tester,
  ) async {
    // A large phone: the test font is wider than the app's, and the rows of
    // a smaller one overflow with it.
    await open(tester, const Size(560, 2000));

    final merchant = sectionOf(tester, t.main_settings_section_merchant);
    final links = sectionOf(tester, t.main_settings_section_external_links);
    expect(links.top, greaterThan(merchant.bottom));
    expect(links.left, merchant.left);
  });

  testWidgets('on a wide tablet the external links open a second column', (
    tester,
  ) async {
    await open(tester, const Size(1376, 1032));

    final merchant = sectionOf(tester, t.main_settings_section_merchant);
    final links = sectionOf(tester, t.main_settings_section_external_links);
    expect(links.left, greaterThan(merchant.right));
    expect(links.top, merchant.top);
  });
}
