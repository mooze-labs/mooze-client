import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

/// A guided tour over a page: one card per step, next to the widget it
/// points at; "Next" to go on, "Got it" on the last step, "Skip" on any.
/// The page behind takes no tap and no screen reader focus while it runs.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late GlobalKey first;
  late GlobalKey second;
  late GlobalKey third;
  late int paid;
  late List<GuidedTourEnd> ends;
  late GuidedTour? tour;

  setUp(() {
    first = GlobalKey(debugLabel: 'first');
    second = GlobalKey(debugLabel: 'second');
    third = GlobalKey(debugLabel: 'third');
    paid = 0;
    ends = [];
    tour = null;
  });

  List<GuidedTourStep> steps() => [
    GuidedTourStep(target: first, title: 'One', body: 'The first.'),
    GuidedTourStep(target: second, title: 'Two', body: 'The second.'),
    GuidedTourStep(target: third, title: 'Three', body: 'The third.'),
  ];

  /// A page with three widgets to point at; the middle one is a button
  /// that pays. [reduceMotion] asks for no movement, as the system setting.
  Future<void> open(WidgetTester tester, {bool reduceMotion = false}) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('pt'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: Theme(data: AppTheme.darkTheme(context), child: child!),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                const SizedBox(height: 120),
                SizedBox(key: first, height: 60, child: const Text('top')),
                const SizedBox(height: 200),
                ElevatedButton(
                  key: second,
                  onPressed: () => paid++,
                  child: const Text('Pay'),
                ),
                const SizedBox(height: 200),
                SizedBox(key: third, height: 60, child: const Text('bottom')),
                TextButton(
                  onPressed: () => tour = GuidedTour.show(
                    context,
                    steps: steps(),
                    onEnd: ends.add,
                  ),
                  child: const Text('start'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester tester, {bool reduceMotion = false}) async {
    await open(tester, reduceMotion: reduceMotion);
    await tester.tap(find.text('start'));
    await settle(tester);
  }

  testWidgets('shows the first step with its place in the tour', (
    tester,
  ) async {
    await start(tester);

    expect(find.text('One'), findsOneWidget);
    expect(find.text('The first.'), findsOneWidget);
    expect(find.text(t.guided_tour_progress(1, 3)), findsOneWidget);
    expect(find.text(t.guided_tour_skip), findsOneWidget);
    expect(find.text('Two'), findsNothing);
    expect(tour!.isShowing, isTrue);
  });

  testWidgets('"Next" walks the steps, and "Got it" ends the tour as '
      'completed', (tester) async {
    await start(tester);

    await tester.tap(find.text(t.common_next));
    await settle(tester);
    expect(find.text('Two'), findsOneWidget);
    expect(find.text(t.guided_tour_progress(2, 3)), findsOneWidget);

    await tester.tap(find.text(t.common_next));
    await settle(tester);
    expect(find.text('Three'), findsOneWidget);
    expect(find.text(t.common_next), findsNothing);

    await tester.tap(find.text(t.common_understood));
    await settle(tester);
    expect(ends, [GuidedTourEnd.completed]);
    expect(find.text('Three'), findsNothing);
    expect(tour!.isShowing, isFalse);
  });

  testWidgets('"Skip" ends the tour as skipped, from any step', (tester) async {
    await start(tester);
    await tester.tap(find.text(t.common_next));
    await settle(tester);

    await tester.tap(find.text(t.guided_tour_skip));
    await settle(tester);

    expect(ends, [GuidedTourEnd.skipped]);
    expect(find.text('Two'), findsNothing);
    expect(tour!.isShowing, isFalse);
  });

  testWidgets('a tap on the widget a step points at only goes on: the '
      'button under it does not run', (tester) async {
    await start(tester);
    await tester.tap(find.text(t.common_next));
    await settle(tester);
    expect(find.text('Two'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Pay')));
    await settle(tester);

    expect(paid, 0);
    expect(find.text('Three'), findsOneWidget);
  });

  testWidgets('a tap anywhere on the dark goes on too', (tester) async {
    await start(tester);

    await tester.tapAt(const Offset(380, 830));
    await settle(tester);

    expect(find.text('Two'), findsOneWidget);
    expect(ends, isEmpty);
  });

  testWidgets('dismissing closes it without an end: it was not seen', (
    tester,
  ) async {
    await start(tester);

    tour!.dismiss();
    await settle(tester);

    expect(find.text('One'), findsNothing);
    expect(tour!.isShowing, isFalse);
    expect(ends, isEmpty);
  });

  testWidgets('dismissed in the frame that showed it, it never comes up', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('start'));

    tour!.dismiss();
    await settle(tester);

    expect(find.text('One'), findsNothing);
    expect(tour!.isShowing, isFalse);
  });

  testWidgets('a step stands still once shown: nothing pulses on and on', (
    tester,
  ) async {
    await start(tester);

    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('with reduced motion the light jumps to the next step', (
    tester,
  ) async {
    await start(tester, reduceMotion: true);

    await tester.tap(find.text(t.common_next));
    // A frame or two, not the full move of the light.
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Two'), findsOneWidget);
  });

  testWidgets('a screen reader reads the card alone, not the page behind', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await start(tester);

    // What a screen reader reaches, swiping from the first item to the last.
    String reachable() => tester.semantics
        .simulatedAccessibilityTraversal()
        .map((node) => node.label)
        .join('\n');

    expect(reachable(), isNot(contains('Pay')));
    expect(reachable(), isNot(contains('top')));
    expect(reachable(), isNot(contains('start')));
    expect(reachable(), contains('One'));
    expect(reachable(), contains('The first.'));
    expect(reachable(), contains(t.guided_tour_skip));
    // Each new card is said aloud.
    expect(
      find.semantics.byPredicate((node) => node.flagsCollection.isLiveRegion),
      findsOne,
    );

    tour!.dismiss();
    await settle(tester);
    expect(reachable(), contains('Pay'));
    semantics.dispose();
  });

  testWidgets('the card sits below a widget in the top half of the screen, '
      'and above one in the bottom half', (tester) async {
    await start(tester);
    expect(
      tester.getRect(find.text('One')).top,
      greaterThan(tester.getRect(find.byKey(first)).bottom),
    );

    await tester.tap(find.text(t.common_next));
    await settle(tester);
    await tester.tap(find.text(t.common_next));
    await settle(tester);

    expect(
      tester.getRect(find.text('Three')).bottom,
      lessThan(tester.getRect(find.byKey(third)).top),
    );
  });
}
