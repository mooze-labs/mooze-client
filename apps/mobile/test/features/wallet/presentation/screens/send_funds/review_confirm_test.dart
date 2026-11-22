import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/sync/domain/sync_strategy.dart';
import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/partially_signed_transaction_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_onchain_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/transaction_sent_screen.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';

import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

const _btcDestination = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
const _lqDestination =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

final _priced = <Override>[
  seededPrices({Asset.btc: 500000}),
  currencySymbolProvider.overrideWithValue(r'R$'),
];

BroadcastResultDto _btcBroadcast(String txid) =>
    broadcastDto(txid: txid, destination: _btcDestination, amountSat: 100000);

BroadcastResultDto _lqBroadcast(String txid) => broadcastDto(
  txid: txid,
  destination: _lqDestination,
  amountSat: 25000,
  chain: ChainDto.liquid,
);

void main() {
  group('on-chain review', () {
    Future<TestApp> open(WidgetTester tester, FakeWallet wallet) => pumpApp(
      tester,
      home: const ReviewOnchainTransactionScreen(),
      wallet: wallet,
      overrides: _priced,
      before: (c) => c.read(preparedPsbtProvider.notifier).state =
          PreparedOnchainBitcoinTransaction(
            destination: _btcDestination,
            amount: BigInt.from(100000),
            networkFees: BigInt.from(150),
            drain: false,
          ),
    );

    testWidgets('the slide broadcasts the reviewed transaction once and '
        'shows it sent', (tester) async {
      final wallet = await FakeWallet.connect();
      wallet.core.returns(#bitcoinSend, _btcBroadcast('btc-txid'));
      final app = await open(tester, wallet);

      await slideToConfirm(tester);
      await app.settle(tester);

      final request = wallet.core
          .callsTo(#bitcoinSend)
          .single
          .arg<SendRequestDto>('request');
      expect(request.destination, _btcDestination);
      expect(request.amountSat, BigInt.from(100000));
      expect(find.byType(TransactionSentScreen), findsOneWidget);
      expect(wallet.sync.refreshes, contains(SyncStrategy.light));
      await app.close(tester);
    });

    testWidgets('a broadcast that fails is never shown as sent', (
      tester,
    ) async {
      final wallet = await FakeWallet.connect();
      wallet.core.fails(#bitcoinSend, CoreErrorKind.network);
      final app = await open(tester, wallet);

      await slideToConfirm(tester);
      await app.settle(tester);

      expect(wallet.core.count(#bitcoinSend), 1);
      expect(find.byType(TransactionSentScreen), findsNothing);
      expect(wallet.sync.refreshes, isEmpty);
      await app.close(tester);
    });

    testWidgets('while the broadcast is in flight, a second slide sends '
        'nothing', (tester) async {
      final wallet = await FakeWallet.connect();
      final broadcast = wallet.core.hold<BroadcastResultDto>(#bitcoinSend);
      final app = await open(tester, wallet);

      await slideToConfirm(tester);
      await app.settle(tester);
      expect(broadcast.waiting, 1);

      await slideToConfirm(tester);
      await app.settle(tester);
      expect(wallet.core.count(#bitcoinSend), 1);

      broadcast.release(_btcBroadcast('btc-txid'));
      await app.settle(tester);
      expect(find.byType(TransactionSentScreen), findsOneWidget);
      await app.close(tester);
    });
  });

  group('Liquid review', () {
    Future<TestApp> open(WidgetTester tester, FakeWallet wallet) => pumpApp(
      tester,
      home: const ReviewTransactionScreen(),
      wallet: wallet,
      overrides: [
        ..._priced,
        psbtProvider.overrideWith(
          (ref) async => Right(
            PreparedLayer2BitcoinTransaction(
              destination: _lqDestination,
              amount: BigInt.from(25000),
              networkFees: BigInt.from(26),
              blockchain: Blockchain.liquid,
              drain: false,
            ),
          ),
        ),
      ],
    );

    testWidgets('the slide broadcasts the reviewed transaction once and '
        'shows it sent', (tester) async {
      final wallet = await FakeWallet.connect();
      wallet.core.returns(#liquidSend, _lqBroadcast('lq-txid'));
      final app = await open(tester, wallet);
      await app.settle(tester);

      await slideToConfirm(tester);
      await app.settle(tester);

      final call = wallet.core.callsTo(#liquidSend).single;
      expect(call.arg<SendRequestDto>('request').destination, _lqDestination);
      expect(call.arg<SendRequestDto>('request').amountSat, BigInt.from(25000));
      expect(find.byType(TransactionSentScreen), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a broadcast that fails is never shown as sent', (
      tester,
    ) async {
      final wallet = await FakeWallet.connect();
      wallet.core.fails(#liquidSend, CoreErrorKind.timeout);
      final app = await open(tester, wallet);
      await app.settle(tester);

      await slideToConfirm(tester);
      await app.settle(tester);

      expect(wallet.core.count(#liquidSend), 1);
      expect(find.byType(TransactionSentScreen), findsNothing);
      await app.close(tester);
    });

    testWidgets('while the broadcast is in flight, a second slide sends '
        'nothing', (tester) async {
      final wallet = await FakeWallet.connect();
      final broadcast = wallet.core.hold<BroadcastResultDto>(#liquidSend);
      final app = await open(tester, wallet);
      await app.settle(tester);

      await slideToConfirm(tester);
      await app.settle(tester);
      expect(broadcast.waiting, 1);

      await slideToConfirm(tester);
      await app.settle(tester);
      expect(wallet.core.count(#liquidSend), 1);

      broadcast.release(_lqBroadcast('lq-txid'));
      await app.settle(tester);
      expect(find.byType(TransactionSentScreen), findsOneWidget);
      await app.close(tester);
    });
  });
}
