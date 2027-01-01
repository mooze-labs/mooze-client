import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/settings/domain/entities/visual_effects_setting.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/visual_effects_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/visual_effects_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  Future<ProviderContainer> open(
    WidgetTester tester, {
    Map<String, Object> stored = const {},
  }) async {
    SharedPreferences.setMockInitialValues(stored);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: VisualEffectsHost(
          child: Builder(
            builder: (context) => MaterialApp(
              locale: const Locale('pt'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: AppTheme.darkTheme(context),
              home: const VisualEffectsScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return ProviderScope.containerOf(
      tester.element(find.byType(VisualEffectsScreen)),
    );
  }

  testWidgets('the user picks the effects, and sees them change', (
    tester,
  ) async {
    final c = await open(tester);
    expect(find.text(t.visual_effects_automatic_subtitle), findsOneWidget);

    await tester.tap(find.text(t.visual_effects_light));
    await tester.pumpAndSettle();
    expect(c.read(visualEffectsProvider).setting, VisualEffectsSetting.light);

    await tester.tap(find.text(t.visual_effects_full));
    await tester.pumpAndSettle();
    expect(c.read(visualEffectsProvider).setting, VisualEffectsSetting.full);
    expect(tester.takeException(), isNull);
  });

  testWidgets('says when the app chose the light effects by itself', (
    tester,
  ) async {
    await open(tester, stored: {VisualEffectsNotifier.slowDeviceKey: true});
    expect(
      find.text(t.visual_effects_automatic_light_subtitle),
      findsOneWidget,
    );
  });
}
