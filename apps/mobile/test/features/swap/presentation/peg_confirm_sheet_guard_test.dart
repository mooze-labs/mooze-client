import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg_error.dart';
import 'package:mooze_mobile/features/swap/domain/usecases/peg_orchestrator.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/btc_lbtc_confirm_bottom_sheet.dart';

import '../../../support/fake_peg_orchestrator.dart';
import '../../../support/pump_app.dart';

/// The peg-out the sheets confirm: 30 000 sats.
final _quote = PegQuote(
  direction: PegDirection.pegOut,
  amountSat: BigInt.from(30000),
  networkFeeSat: BigInt.from(26),
  serviceFeeSat: BigInt.from(30),
  minimumSat: BigInt.from(25000),
);

final _funded = PegExecution(
  order: PegOrder(
    orderId: 'order-1',
    direction: PegDirection.pegOut,
    depositAddress: 'lq1-deposit',
    payoutAddress: 'bc1-own',
    createdAt: DateTime(2026, 11, 23),
  ),
  fundingTxId: 'funding-tx',
);

typedef _PegResult = Either<PegError, PegExecution>;

/// A call of [BtcLbtcConfirmBottomSheet.show], and how it ended.
class _Shown {
  _Shown(Future<_PegResult?> future) {
    future.then(
      (value) {
        done = true;
        result = value;
      },
      onError: (Object e) {
        done = true;
        error = e;
      },
    );
  }

  bool done = false;
  _PegResult? result;
  Object? error;
}

void main() {
  final sheets = find.byType(BtcLbtcConfirmBottomSheet);
  final closeButton = find.widgetWithIcon(IconButton, Icons.close);

  /// A context of the page the sheets open on.
  late BuildContext host;

  /// The page the sheets open on, at `/swap`.
  Future<TestApp> pumpHost(
    WidgetTester tester, {
    GlobalKey<NavigatorState>? navigatorKey,
    Widget Function(Widget app)? around,
  }) async {
    final app = await pumpApp(
      tester,
      initialLocation: '/swap',
      routes: [
        GoRoute(
          path: '/swap',
          builder: (_, _) => Scaffold(
            body: Builder(
              builder: (context) {
                host = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ],
      size: const Size(1400, 1400),
      navigatorKey: navigatorKey,
      around: around,
    );
    await app.settle(tester);
    return app;
  }

  /// Opens the sheet of [_quote] from [context], [host] by default.
  /// [confirm] is the peg it runs; by default SideSwap refuses it.
  _Shown show({
    BuildContext? context,
    Future<_PegResult> Function()? confirm,
  }) => _Shown(
    BtcLbtcConfirmBottomSheet.show(
      context ?? host,
      amount: _quote.amountSat,
      isPegIn: false,
      orchestrator: FakePegOrchestrator(),
      quote: _quote,
      onConfirm: (_, _) =>
          confirm?.call() ??
          Future.value(const Left(PegProviderRejected('refused'))),
    ),
  );

  /// A new sheet opens right away: the one before freed the guard as it
  /// closed, before its exit animation ends.
  Future<void> expectOpensAgain(WidgetTester tester, TestApp app) async {
    final again = show();
    await tester.pump();
    expect(again.done, isFalse);
    await app.settle(tester);
    expect(sheets, findsOneWidget);
    expect(again.done, isFalse);
  }

  group('while a sheet is open', () {
    testWidgets('a second show opens nothing and ends at once with no peg', (
      tester,
    ) async {
      final app = await pumpHost(tester);

      // As a double tap: both in one frame.
      final first = show(
        confirm: () async => const Left(PegProviderRejected('first')),
      );
      final second = show();
      await app.settle(tester);

      expect(sheets, findsOneWidget);
      expect(second.done, isTrue);
      expect(second.result, isNull);
      expect(first.done, isFalse);

      // And with the sheet on screen.
      final third = show();
      await app.settle(tester);
      expect(sheets, findsOneWidget);
      expect(third.done, isTrue);
      expect(third.result, isNull);

      // The open sheet is the first one, and still works.
      await slideToConfirm(tester);
      await app.settle(tester);
      expect(sheets, findsNothing);
      expect(first.done, isTrue);
      expect(
        first.result,
        const Left<PegError, PegExecution>(PegProviderRejected('first')),
      );
      await app.close(tester);
    });

    testWidgets('a drag down or a tap outside leaves it, and the guard, '
        'in place', (tester) async {
      final app = await pumpHost(tester);
      show();
      await app.settle(tester);

      await tester.drag(closeButton, const Offset(0, 900));
      await app.settle(tester);
      await tester.tapAt(const Offset(10, 10));
      await app.settle(tester);

      expect(sheets, findsOneWidget);
      final again = show();
      await app.settle(tester);
      expect(again.done, isTrue);
      expect(sheets, findsOneWidget);

      await tester.tap(closeButton);
      await tester.pump();
      await expectOpensAgain(tester, app);
      await app.close(tester);
    });
  });

  group('the next sheet opens after this one closes', () {
    testWidgets('with its close button', (tester) async {
      final app = await pumpHost(tester);
      final first = show();
      await app.settle(tester);

      await tester.tap(closeButton);
      await tester.pump();

      expect(first.done, isTrue);
      expect(first.result, isNull);
      await expectOpensAgain(tester, app);
      await app.close(tester);
    });

    testWidgets('with back', (tester) async {
      final app = await pumpHost(tester);
      final first = show();
      await app.settle(tester);

      await tester.binding.handlePopRoute();
      await tester.pump();

      expect(first.done, isTrue);
      expect(first.result, isNull);
      await expectOpensAgain(tester, app);
      await app.close(tester);
    });

    testWidgets('with a funded peg', (tester) async {
      final app = await pumpHost(tester);
      final first = show(confirm: () async => Right(_funded));
      await app.settle(tester);

      await slideToConfirm(tester);
      await tester.pump();

      expect(first.done, isTrue);
      expect(first.result, Right<PegError, PegExecution>(_funded));
      await expectOpensAgain(tester, app);
      await app.close(tester);
    });

    testWidgets('with a peg that failed', (tester) async {
      final app = await pumpHost(tester);
      final first = show(
        confirm: () async => const Left(PegProviderRejected('refused')),
      );
      await app.settle(tester);

      await slideToConfirm(tester);
      await tester.pump();

      expect(first.done, isTrue);
      expect(first.result?.isLeft(), isTrue);
      await expectOpensAgain(tester, app);
      await app.close(tester);
    });

    testWidgets('with a route on top when the answer comes', (tester) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      final answer = Completer<_PegResult>();
      final app = await pumpHost(tester, navigatorKey: navigatorKey);
      final first = show(confirm: () => answer.future);
      await app.settle(tester);
      await slideToConfirm(tester);
      unawaited(
        navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('on top')),
          ),
        ),
      );
      await app.settle(tester);

      answer.complete(const Left(PegProviderRejected('refused')));
      await tester.pump();

      // Removed from under the page on top.
      expect(first.done, isTrue);
      navigatorKey.currentState!.pop();
      await app.settle(tester);
      expect(sheets, findsNothing);
      await expectOpensAgain(tester, app);
      await app.close(tester);
    });

    testWidgets('with its navigator gone, never popped', (tester) async {
      final app = await pumpHost(tester);
      final first = show();
      await app.settle(tester);

      await app.close(tester);
      // The route was disposed without a pop: its future never ends.
      expect(first.done, isFalse);

      final next = await pumpHost(tester);
      await expectOpensAgain(tester, next);
      await next.close(tester);
    });

    testWidgets('that failed to open', (tester) async {
      // A context above the app: no navigator, no localizations.
      late BuildContext outside;
      final app = await pumpHost(
        tester,
        around: (app) => Builder(
          builder: (context) {
            outside = context;
            return app;
          },
        ),
      );

      final failed = show(context: outside);
      await tester.pump();

      expect(failed.done, isTrue);
      expect(failed.error, isNotNull);
      expect(sheets, findsNothing);
      await expectOpensAgain(tester, app);
      await app.close(tester);
    });
  });

  testWidgets('a sheet that closes does not free the guard of the one that '
      'opened after it', (tester) async {
    final app = await pumpHost(tester);
    show();
    await app.settle(tester);

    await tester.tap(closeButton);
    await tester.pump();
    // Opened while the first one still slides out.
    final second = show();
    await app.settle(tester);
    expect(sheets, findsOneWidget);
    expect(second.done, isFalse);

    // The first one is gone now; the second one still holds the guard.
    final third = show();
    await app.settle(tester);
    expect(third.done, isTrue);
    expect(third.result, isNull);
    expect(sheets, findsOneWidget);
    await app.close(tester);
  });
}
