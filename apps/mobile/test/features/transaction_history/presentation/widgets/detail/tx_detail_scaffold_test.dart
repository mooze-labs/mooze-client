import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_detail_scaffold.dart';

import '../../../../../support/pump_app.dart';

const _hero = Key('hero');
const _card = Key('card');
const _tail = Key('tail');

/// A detail page: a hero of 200 × 120, a card of [card] height that
/// resizes over 400 ms, and a last section of [tail] height.
class _Page extends StatelessWidget {
  const _Page({required this.card, required this.tail});

  final ValueListenable<double> card;
  final double tail;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: card,
      builder: (context, height, _) => TxDetailScaffold(
        title: 'Detalhes',
        entranceKey: 'tx-detail-scaffold-test-$tail',
        hero: const SizedBox(key: _hero, width: 200, height: 120),
        sections: [
          AnimatedSize(
            key: _card,
            duration: const Duration(milliseconds: 400),
            alignment: Alignment.topCenter,
            child: SizedBox(height: height),
          ),
          SizedBox(key: _tail, height: tail),
        ],
      ),
    );
  }
}

void main() {
  Future<(TestApp, ValueNotifier<double>)> open(
    WidgetTester tester, {
    required double card,
    required double tail,
  }) async {
    final height = ValueNotifier(card);
    addTearDown(height.dispose);
    final app = await pumpApp(
      tester,
      home: _Page(card: height, tail: tail),
    );
    await app.settle(tester);
    return (app, height);
  }

  Rect rectOf(WidgetTester tester, Key key) => tester.getRect(find.byKey(key));

  /// The top of the scrolling page, below the app bar.
  double pageTop(WidgetTester tester) =>
      tester.getRect(find.byType(Scrollable)).top;

  // The status card of a page taller than the screen shrinks when the status
  // changes. The hero zone keeps the hero and its insets the whole time: the
  // hero never moves and nothing overflows.
  testWidgets('a card that shrinks in a long page leaves the hero in place', (
    tester,
  ) async {
    final (app, card) = await open(tester, card: 300, tail: 700);
    final heroTop = rectOf(tester, _hero).top;

    card.value = 100;
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.takeException(), isNull, reason: 'frame $i');
      expect(rectOf(tester, _hero).top, heroTop, reason: 'frame $i');
    }

    expect(tester.getSize(find.byKey(_card)).height, 100);
    await app.close(tester);
  });

  testWidgets('a long page keeps the hero zone to the hero and its insets, '
      'and scrolls to its last section', (tester) async {
    final (app, _) = await open(tester, card: 300, tail: 700);
    final top = pageTop(tester);

    expect(rectOf(tester, _hero).top - top, 12);
    expect(rectOf(tester, _card).top - rectOf(tester, _hero).bottom, 12);

    await tester.drag(find.byType(Scrollable), const Offset(0, -2000));
    await tester.pumpAndSettle();

    expect(rectOf(tester, _tail).bottom, 844 - 16);
    await app.close(tester);
  });

  testWidgets('a short page centers the hero in the free height, with the '
      'sections at the bottom', (tester) async {
    final (app, card) = await open(tester, card: 200, tail: 0);

    void expectLayout() {
      final hero = rectOf(tester, _hero);
      final cardRect = rectOf(tester, _card);
      expect(cardRect.bottom, 844 - 16);
      expect(hero.center.dy, (pageTop(tester) + cardRect.top) / 2);
      expect(hero.center.dx, 390 / 2);
    }

    expectLayout();

    // A card that shrinks lets the hero follow, frame by frame.
    card.value = 100;
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.takeException(), isNull, reason: 'frame $i');
      expectLayout();
    }
    await app.close(tester);
  });
}
