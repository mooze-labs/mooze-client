import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/send_request.dart';
import 'package:mooze_mobile/features/pix/hub/data/repositories/liquid_pix_withdrawal_wallet.dart';
import 'package:mooze_mobile/features/pix/hub/domain/repositories/pix_withdrawal_wallet.dart';
import 'package:mooze_mobile/features/swap/data/repositories/core_peg_orchestrator.dart';
import 'package:mooze_mobile/features/swap/data/repositories/core_swap_repository.dart';
import 'package:mooze_mobile/features/swap/data/services/core_sideswap_session.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/shared/platform/broadcast_background_task.dart';

import '../../support/fake_mooze_core.dart' show coreError;
import '../../support/fake_wallet.dart';

const _btc = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

/// Every path that signs and broadcasts, wired as in production over the
/// fake core, on an iOS whose background task channel the test plays.
///
/// The core signs, journals and sends inside one call, so a path is right
/// when its task begins before that call and ends after its answer.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = BroadcastBackgroundTask.defaultChannel;

  late FakeWallet wallet;
  late CoreSwapRepository swaps;
  late CorePegOrchestrator pegs;
  late List<String> events;
  late int lastTask;

  /// The core answers [member] with [value], a moment later.
  void signs<T>(Symbol member, T value) {
    wallet.core.answer<T>(member, (call) async {
      events.add('core');
      await Future<void>.delayed(const Duration(milliseconds: 1));
      events.add('core answered');
      return value;
    });
  }

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    events = [];
    lastTask = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'begin':
          events.add('begin');
          return ++lastTask;
        case 'end':
          events.add('end ${call.arguments}');
      }
      return null;
    });
    wallet = await FakeWallet.connect();
    final core = wallet.core;
    core.answer<void>(#sideswapConnect, (_) {});
    core.answer<void>(#sideswapStopQuote, (_) {});
    core.answer<void>(#sideswapCloseEvents, (_) {});
    final session = CoreSideswapSession(
      core: Future.value(core),
      apiKey: 'key',
    );
    swaps = CoreSwapRepository(session: session);
    pegs = CorePegOrchestrator(
      session: session,
      walletId: Future.value('wallet-1'),
    );
  });

  tearDown(() async {
    swaps.dispose();
    await wallet.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  BroadcastResultDto sent(ChainDto chain) => broadcastDto(
    txid: 'tx',
    destination: chain == ChainDto.bitcoin ? _btc : _lq,
    amountSat: 1000,
    chain: chain,
  );

  PegExecutionDto funded(PegDirectionDto direction) => PegExecutionDto(
    order: PegOrderDto(
      orderId: 'order-1',
      direction: direction,
      depositAddress: 'deposit-addr',
      payoutAddress: 'payout-addr',
      createdAtMs: BigInt.from(1700000000000),
    ),
    fundingTxId: 'peg-tx',
    outcomeUnknown: false,
  );

  /// Each broadcast path: the core member it calls, how the core answers
  /// it, and the call of the app.
  final paths =
      <String, (Symbol, Object Function(), Future<Object?> Function())>{
        'Bitcoin send': (
          #bitcoinConfirmSend,
          () => sent(ChainDto.bitcoin),
          () => wallet.repository
              .sendOnchainBitcoinPayment(
                PreparedOnchainBitcoinTransaction(
                  draftId: 'btc',
                  destination: _btc,
                  amount: BigInt.from(1000),
                  networkFees: BigInt.from(150),
                  drain: false,
                ),
              )
              .run(),
        ),
        'Bitcoin bounded send': (
          #bitcoinSendBounded,
          () => sent(ChainDto.bitcoin),
          () => wallet.bitcoin.sendOnchainBounded(
            const SendRequest(
              chain: ChainId.bitcoin,
              destination: _btc,
              amountSat: 1000,
            ),
            maxFeeSat: 150,
          ),
        ),
        'Bitcoin fee bump': (
          #bitcoinConfirmFeeBump,
          () => sent(ChainDto.bitcoin),
          () => wallet.bitcoin.confirmFeeBump('bump'),
        ),
        'Liquid send': (
          #liquidConfirmSend,
          () => sent(ChainDto.liquid),
          () => wallet.repository
              .sendL2BitcoinPayment(
                PreparedLayer2BitcoinTransaction(
                  draftId: 'lq',
                  destination: _lq,
                  amount: BigInt.from(1000),
                  networkFees: BigInt.from(26),
                  blockchain: Blockchain.liquid,
                  drain: false,
                ),
              )
              .run(),
        ),
        'Liquid bounded send': (
          #liquidSendBounded,
          () => sent(ChainDto.liquid),
          () => wallet.liquid.sendOnchainBounded(
            const SendRequest(
              chain: ChainId.liquid,
              destination: _lq,
              amountSat: 1000,
            ),
            maxFeeSat: 26,
          ),
        ),
        'Liquid exact send': (
          #liquidSendExact,
          () => sent(ChainDto.liquid),
          () => wallet.liquid.sendOnchainExact(
            const SendRequest(
              chain: ChainId.liquid,
              destination: _lq,
              amountSat: 1000,
            ),
            maxFeeSat: 26,
            expectedAmountSat: 1000,
          ),
        ),
        'Pix withdrawal funding': (
          #liquidConfirmSend,
          () => sent(ChainDto.liquid),
          () => LiquidPixWithdrawalWallet(wallet.liquid).send(
            const PixFundingDraft(
              id: 'pix',
              address: _lq,
              amountSats: 4689000000,
              networkFeeSats: 26,
            ),
          ),
        ),
        'asset swap': (
          #sideswapExecuteSwap,
          () => 'swap-tx',
          () => swaps.executeSwap(11).run(),
        ),
        'peg-in funding': (
          #pegExecute,
          () => funded(PegDirectionDto.pegIn),
          () => pegs
              .execute(
                direction: PegDirection.pegIn,
                amountSat: BigInt.from(100000),
              )
              .run(),
        ),
        'peg-out funding': (
          #pegExecute,
          () => funded(PegDirectionDto.pegOut),
          () => pegs
              .execute(
                direction: PegDirection.pegOut,
                amountSat: BigInt.from(100000),
              )
              .run(),
        ),
        'rebroadcast of an unknown send': (
          #opsRebroadcast,
          () => OutgoingOperationDto(
            localId: 'op-1',
            kind: OperationKindDto.btcSend,
            wallet: ChainDto.bitcoin,
            state: OperationStateDto.submitted,
            blocksWallet: false,
            createdAtMs: BigInt.from(1700000000000),
            destination: _btc,
            amountSat: BigInt.from(1000),
            feeSat: BigInt.from(150),
            txid: 'tx',
          ),
          () => CoreOperationsRepository(
            () async => wallet.core,
          ).rebroadcast('op-1'),
        ),
      };

  for (final MapEntry(key: name, value: (member, answer, run))
      in paths.entries) {
    test(
      '$name: a task holds from before the core signs to its answer',
      () async {
        switch (answer()) {
          case final BroadcastResultDto v:
            signs(member, v);
          case final PegExecutionDto v:
            signs(member, v);
          case final OutgoingOperationDto v:
            signs(member, v);
          case final String v:
            signs(member, v);
        }

        await run();

        expect(events, ['begin', 'core', 'core answered', 'end 1']);
      },
    );

    test('$name: a failed broadcast ends its task too', () async {
      wallet.core.answer<Never>(member, (_) async {
        events.add('core');
        throw coreError(CoreErrorKind.submissionUnknown);
      });

      try {
        await run();
      } on CoreError {
        // A rebroadcast hands the error on; the other paths map it.
      }

      expect(events, ['begin', 'core', 'end 1']);
    });
  }

  test('a broadcast outlives a task iOS took back', () async {
    final held = wallet.core.hold<BroadcastResultDto>(#liquidConfirmSend);
    final send = wallet.liquid.sendDraft('lq');
    await held.arrived;

    // iOS ends task 1 itself before the core answers.
    final expired = Completer<void>();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('expired', 1)),
      (_) => expired.complete(),
    );
    await expired.future;
    held.release(sent(ChainDto.liquid));

    expect((await send).isRight(), isTrue);
    expect(events, ['begin'], reason: 'an expired task is not ended again');
  });

  test('every path is listed', () {
    expect(paths, hasLength(11));
  });
}
