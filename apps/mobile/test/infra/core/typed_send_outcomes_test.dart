import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/send_request.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/features/pix/hub/data/repositories/liquid_pix_withdrawal_wallet.dart';
import 'package:mooze_mobile/features/pix/hub/domain/repositories/pix_withdrawal_wallet.dart';
import 'package:mooze_mobile/features/swap/data/repositories/core_peg_orchestrator.dart';
import 'package:mooze_mobile/features/swap/data/repositories/core_swap_repository.dart';
import 'package:mooze_mobile/features/swap/data/services/core_sideswap_session.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg_error.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/infra/core/core_dto_mapper.dart';

import '../../support/fake_wallet.dart';

const _btc = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

/// The outcome kinds the send flow must tell apart, and what they become.
const _typed = {
  CoreErrorKind.submissionUnknown: (
    ServiceFailureKind.submissionUnknown,
    WalletErrorType.submissionUnknown,
  ),
  CoreErrorKind.feeLimitExceeded: (
    ServiceFailureKind.feeLimitExceeded,
    WalletErrorType.feeLimitExceeded,
  ),
  CoreErrorKind.amountChanged: (
    ServiceFailureKind.amountChanged,
    WalletErrorType.amountChanged,
  ),
  CoreErrorKind.draftStale: (
    ServiceFailureKind.draftStale,
    WalletErrorType.draftStale,
  ),
};

/// Typed for the speed-up screen only: a send reads it as a plain failure.
const _feeBumpOnly = {
  CoreErrorKind.feeBumpRefused: ServiceFailureKind.feeBumpRefused,
};

void main() {
  group('the bridge error kind of a failed call', () {
    for (final kind in CoreErrorKind.values) {
      test('${kind.name} keeps its outcome', () {
        final f = serviceFailureFromCoreError(
          CoreError(kind: kind, message: 'x'),
          ChainId.bitcoin,
          operation: 'bdk sendOnchain',
        );
        expect(
          f.kind,
          _typed[kind]?.$1 ?? _feeBumpOnly[kind] ?? ServiceFailureKind.general,
        );
      });
    }
  });

  group('a send through the real stack', () {
    late FakeWallet wallet;

    setUp(() async => wallet = await FakeWallet.connect());
    tearDown(() => wallet.dispose());

    for (final kind in CoreErrorKind.values) {
      final expected = _typed[kind]?.$2;

      test(
        'a Bitcoin broadcast failing with ${kind.name} reaches the app '
        '${expected == null ? 'as a plain failure' : 'as ${expected.name}'}',
        () async {
          wallet.core.fails(#bitcoinConfirmSend, kind);

          final sent = await wallet.repository
              .sendOnchainBitcoinPayment(
                PreparedOnchainBitcoinTransaction(
                  draftId: 'btc-draft',
                  destination: _btc,
                  amount: BigInt.from(100000),
                  networkFees: BigInt.from(150),
                  drain: false,
                ),
              )
              .run();

          final type = sent.getLeft().toNullable()!.type;
          if (expected != null) {
            expect(type, expected);
          } else {
            expect(_typed.values.map((v) => v.$2), isNot(contains(type)));
          }
        },
      );

      test(
        'a Liquid broadcast failing with ${kind.name} reaches the app '
        '${expected == null ? 'as a plain failure' : 'as ${expected.name}'}',
        () async {
          wallet.core.fails(#liquidConfirmSend, kind);

          final sent = await wallet.repository
              .sendL2BitcoinPayment(
                PreparedLayer2BitcoinTransaction(
                  draftId: 'lq-draft',
                  destination: _lq,
                  amount: BigInt.from(25000),
                  networkFees: BigInt.from(26),
                  blockchain: Blockchain.liquid,
                  drain: false,
                ),
              )
              .run();

          final type = sent.getLeft().toNullable()!.type;
          if (expected != null) {
            expect(type, expected);
          } else {
            expect(_typed.values.map((v) => v.$2), isNot(contains(type)));
          }
        },
      );
    }

    test(
      'a bounded Bitcoin send passes the approved fee to the core',
      () async {
        wallet.core.returns(
          #bitcoinSendBounded,
          broadcastDto(txid: 't', destination: _btc, amountSat: 5000),
        );

        final sent = await wallet.bitcoin.sendOnchainBounded(
          const SendRequest(
            chain: ChainId.bitcoin,
            destination: _btc,
            amountSat: 5000,
          ),
          maxFeeSat: 141,
        );

        expect(sent.isRight(), isTrue);
        final call = wallet.core.callsTo(#bitcoinSendBounded).single;
        expect(call.arg<BigInt>('maxFeeSat'), BigInt.from(141));
        expect(
          call.arg<SendRequestDto>('request').amountSat,
          BigInt.from(5000),
        );
      },
    );

    test('an exact Liquid send passes the approved fee and amount, and a '
        'changed amount comes back typed', () async {
      wallet.core.fails(#liquidSendExact, CoreErrorKind.amountChanged);

      final sent = await wallet.liquid.sendOnchainExact(
        const SendRequest(
          chain: ChainId.liquid,
          destination: _lq,
          amountSat: 25000,
        ),
        maxFeeSat: 26,
        expectedAmountSat: 25000,
      );

      expect(
        sent.getLeft().toNullable()?.kind,
        ServiceFailureKind.amountChanged,
      );
      final call = wallet.core.callsTo(#liquidSendExact).single;
      expect(call.arg<BigInt>('maxFeeSat'), BigInt.from(26));
      expect(call.arg<BigInt>('expectedAmount'), BigInt.from(25000));
    });

    test(
      'a bounded Liquid send with an unknown outcome comes back typed',
      () async {
        wallet.core.fails(#liquidSendBounded, CoreErrorKind.submissionUnknown);

        final sent = await wallet.liquid.sendOnchainBounded(
          const SendRequest(
            chain: ChainId.liquid,
            destination: _lq,
            amountSat: 25000,
          ),
          maxFeeSat: 26,
        );

        expect(
          sent.getLeft().toNullable()?.kind,
          ServiceFailureKind.submissionUnknown,
        );
      },
    );
  });

  // A Dart timeout around a call that signs and broadcasts says nothing of
  // the broadcast: the app shows the outcome as unknown, and the core call
  // runs once, neither cancelled nor sent again.
  group('a Dart timeout of a broadcast', () {
    late FakeWallet wallet;
    final timeout = TimeoutException('no answer in time');

    setUp(() async => wallet = await FakeWallet.connect());
    tearDown(() => wallet.dispose());

    test('of a Bitcoin send reaches the app as submissionUnknown', () async {
      wallet.core.throws(#bitcoinConfirmSend, timeout);

      final sent = await wallet.repository
          .sendOnchainBitcoinPayment(
            PreparedOnchainBitcoinTransaction(
              draftId: 'btc-draft',
              destination: _btc,
              amount: BigInt.from(100000),
              networkFees: BigInt.from(150),
              drain: false,
            ),
          )
          .run();

      expect(
        sent.getLeft().toNullable()!.type,
        WalletErrorType.submissionUnknown,
      );
      expect(wallet.core.count(#bitcoinConfirmSend), 1);
    });

    test('of a Liquid send reaches the app as submissionUnknown', () async {
      wallet.core.throws(#liquidConfirmSend, timeout);

      final sent = await wallet.repository
          .sendL2BitcoinPayment(
            PreparedLayer2BitcoinTransaction(
              draftId: 'lq-draft',
              destination: _lq,
              amount: BigInt.from(25000),
              networkFees: BigInt.from(26),
              blockchain: Blockchain.liquid,
              drain: false,
            ),
          )
          .run();

      expect(
        sent.getLeft().toNullable()!.type,
        WalletErrorType.submissionUnknown,
      );
      expect(wallet.core.count(#liquidConfirmSend), 1);
    });

    for (final (name, member, call) in [
      (
        'a bounded Bitcoin send',
        #bitcoinSendBounded,
        (FakeWallet w) => w.bitcoin.sendOnchainBounded(
          const SendRequest(
            chain: ChainId.bitcoin,
            destination: _btc,
            amountSat: 5000,
          ),
          maxFeeSat: 141,
        ),
      ),
      (
        'a fee bump',
        #bitcoinConfirmFeeBump,
        (FakeWallet w) => w.bitcoin.confirmFeeBump('bump-draft'),
      ),
      (
        'a bounded Liquid send',
        #liquidSendBounded,
        (FakeWallet w) => w.liquid.sendOnchainBounded(
          const SendRequest(
            chain: ChainId.liquid,
            destination: _lq,
            amountSat: 25000,
          ),
          maxFeeSat: 26,
        ),
      ),
      (
        'an exact Liquid send',
        #liquidSendExact,
        (FakeWallet w) => w.liquid.sendOnchainExact(
          const SendRequest(
            chain: ChainId.liquid,
            destination: _lq,
            amountSat: 25000,
          ),
          maxFeeSat: 26,
          expectedAmountSat: 25000,
        ),
      ),
    ]) {
      test('of $name is submissionUnknown', () async {
        wallet.core.throws(member, timeout);

        final sent = await call(wallet);

        expect(
          sent.getLeft().toNullable()?.kind,
          ServiceFailureKind.submissionUnknown,
        );
        expect(wallet.core.count(member), 1);
      });
    }

    test('of a Pix withdrawal funding is uncertain', () async {
      wallet.core.throws(#liquidConfirmSend, timeout);

      final funded = await LiquidPixWithdrawalWallet(wallet.liquid).send(
        const PixFundingDraft(
          id: 'pix-draft',
          address: _lq,
          amountSats: 4689000000,
          networkFeeSats: 26,
        ),
      );

      expect(funded, isA<PixFundingUncertain>());
      expect(wallet.core.count(#liquidConfirmSend), 1);
    });

    group('over SideSwap', () {
      late CoreSideswapSession session;

      setUp(() {
        wallet.core.answer<void>(#sideswapConnect, (_) {});
        wallet.core.answer<void>(#sideswapStopQuote, (_) {});
        wallet.core.answer<void>(#sideswapCloseEvents, (_) {});
        session = CoreSideswapSession(
          core: Future.value(wallet.core),
          apiKey: 'key',
        );
      });

      test('of an asset swap is an unknown outcome', () async {
        wallet.core.throws(#sideswapExecuteSwap, timeout);
        final swaps = CoreSwapRepository(session: session);
        addTearDown(swaps.dispose);

        final swapped = await swaps.executeSwap(11).run();

        expect(swapped.getLeft().toNullable()!.outcomeUnknown, isTrue);
        expect(wallet.core.count(#sideswapExecuteSwap), 1);
      });

      for (final direction in PegDirection.values) {
        test('of a ${direction.name} funding is an unknown outcome', () async {
          wallet.core.throws(#pegExecute, timeout);
          final pegs = CorePegOrchestrator(
            session: session,
            walletId: Future.value('wallet-1'),
          );

          final funded = await pegs
              .execute(direction: direction, amountSat: BigInt.from(100000))
              .run();

          expect(funded.getLeft().toNullable(), isA<PegUnknownOutcome>());
          expect(wallet.core.count(#pegExecute), 1);
        });
      }
    });
  });

  // The money left: an error after the broadcast must not read as a failed
  // send, or the user sends again. The core keeps the events queued for the
  // next sync.
  test('a send stays sent when its events cannot be read after it', () async {
    final wallet = await FakeWallet.connect();
    addTearDown(wallet.dispose);
    wallet.core.returns(
      #bitcoinConfirmSend,
      broadcastDto(txid: 'btc-tx', destination: _btc, amountSat: 5000),
    );
    wallet.core.returns(
      #liquidConfirmSend,
      broadcastDto(
        txid: 'lq-tx',
        destination: _lq,
        amountSat: 5000,
        chain: ChainDto.liquid,
      ),
    );
    wallet.core.fails(#bitcoinTakeEvents, CoreErrorKind.invalidState);
    wallet.core.fails(#liquidTakeEvents, CoreErrorKind.invalidState);

    final btc = await wallet.bitcoin.sendDraft('btc-draft');
    final lq = await wallet.liquid.sendDraft('lq-draft');

    expect(btc.toNullable()?.txId, 'btc-tx');
    expect(lq.toNullable()?.txId, 'lq-tx');
  });

  test('a peg whose funding outcome is unknown stays unknown, not failed', () {
    final e = pegErrorFromCore(
      const CoreError(kind: CoreErrorKind.submissionUnknown, message: 'reset'),
    );
    expect(e, isA<PegUnknownOutcome>());
  });
}
