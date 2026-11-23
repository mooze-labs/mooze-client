import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg_error.dart';
import 'package:mooze_mobile/features/swap/domain/entities/swap_failure.dart';

import 'fake_peg_orchestrator.dart';
import 'fake_swap_repository.dart';

void main() {
  group('FakeSwapRepository', () {
    test(
      'a signature answers the txid by default and records the quote',
      () async {
        final swaps = FakeSwapRepository(const []);
        expect(
          (await swaps.executeSwap(7).run()).getRight().toNullable(),
          'signed',
        );
        expect(swaps.signed, [7]);
      },
    );

    test('a signature answers what the test scripts, even late', () async {
      final swaps = FakeSwapRepository(const []);
      final inFlight = Completer<Either<SwapFailure, String>>();
      swaps.onExecute = (_) => inFlight.future;

      var done = false;
      final signing = swaps
          .executeSwap(8)
          .run()
          .whenComplete(() => done = true);
      await pumpEventQueue();
      expect(done, isFalse);

      inFlight.complete(
        const Left(SwapFailure('timeout', outcomeUnknown: true)),
      );
      final failure = (await signing).getLeft().toNullable()!;
      expect(failure.message, 'timeout');
      expect(failure.outcomeUnknown, isTrue);
    });
  });

  group('FakePegOrchestrator', () {
    test('an order answers what the test scripts and is counted', () async {
      final pegs = FakePegOrchestrator()
        ..onExecute = (direction, amount) async => const Left(
          PegUnknownOutcome(
            stage: 'broadcast',
            detail: 'timeout',
            orderId: 'o-1',
          ),
        );

      final order = await pegs
          .execute(direction: PegDirection.pegIn, amountSat: BigInt.from(50000))
          .run();

      expect(
        order.getLeft().toNullable(),
        isA<PegUnknownOutcome>().having((e) => e.orderId, 'orderId', 'o-1'),
      );
      expect(pegs.executions, 1);
    });
  });
}
