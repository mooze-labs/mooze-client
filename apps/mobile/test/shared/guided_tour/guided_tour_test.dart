import 'dart:async';
import 'dart:math' as math;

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

  /// The spot under the light, which takes a tap on the lit widget.
  final spot = find.byWidgetPredicate(
    (w) => w is Container && w.color == Colors.transparent,
  );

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

  testWidgets('a tap on the widget a step points at does nothing: the step '
      'stays, and the button under it does not run', (tester) async {
    await start(tester);
    await tester.tap(find.text(t.common_next));
    await settle(tester);
    expect(find.text('Two'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Pay')));
    await settle(tester);

    expect(paid, 0);
    expect(find.text('Two'), findsOneWidget);
    expect(find.text('Three'), findsNothing);
  });

  testWidgets('a tap anywhere on the dark does nothing either: only the '
      'buttons of the card go on', (tester) async {
    await start(tester);

    await tester.tapAt(const Offset(380, 830));
    await settle(tester);

    expect(find.text('One'), findsOneWidget);
    expect(find.text('Two'), findsNothing);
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

  testWidgets('the light goes straight to its widget, never off the screen '
      'first', (tester) async {
    await open(tester);
    await tester.tap(find.text('start'));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (spot.evaluate().isNotEmpty) {
        expect(tester.getRect(spot).left, lessThan(390));
      }
    }
    expect(find.text('One'), findsOneWidget);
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

  group('steps that do more', () {
    late List<String> log;

    setUp(() => log = []);

    /// Starts a tour of [steps] over [page], on a phone screen.
    Future<void> startOver(
      WidgetTester tester, {
      required Widget Function(BuildContext context) page,
      required List<GuidedTourStep> Function(BuildContext context) steps,
      ValueChanged<GuidedTourEnd>? onEnd,
    }) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      late BuildContext pageContext;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('pt'),
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                pageContext = context;
                return page(context);
              },
            ),
          ),
        ),
      );
      tour = GuidedTour.show(
        pageContext,
        steps: steps(pageContext),
        onEnd: onEnd ?? ends.add,
      );
      await settle(tester);
    }

    Widget threeBoxes(BuildContext context) => Column(
      children: [
        const SizedBox(height: 120),
        SizedBox(key: first, height: 60, child: const Text('top')),
        const SizedBox(height: 200),
        SizedBox(key: second, height: 60, child: const Text('middle')),
        const SizedBox(height: 200),
        SizedBox(key: third, height: 60, child: const Text('bottom')),
      ],
    );

    GuidedTourStep logged(String name, GlobalKey target) => GuidedTourStep(
      target: target,
      title: name,
      body: 'The $name step.',
      enter: () async => log.add('enter $name'),
      leave: () async => log.add('leave $name'),
    );

    testWidgets('a step without a widget shows its card in the middle of '
        'the screen', (tester) async {
      await startOver(
        tester,
        page: threeBoxes,
        steps: (_) => [const GuidedTourStep(title: 'Alone', body: 'Nothing.')],
      );

      final card = tester.getRect(find.text('Alone'));
      expect(card.center.dy, closeTo(844 / 2, 120));
      expect(find.text(t.guided_tour_progress(1, 1)), findsOneWidget);
      // Nothing is lit: the light is off the screen.
      expect(tester.getRect(spot).left, greaterThan(390));

      await tester.tap(find.text(t.common_understood));
      await settle(tester);
      expect(ends, [GuidedTourEnd.completed]);
    });

    testWidgets('a step runs its enter before its light, and its leave when '
        'the user goes on', (tester) async {
      await startOver(
        tester,
        page: threeBoxes,
        steps: (_) => [logged('one', first), logged('two', second)],
      );
      expect(log, ['enter one']);

      await tester.tap(find.text(t.common_next));
      await settle(tester);
      expect(log, ['enter one', 'leave one', 'enter two']);

      await tester.tap(find.text(t.common_understood));
      await settle(tester);
      expect(log, ['enter one', 'leave one', 'enter two', 'leave two']);
      expect(ends, [GuidedTourEnd.completed]);
    });

    testWidgets('"Skip" runs the leave of the step on screen', (tester) async {
      await startOver(
        tester,
        page: threeBoxes,
        steps: (_) => [logged('one', first), logged('two', second)],
      );

      await tester.tap(find.text(t.guided_tour_skip));
      await settle(tester);

      expect(log, ['enter one', 'leave one']);
      expect(ends, [GuidedTourEnd.skipped]);
    });

    testWidgets('dismissing runs the leave of the step on screen', (
      tester,
    ) async {
      await startOver(
        tester,
        page: threeBoxes,
        steps: (_) => [logged('one', first), logged('two', second)],
      );

      tour!.dismiss();
      await settle(tester);

      expect(log, ['enter one', 'leave one']);
      expect(ends, isEmpty);
    });

    testWidgets('dismissed while a step comes in, the step leaves once', (
      tester,
    ) async {
      final opening = Completer<void>();
      await startOver(
        tester,
        page: threeBoxes,
        steps: (_) => [
          logged('one', first),
          GuidedTourStep(
            target: second,
            title: 'two',
            body: 'Slow.',
            enter: () async {
              log.add('enter two');
              await opening.future;
            },
            leave: () async => log.add('leave two'),
          ),
        ],
      );
      await tester.tap(find.text(t.common_next));
      await settle(tester);
      expect(log.last, 'enter two');

      tour!.dismiss();
      opening.complete();
      await settle(tester);

      expect(log, ['enter one', 'leave one', 'enter two', 'leave two']);
    });

    testWidgets('when the widget of the step on screen goes away, the tour '
        'stays: the card waits in the middle, and "Next" goes on', (
      tester,
    ) async {
      final shown = ValueNotifier(true);
      await startOver(
        tester,
        page: (_) => ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (_, on, _) => Column(
            children: [
              const SizedBox(height: 120),
              if (on)
                SizedBox(key: first, height: 60, child: const Text('top')),
              const SizedBox(height: 200),
              SizedBox(key: second, height: 60, child: const Text('middle')),
            ],
          ),
        ),
        steps: (_) => [
          GuidedTourStep(target: first, title: 'One', body: 'Goes away.'),
          GuidedTourStep(target: second, title: 'Two', body: 'Stays.'),
        ],
      );
      shown.value = false;
      await tester.pump();
      // The screen changes, and the tour measures its widget again.
      tester.view.physicalSize = const Size(390 * 3, 800 * 3);
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(ends, isEmpty);
      // The light goes off, and the card waits in the middle.
      expect(tester.getRect(spot).left, greaterThan(390));
      final card = tester.getRect(find.byType(GuidedTourCard));
      expect(card.height, lessThan(800 * 0.6));
      expect(card.center.dy, closeTo(800 / 2, 40));

      await tester.tap(find.text(t.common_next));
      await settle(tester);
      expect(find.text('Two'), findsOneWidget);
    });

    testWidgets('a round light on a small widget keeps its corners within '
        'half its side, or the package would draw no light', (tester) async {
      await startOver(
        tester,
        page: (_) => Column(
          children: [
            const SizedBox(height: 120),
            SizedBox(key: first, width: 48, height: 48),
          ],
        ),
        steps: (_) => [
          GuidedTourStep(
            target: first,
            title: 'Round',
            body: 'A button.',
            radius: 999,
          ),
        ],
      );

      final light = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .singleWhere((p) => p.runtimeType.toString() == 'LightPaintRect');
      // The light is the widget and 5 points around it.
      expect((light as dynamic).radius, (48 + 10) / 2);
    });

    testWidgets('a tall widget gets its card on the side with more room, '
        'clear of "Skip"', (tester) async {
      await startOver(
        tester,
        // As the list of the Pix operations: its middle a little below the
        // middle of the screen, more room below it than above it, "Skip"
        // counted.
        page: (_) => Column(
          children: [
            const SizedBox(height: 300),
            SizedBox(key: first, height: 280, child: const Text('tall')),
          ],
        ),
        steps: (_) => [
          GuidedTourStep(target: first, title: 'Tall', body: 'A list.'),
        ],
      );

      final widget = tester.getRect(find.byKey(first));
      final card = tester.getRect(find.byType(GuidedTourCard));
      expect(card.top, closeTo(widget.bottom + 22, 1));
    });

    testWidgets('a widget below the fold comes into view before its light', (
      tester,
    ) async {
      await startOver(
        tester,
        // As the home: one column in a sliver, laid out whole. A lazy list
        // would not build a widget that far down.
        page: (_) => CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  SizedBox(key: first, height: 60, child: const Text('top')),
                  const SizedBox(height: 1500),
                  SizedBox(key: third, height: 60, child: const Text('deep')),
                  const SizedBox(height: 600),
                ],
              ),
            ),
          ],
        ),
        steps: (_) => [
          GuidedTourStep(target: first, title: 'One', body: 'Up.'),
          GuidedTourStep(target: third, title: 'Deep', body: 'Down.'),
        ],
      );
      await tester.tap(find.text(t.common_next));
      await settle(tester);

      final deep = tester.getRect(find.byKey(third));
      expect(deep.top, greaterThanOrEqualTo(0));
      expect(deep.bottom, lessThanOrEqualTo(844));
      expect(find.text('Deep'), findsOneWidget);
    });

    testWidgets('coming into view moves only what scrolls up and down: tabs '
        'or a pager that go sideways stay on their page', (tester) async {
      final pager = PageController();
      addTearDown(pager.dispose);
      await startOver(
        tester,
        // As the home in the main pager, or the keypad of Merchant Mode in
        // its tabs: a list that scrolls, in pages that slide sideways.
        page: (_) => PageView(
          controller: pager,
          children: [
            CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      SizedBox(
                        key: first,
                        height: 60,
                        child: const Text('top'),
                      ),
                      const SizedBox(height: 1500),
                      SizedBox(
                        key: third,
                        height: 60,
                        child: const Text('deep'),
                      ),
                      const SizedBox(height: 600),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox.expand(),
          ],
        ),
        steps: (_) => [
          GuidedTourStep(target: first, title: 'One', body: 'Up.'),
          GuidedTourStep(target: third, title: 'Deep', body: 'Down.'),
        ],
      );
      // The farthest the pages go, on the way too.
      var farthest = 0.0;
      pager.addListener(() => farthest = math.max(farthest, pager.offset));
      await tester.tap(find.text(t.common_next));
      await settle(tester);

      final deep = tester.getRect(find.byKey(third));
      expect(deep.top, greaterThanOrEqualTo(0));
      expect(deep.bottom, lessThanOrEqualTo(844));
      expect(farthest, 0);
      expect(tester.getTopLeft(find.byType(CustomScrollView)).dx, 0);
    });

    testWidgets('a widget in a row that slides sideways, low in a list: the '
        'list shows the row, and the row stays as it is', (tester) async {
      final row = ScrollController();
      addTearDown(row.dispose);
      await startOver(
        tester,
        page: (_) => CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  SizedBox(key: first, height: 60, child: const Text('top')),
                  const SizedBox(height: 1500),
                  SizedBox(
                    height: 80,
                    child: ListView(
                      controller: row,
                      scrollDirection: Axis.horizontal,
                      children: [
                        const SizedBox(width: 250),
                        SizedBox(
                          key: third,
                          width: 100,
                          child: const Text('in'),
                        ),
                        const SizedBox(width: 400),
                      ],
                    ),
                  ),
                  const SizedBox(height: 600),
                ],
              ),
            ),
          ],
        ),
        steps: (_) => [
          GuidedTourStep(target: first, title: 'One', body: 'Up.'),
          GuidedTourStep(target: third, title: 'In', body: 'A row.'),
        ],
      );
      await tester.tap(find.text(t.common_next));
      await settle(tester);

      final inRow = tester.getRect(find.byKey(third));
      expect(inRow.top, greaterThanOrEqualTo(0));
      expect(inRow.bottom, lessThanOrEqualTo(844));
      expect(row.offset, 0);
    });

    testWidgets('the card follows a widget that moves under the light', (
      tester,
    ) async {
      final gap = ValueNotifier<double>(120);
      await startOver(
        tester,
        page: (_) => ValueListenableBuilder<double>(
          valueListenable: gap,
          builder: (_, height, _) => Column(
            children: [
              SizedBox(height: height),
              SizedBox(key: first, height: 60, child: const Text('top')),
            ],
          ),
        ),
        steps: (_) => [
          GuidedTourStep(target: first, title: 'One', body: 'Moves.'),
        ],
      );
      final before = tester.getRect(find.text('One')).top;

      // A banner comes in above the widget.
      gap.value = 220;
      await settle(tester);

      expect(tester.getRect(find.text('One')).top, closeTo(before + 100, 1));
    });

    group('a step inside a sheet the tour opens', () {
      final sheet = GlobalKey(debugLabel: 'sheet');

      /// One, the sheet, three. [afterSheet] is the enter of three.
      List<GuidedTourStep> withSheet(
        BuildContext context, {
        Future<void> Function()? afterSheet,
      }) => [
        GuidedTourStep(target: first, title: 'One', body: 'Before.'),
        GuidedTourStep(
          target: sheet,
          title: 'Sheet',
          body: 'Inside.',
          enter: () async {
            Navigator.of(context).push(
              PageRouteBuilder<void>(
                opaque: false,
                transitionDuration: const Duration(milliseconds: 300),
                reverseTransitionDuration: const Duration(milliseconds: 300),
                pageBuilder: (_, _, _) => Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    key: sheet,
                    height: 200,
                    width: double.infinity,
                    child: const ColoredBox(color: Colors.white),
                  ),
                ),
                transitionsBuilder: (_, animation, _, child) => SlideTransition(
                  position: Tween(
                    begin: const Offset(0, 1),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
            );
            await GuidedTour.untilShown(sheet);
          },
          leave: () => GuidedTour.closeRouteOf(sheet),
        ),
        GuidedTourStep(
          target: third,
          title: 'Three',
          body: 'After.',
          enter: afterSheet,
        ),
      ];

      testWidgets('the light waits until the sheet is up, and going on '
          'closes it', (tester) async {
        await startOver(tester, page: threeBoxes, steps: withSheet);
        await tester.tap(find.text(t.common_next));
        await settle(tester);

        expect(find.text('Sheet'), findsOneWidget);
        final up = tester.getRect(find.byKey(sheet));
        expect(up.bottom, closeTo(844, 1));
        // The card is above the sheet, not on it.
        expect(tester.getRect(find.text('Sheet')).bottom, lessThan(up.top));

        await tester.tap(find.text(t.common_next));
        await settle(tester);
        expect(find.byKey(sheet), findsNothing);
        expect(find.text('Three'), findsOneWidget);
      });

      testWidgets('"Skip" on it closes the sheet too', (tester) async {
        await startOver(tester, page: threeBoxes, steps: withSheet);
        await tester.tap(find.text(t.common_next));
        await settle(tester);

        await tester.tap(find.text(t.guided_tour_skip));
        await settle(tester);

        expect(find.byKey(sheet), findsNothing);
        expect(ends, [GuidedTourEnd.skipped]);
      });

      testWidgets('any page that comes and goes over the app while the '
          'light goes on from the sheet leaves the tour going: the app '
          'builds the tour again, without the sheet', (tester) async {
        await startOver(
          tester,
          page: threeBoxes,
          steps: (context) => withSheet(
            context,
            afterSheet: () async {
              // As a dialog or a notice of the app at that moment.
              Timer(const Duration(milliseconds: 120), () {
                final navigator = Navigator.of(context);
                navigator.push(
                  PageRouteBuilder<void>(
                    opaque: false,
                    pageBuilder: (_, _, _) => const SizedBox(),
                  ),
                );
                navigator.pop();
              });
            },
          ),
        );
        await tester.tap(find.text(t.common_next));
        await settle(tester);
        expect(find.text('Sheet'), findsOneWidget);

        await tester.tap(find.text(t.common_next));
        for (var i = 0; i < 150; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }

        expect(ends, isEmpty);
        expect(find.byKey(sheet), findsNothing);
        expect(find.text('Three'), findsOneWidget);
      });

      testWidgets('the next widget may move while the light goes to it, '
          'with the sheet gone: the tour goes on, and its card sits by the '
          'widget where it rests', (tester) async {
        // As the home after the price sheet: the asset rows above the
        // transactions change size as their prices come in.
        final gap = ValueNotifier<double>(200);
        await startOver(
          tester,
          page: (_) => ValueListenableBuilder<double>(
            valueListenable: gap,
            builder: (_, height, _) => Column(
              children: [
                const SizedBox(height: 120),
                SizedBox(key: first, height: 60, child: const Text('top')),
                SizedBox(height: height),
                SizedBox(key: third, height: 60, child: const Text('bottom')),
              ],
            ),
          ),
          steps: (context) => withSheet(
            context,
            afterSheet: () async {
              Timer(const Duration(milliseconds: 120), () => gap.value = 260);
            },
          ),
        );
        await tester.tap(find.text(t.common_next));
        await settle(tester);
        expect(find.text('Sheet'), findsOneWidget);

        await tester.tap(find.text(t.common_next));
        for (var i = 0; i < 150; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }

        expect(ends, isEmpty);
        expect(find.byKey(sheet), findsNothing);
        expect(find.text('Three'), findsOneWidget);
        final widget = tester.getRect(find.byKey(third));
        expect(widget.top, closeTo(120 + 60 + 260, 1));
        // In the bottom half: the card sits above the widget.
        expect(
          tester.getRect(find.byType(GuidedTourCard)).bottom,
          closeTo(widget.top - 22, 1),
        );
        // So is the light, and the spot under it that takes a tap.
        expect(spot, findsOneWidget);
        expect(tester.getRect(spot).center.dy, closeTo(widget.center.dy, 1));
      });
    });
  });
}
