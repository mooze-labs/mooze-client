import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';

import 'fake_wallet.dart';

const _btcDestination = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
const _lqDestination =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

PreparedOnchainBitcoinTransaction _btcSend() =>
    PreparedOnchainBitcoinTransaction(
      destination: _btcDestination,
      amount: BigInt.from(100000),
      networkFees: BigInt.from(150),
      drain: false,
    );

PreparedLayer2BitcoinTransaction _liquidSend() =>
    PreparedLayer2BitcoinTransaction(
      destination: _lqDestination,
      amount: BigInt.from(25000),
      networkFees: BigInt.from(26),
      blockchain: Blockchain.liquid,
      drain: false,
    );

void main() {
  late FakeWallet wallet;

  setUp(() async => wallet = await FakeWallet.connect());
  tearDown(() => wallet.dispose());

  test('both chains connect through the core with the wallet mnemonic', () {
    expect(wallet.bitcoin.currentState.isOperational, isTrue);
    expect(wallet.liquid.currentState.isOperational, isTrue);
    for (final m in [#bitcoinConnect, #liquidConnect]) {
      expect(
        wallet.core.callsTo(m).single.arg<String>('mnemonic'),
        FakeWallet.testMnemonic,
      );
    }
  });

  test('a Bitcoin send reaches the core once, with the reviewed destination '
      'and amount, and comes back as the broadcast transaction', () async {
    wallet.core.returns(
      #bitcoinSend,
      broadcastDto(
        txid: 'btc-txid',
        destination: _btcDestination,
        amountSat: 100000,
      ),
    );

    final sent = await wallet.repository
        .sendOnchainBitcoinPayment(_btcSend())
        .run();

    expect(sent.getRight().toNullable()?.id, 'btc-txid');
    final request = wallet.core
        .callsTo(#bitcoinSend)
        .single
        .arg<SendRequestDto>('request');
    expect(request.destination, _btcDestination);
    expect(request.amountSat, BigInt.from(100000));
    expect(request.drain, isFalse);
  });

  for (final kind in CoreErrorKind.values) {
    test('a Bitcoin broadcast failing with ${kind.name} comes back as a '
        'wallet error, after one broadcast', () async {
      wallet.core.fails(#bitcoinSend, kind);

      final sent = await wallet.repository
          .sendOnchainBitcoinPayment(_btcSend())
          .run();

      expect(sent.isLeft(), isTrue);
      expect(wallet.core.count(#bitcoinSend), 1);
    });
  }

  test('a held broadcast keeps the send open until the core answers', () async {
    final broadcast = wallet.core.hold<BroadcastResultDto>(#bitcoinSend);
    var done = false;
    final sending = wallet.repository
        .sendOnchainBitcoinPayment(_btcSend())
        .run()
        .whenComplete(() => done = true);

    await broadcast.arrived;
    await pumpEventQueue();
    expect(done, isFalse);

    broadcast.release(
      broadcastDto(
        txid: 'late-txid',
        destination: _btcDestination,
        amountSat: 100000,
      ),
    );
    final sent = await sending;
    expect(sent.getRight().toNullable()?.id, 'late-txid');
  });

  test('a Liquid send reads the mnemonic from the credential store and '
      'reaches the core once', () async {
    wallet.core.returns(
      #liquidSend,
      broadcastDto(
        txid: 'lq-txid',
        destination: _lqDestination,
        amountSat: 25000,
        chain: ChainDto.liquid,
      ),
    );

    final sent = await wallet.repository
        .sendL2BitcoinPayment(_liquidSend())
        .run();

    expect(sent.getRight().toNullable()?.id, 'lq-txid');
    final call = wallet.core.callsTo(#liquidSend).single;
    expect(call.arg<String>('mnemonic'), FakeWallet.testMnemonic);
    expect(call.arg<SendRequestDto>('request').amountSat, BigInt.from(25000));
  });

  test('a Liquid broadcast that times out comes back as a wallet error, '
      'after one broadcast', () async {
    wallet.core.fails(#liquidSend, CoreErrorKind.timeout);

    final sent = await wallet.repository
        .sendL2BitcoinPayment(_liquidSend())
        .run();

    expect(sent.isLeft(), isTrue);
    expect(wallet.core.count(#liquidSend), 1);
  });

  test(
    'the wallet answers only what the test or an empty wallet scripted',
    () async {
      await wallet.repository.getBalance().run();
      expect(wallet.core.unscripted, isEmpty);
    },
  );
}
