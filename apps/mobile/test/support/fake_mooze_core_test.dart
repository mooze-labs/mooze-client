import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';

import 'fake_clock.dart';
import 'fake_mooze_core.dart';

final _request = SendRequestDto(
  destination: 'bc1qdestination',
  amountSat: BigInt.from(5000),
  feePriority: FeePriorityDto.medium,
  subtractFeeFromAmount: false,
  drain: false,
);

void main() {
  late FakeMoozeCore core;

  setUp(() => core = FakeMoozeCore());

  group('FakeMoozeCore', () {
    test('a member with no script fails, and the call is recorded', () async {
      await expectLater(
        core.bitcoinPrepareSend(request: _request),
        throwsA(isA<UnscriptedCoreCall>()),
      );
      expect(core.unscripted.single.name, 'bitcoinPrepareSend');
    });

    test('a scripted value comes back with the member type', () async {
      core.returns(#bitcoinBlockHeight, 840000);
      final int height = await core.bitcoinBlockHeight();
      expect(height, 840000);
    });

    for (final kind in CoreErrorKind.values) {
      test(
        'a ${kind.name} failure reaches Dart as the bridge throws it',
        () async {
          core.fails(#bitcoinPrepareSend, kind, message: 'scripted');
          await expectLater(
            core.bitcoinPrepareSend(request: _request),
            throwsA(
              isA<CoreError>()
                  .having((e) => e.kind, 'kind', kind)
                  .having((e) => e.message, 'message', 'scripted'),
            ),
          );
        },
      );
    }

    test(
      'one-shot answers come first, in order, then the standing one',
      () async {
        core.returns(#bitcoinBlockHeight, 1);
        core.returns(#bitcoinBlockHeight, 2, once: true);
        core.fails(#bitcoinBlockHeight, CoreErrorKind.network, once: true);

        expect(await core.bitcoinBlockHeight(), 2);
        await expectLater(core.bitcoinBlockHeight(), throwsA(isA<CoreError>()));
        expect(await core.bitcoinBlockHeight(), 1);
        expect(await core.bitcoinBlockHeight(), 1);
      },
    );

    test('a held call waits until the test releases it', () async {
      final held = core.hold<int>(#bitcoinBlockHeight);
      int? answer;
      final pending = core.bitcoinBlockHeight().then((v) => answer = v);

      await held.arrived;
      await pumpEventQueue();
      expect(answer, isNull);
      expect(held.waiting, 1);

      held.release(7);
      await pending;
      expect(answer, 7);
      expect(held.waiting, 0);
    });

    test('a held call can fail with a bridge error', () async {
      final held = core.hold<SendDraftDto>(#bitcoinPrepareSend);
      final pending = core.bitcoinPrepareSend(request: _request);
      await held.arrived;

      held.fail(CoreErrorKind.timeout);
      await expectLater(
        pending,
        throwsA(
          isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.timeout),
        ),
      );
    });

    test('calls keep their arguments, by name', () async {
      core.answer<void>(#bitcoinConnect, (_) {});
      await core.bitcoinConnect(mnemonic: 'words');
      core.returns(#bitcoinBlockHeight, 1);
      await core.bitcoinBlockHeight();

      expect(core.count(#bitcoinConnect), 1);
      expect(
        core.callsTo(#bitcoinConnect).single.arg<String>('mnemonic'),
        'words',
      );
      expect(core.calls.map((c) => c.name), [
        'bitcoinConnect',
        'bitcoinBlockHeight',
      ]);
    });

    test('an answer can read the call', () async {
      core.answer<FeeEstimateDto>(
        #bitcoinEstimateFee,
        (call) => FeeEstimateDto(
          chain: ChainDto.bitcoin,
          feeRateSatPerVbyte: 2,
          absoluteFeeSat:
              call.arg<SendRequestDto>('request').amountSat ~/ BigInt.from(100),
          priority: FeePriorityDto.medium,
        ),
      );
      final fee = await core.bitcoinEstimateFee(request: _request);
      expect(fee.absoluteFeeSat, BigInt.from(50));
    });

    test('a stream member returns the scripted stream', () async {
      core.streams<SideSwapEventDto>(
        #sideswapEvents,
        (_) => const Stream<SideSwapEventDto>.empty(),
      );
      expect(await core.sideswapEvents().isEmpty, isTrue);
    });

    test('an empty wallet keeps what the test scripted first', () async {
      core.returns(#bitcoinBlockHeight, 1);
      core.scriptEmptyWallet();

      expect(await core.bitcoinBlockHeight(), 1);
      expect(await core.liquidTransactions(), isEmpty);
      await core.liquidConnect(mnemonic: 'words');
      expect(core.unscripted, isEmpty);
    });
  });

  group('FakeClock', () {
    test('stands still until the test moves it', () {
      final clock = FakeClock(DateTime.utc(2026));
      expect(clock.now(), DateTime.utc(2026));
      clock.advance(const Duration(minutes: 5));
      expect(clock.now(), DateTime.utc(2026, 1, 1, 0, 5));
    });

    test(
      'a sleep ends when the clock reaches its deadline, not before',
      () async {
        final clock = FakeClock(DateTime.utc(2026));
        var woke = false;
        clock.sleep(const Duration(seconds: 30)).then((_) => woke = true);

        clock.advance(const Duration(seconds: 29));
        await pumpEventQueue();
        expect(woke, isFalse);

        clock.advance(const Duration(seconds: 1));
        await pumpEventQueue();
        expect(woke, isTrue);
        expect(clock.sleeping, 0);
      },
    );

    test('moving the clock back wakes no sleep', () async {
      final clock = FakeClock(DateTime.utc(2026));
      var woke = false;
      clock.sleep(const Duration(seconds: 30)).then((_) => woke = true);

      clock.set(DateTime.utc(2025));
      await pumpEventQueue();
      expect(woke, isFalse);
      expect(clock.now(), DateTime.utc(2025));
    });
  });
}
