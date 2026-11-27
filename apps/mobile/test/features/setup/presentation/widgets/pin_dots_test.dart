import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/pin/pin_dots.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

/// The wait of a PIN check shows in the dots: a wave runs across them
/// while the check runs, and stops with it.
void main() {
  Future<void> show(
    WidgetTester tester, {
    required bool busy,
    bool reduceMotion = false,
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('pt'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: Theme(data: AppTheme.darkTheme(context), child: child!),
      ),
      home: Scaffold(
        body: Center(child: PinDots(length: 6, filled: 6, busy: busy)),
      ),
    ),
  );

  /// How high each dot is lifted, in pixels.
  List<double> lifts(WidgetTester tester) => [
    for (final transform in tester.widgetList<Transform>(
      find.descendant(of: find.byType(Row), matching: find.byType(Transform)),
    ))
      -transform.transform.getTranslation().y,
  ].where((dy) => dy > 0).toList();

  double opacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.descendant(
          of: find.byType(PinDots),
          matching: find.byType(AnimatedOpacity),
        ),
      )
      .opacity;

  testWidgets('at rest, nothing moves', (tester) async {
    await show(tester, busy: false);
    await tester.pump(const Duration(milliseconds: 600));

    expect(lifts(tester), isEmpty);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('while busy, a wave lifts the dots in turn', (tester) async {
    await show(tester, busy: true);
    final seen = <int>{};
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      seen.add(lifts(tester).length);
    }

    // A few dots at a time, never all of them.
    expect(seen.any((n) => n > 0), isTrue);
    expect(seen.every((n) => n < 6), isTrue);
  });

  testWidgets('the wave stops with the check, and the dots settle', (
    tester,
  ) async {
    await show(tester, busy: true);
    await tester.pump(const Duration(milliseconds: 500));

    await show(tester, busy: false);
    await tester.pump(const Duration(milliseconds: 300));

    expect(lifts(tester), isEmpty);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('with reduced motion, the dots dim instead of moving', (
    tester,
  ) async {
    await show(tester, busy: true, reduceMotion: true);
    await tester.pump(const Duration(milliseconds: 500));

    expect(lifts(tester), isEmpty);
    expect(opacity(tester), lessThan(1));
    expect(tester.hasRunningAnimations, isFalse);

    await show(tester, busy: false, reduceMotion: true);
    await tester.pump();
    expect(opacity(tester), 1);
  });
}
