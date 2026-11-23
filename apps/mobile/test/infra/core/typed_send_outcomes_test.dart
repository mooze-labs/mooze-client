import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/send_request.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/features/swap/data/repositories/core_peg_orchestrator.dart';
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

  test('a peg whose funding outcome is unknown stays unknown, not failed', () {
    final e = pegErrorFromCore(
      const CoreError(kind: CoreErrorKind.submissionUnknown, message: 'reset'),
    );
    expect(e, isA<PegUnknownOutcome>());
  });
}
