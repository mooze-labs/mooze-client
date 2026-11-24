import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/partially_signed_transaction_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_onchain_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/transaction_sent_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

const _btc = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

OutgoingOperationDto _op(
  OperationStateDto state, {
  ChainDto wallet = ChainDto.bitcoin,
}) => OutgoingOperationDto(
  localId: 'op-1',
  kind: wallet == ChainDto.bitcoin
      ? OperationKindDto.btcSend
      : OperationKindDto.liquidSend,
  wallet: wallet,
  state: state,
  blocks: [if (state == OperationStateDto.unknown) SpendKindDto.send],
  createdAtMs: BigInt.from(1700000000000),
  destination: wallet == ChainDto.bitcoin ? _btc : _lq,
  amountSat: BigInt.from(100000),
  feeSat: BigInt.from(150),
  txid: 'tx-1',
);

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  Future<TestApp> openOnchain(WidgetTester tester, FakeWallet wallet) =>
      pumpApp(
        tester,
        home: const ReviewOnchainTransactionScreen(),
        wallet: wallet,
        stubs: const ['/send-asset', '/home'],
        overrides: [
          seededPrices({Asset.btc: 500000}),
        ],
        before: (c) => c.read(preparedPsbtProvider.notifier).state =
            PreparedOnchainBitcoinTransaction(
              draftId: 'btc-draft',
              destination: _btc,
              amount: BigInt.from(100000),
              networkFees: BigInt.from(150),
              drain: false,
            ),
      );

  /// A send whose broadcast may have reached the network.
  Future<(FakeWallet, TestApp)> unknownOnchain(WidgetTester tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#bitcoinConfirmSend, CoreErrorKind.submissionUnknown);
    final app = await openOnchain(tester, wallet);
    await app.settle(tester);
    wallet.core.returns(#opsList, [_op(OperationStateDto.unknown)]);
    await slideToConfirm(tester);
    await app.settle(tester);
    return (wallet, app);
  }

  testWidgets('a send whose outcome is unknown says not to send again, and '
      'offers no try again', (tester) async {
    final (wallet, app) = await unknownOnchain(tester);

    expect(wallet.core.count(#bitcoinConfirmSend), 1);
    expect(find.text(t.ops_unknown_body), findsOneWidget);
    expect(find.text(t.ops_check_status), findsOneWidget);
    expect(find.text(t.send_unknown_rebroadcast), findsOneWidget);
    expect(find.text(t.send_not_sent_retry), findsNothing);
    expect(find.byType(TransactionSentScreen), findsNothing);
    await app.close(tester);
  });

  testWidgets('a send that times out in Dart is unknown, never a failure, '
      'and is not sent again', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.throws(
      #bitcoinConfirmSend,
      TimeoutException('no answer in time'),
    );
    final app = await openOnchain(tester, wallet);
    await app.settle(tester);
    wallet.core.returns(#opsList, [_op(OperationStateDto.unknown)]);

    await slideToConfirm(tester);
    await app.settle(tester);

    expect(find.text(t.ops_unknown_body), findsOneWidget);
    expect(find.text(t.send_not_sent_retry), findsNothing);
    expect(wallet.core.count(#bitcoinConfirmSend), 1);
    await app.close(tester);
  });

  testWidgets('Check status: once the core finds the transaction, the '
      'payment shows as sent', (tester) async {
    final (wallet, app) = await unknownOnchain(tester);
    wallet.core.returns(#opsCheck, const <OutgoingOperationDto>[]);
    wallet.core.returns(#opsList, [_op(OperationStateDto.succeeded)]);

    await tester.tap(find.text(t.ops_check_status));
    await app.settle(tester);

    expect(
      wallet.core.callsTo(#opsCheck).single.arg<ChainDto>('wallet'),
      ChainDto.bitcoin,
    );
    expect(find.byType(TransactionSentScreen), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('Check status: proven not sent, a new send is offered with '
      'the form filled in again', (tester) async {
    final (wallet, app) = await unknownOnchain(tester);
    wallet.core.returns(#opsCheck, const <OutgoingOperationDto>[]);
    wallet.core.returns(#opsList, [_op(OperationStateDto.notSent)]);

    await tester.tap(find.text(t.ops_check_status));
    await app.settle(tester);
    expect(find.text(t.send_not_sent_title), findsOneWidget);

    await tester.tap(find.text(t.send_not_sent_retry));
    await app.settle(tester);

    expect(app.stubs.locations, ['/send-asset']);
    expect(app.read(addressStateProvider), _btc);
    expect(app.read(amountStateProvider), 100000);
    expect(
      wallet.core.count(#bitcoinConfirmSend),
      1,
      reason: 'nothing sent yet',
    );
    await app.close(tester);
  });

  testWidgets('Rebroadcast sends the same operation again, never a new one', (
    tester,
  ) async {
    final (wallet, app) = await unknownOnchain(tester);
    wallet.core.returns(#opsRebroadcast, _op(OperationStateDto.submitted));
    wallet.core.returns(#opsList, [_op(OperationStateDto.submitted)]);

    await tester.tap(find.text(t.send_unknown_rebroadcast));
    await app.settle(tester);

    expect(
      wallet.core.callsTo(#opsRebroadcast).single.arg<String>('localId'),
      'op-1',
    );
    expect(wallet.core.count(#bitcoinConfirmSend), 1);
    expect(find.byType(TransactionSentScreen), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('leaving goes home, not back to the review', (tester) async {
    final (_, app) = await unknownOnchain(tester);

    await tester.tap(find.text(t.send_unknown_home));
    await app.settle(tester);

    expect(app.stubs.locations, ['/home']);
    await app.close(tester);
  });

  testWidgets('a Liquid send whose outcome is unknown says not to send again', (
    tester,
  ) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#liquidConfirmSend, CoreErrorKind.submissionUnknown);
    final app = await pumpApp(
      tester,
      home: const ReviewTransactionScreen(),
      wallet: wallet,
      stubs: const ['/home'],
      overrides: [
        seededPrices({Asset.btc: 500000}),
        psbtProvider.overrideWith(
          (ref) async => Right(
            PreparedLayer2BitcoinTransaction(
              draftId: 'lq-draft',
              destination: _lq,
              amount: BigInt.from(25000),
              networkFees: BigInt.from(26),
              blockchain: Blockchain.liquid,
              drain: false,
            ),
          ),
        ),
      ],
    );
    await app.settle(tester);
    wallet.core.returns(#opsList, [
      _op(OperationStateDto.unknown, wallet: ChainDto.liquid),
    ]);

    await slideToConfirm(tester);
    await app.settle(tester);

    expect(wallet.core.count(#liquidConfirmSend), 1);
    expect(find.text(t.ops_unknown_body), findsOneWidget);
    expect(find.text(t.wallet_send_tx_error_title), findsNothing);
    await app.close(tester);
  });

  testWidgets('a plain failure still shows its error, with nothing about an '
      'unknown outcome', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#bitcoinConfirmSend, CoreErrorKind.invalidInput);
    final app = await openOnchain(tester, wallet);
    await app.settle(tester);

    await slideToConfirm(tester);
    await app.settle(tester);

    expect(find.text(t.ops_unknown_body), findsNothing);
    expect(find.byType(TransactionSentScreen), findsNothing);
    await app.close(tester);
  });
}
