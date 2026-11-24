import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/fee_bump.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/screens/transaction_detail_screen.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/in_card_action_button.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/fee_bump/speed_up_transaction_screen.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../../../infra/core/core_test_fixtures.dart' show txDto;
import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

const _payee = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';

FeeBumpQuoteDto _quoteDto({int changeSat = 69718, double? max = 499.1}) =>
    FeeBumpQuoteDto(
      txid: 'original',
      destination: _payee,
      amountSat: BigInt.from(30000),
      feeSat: BigInt.from(282),
      vsize: BigInt.from(141),
      feeRateSatPerVbyte: 2,
      minFeeRateSatPerVbyte: 3,
      changeSat: BigInt.from(changeSat),
      maxFeeRateSatPerVbyte: max,
    );

FeeBumpQuote _quote({int changeSat = 69718, double? max = 499.1}) =>
    FeeBumpQuote(
      txid: 'original',
      destination: _payee,
      amountSat: 30000,
      feeSat: 282,
      vsize: 141,
      feeRateSatPerVByte: 2,
      minFeeRateSatPerVByte: 3,
      changeSat: changeSat,
      maxFeeRateSatPerVByte: max,
    );

FeeBumpDraftDto _draftDto(double rate) => FeeBumpDraftDto(
  draftId: 'bump-draft',
  replacesTxid: 'original',
  destination: _payee,
  amountSat: BigInt.from(30000),
  originalFeeSat: BigInt.from(282),
  feeSat: BigInt.from(1410),
  feeRateSatPerVbyte: rate,
  inputs: const ['coin:0'],
  expiresAtMs: BigInt.from(1700000600000),
);

BroadcastResultDto _sent() => BroadcastResultDto(
  chain: ChainDto.bitcoin,
  txId: 'bump',
  transaction: txDto(
    id: 'bump',
    direction: DirectionDto.outgoing,
    amountSat: 30000,
    feeSat: 1410,
  ),
  feePaidSat: BigInt.from(1410),
);

OutgoingOperationDto _unknownPayment() => OutgoingOperationDto(
  localId: 'op-1',
  kind: OperationKindDto.btcSend,
  wallet: ChainDto.bitcoin,
  state: OperationStateDto.unknown,
  blocks: const [SpendKindDto.send],
  createdAtMs: BigInt.from(1700000000000),
  destination: _payee,
  amountSat: BigInt.from(1000),
  feeSat: BigInt.from(150),
  txid: 'other',
);

/// A peg-in deposit whose broadcast has no answer: it blocks peg-ins.
OutgoingOperationDto _unknownPegIn() => OutgoingOperationDto(
  localId: 'op-2',
  kind: OperationKindDto.pegIn,
  wallet: ChainDto.bitcoin,
  state: OperationStateDto.unknown,
  blocks: const [SpendKindDto.pegIn],
  createdAtMs: BigInt.from(1700000000000),
  destination: _payee,
  amountSat: BigInt.from(50000),
  feeSat: BigInt.from(150),
  txid: 'peg',
);

Transaction _tx({
  Blockchain blockchain = Blockchain.bitcoin,
  TransactionType type = TransactionType.send,
  TransactionStatus status = TransactionStatus.pending,
}) => Transaction(
  id: 'original',
  amount: BigInt.from(30000),
  blockchain: blockchain,
  asset: blockchain == Blockchain.bitcoin ? Asset.btc : Asset.lbtc,
  type: type,
  status: status,
  createdAt: DateTime(2026, 11, 23, 10),
);

/// The rates of the fee sources: Economic 2, Normal 4, Fast [fast].
BitcoinFeeEstimate _rates({int fast = 10}) => BitcoinFeeEstimate(
  lowFeeSatPerVByte: 2,
  mediumFeeSatPerVByte: 4,
  fastFeeSatPerVByte: fast,
  feeByBlockTarget: const {},
);

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  group('the Speed up action of the transaction details', () {
    Future<TestApp> openDetails(
      WidgetTester tester,
      FakeWallet wallet,
      Transaction tx,
    ) async {
      final app = await pumpApp(
        tester,
        home: TransactionDetailScreen(transaction: tx),
        wallet: wallet,
        overrides: [
          seededPrices({Asset.btc: 500000}),
        ],
      );
      await app.settle(tester);
      return app;
    }

    final speedUp = find.widgetWithText(
      InCardActionButton,
      t.tx_speed_up_action,
    );

    testWidgets('shows on an unconfirmed Bitcoin send the core can bump', (
      tester,
    ) async {
      final wallet = await FakeWallet.connect();
      wallet.core.returns(#bitcoinFeeBumpQuote, _quoteDto());

      final app = await openDetails(tester, wallet, _tx());

      expect(speedUp, findsOneWidget);
      expect(
        wallet.core.callsTo(#bitcoinFeeBumpQuote).single.arg<String>('txid'),
        'original',
      );
      await app.close(tester);
    });

    // The core refuses a send that does not signal replaceability (or
    // spends a coin of another wallet, or funds a peg-in): no action.
    testWidgets('hides on a send the core does not bump', (tester) async {
      final wallet = await FakeWallet.connect();
      wallet.core.fails(
        #bitcoinFeeBumpQuote,
        CoreErrorKind.feeBumpRefused,
        message: 'fee bump refused: not_replaceable',
      );

      final app = await openDetails(tester, wallet, _tx());

      expect(wallet.core.count(#bitcoinFeeBumpQuote), 1);
      expect(speedUp, findsNothing);
      expect(find.text(t.tx_speed_up_action), findsNothing);
      await app.close(tester);
    });

    testWidgets('never shows on a confirmed send, a receive, or a Liquid '
        'send, and does not ask the core', (tester) async {
      for (final tx in [
        _tx(status: TransactionStatus.confirmed),
        _tx(type: TransactionType.receive),
        _tx(blockchain: Blockchain.liquid),
        _tx(status: TransactionStatus.replaced),
      ]) {
        // A wallet per screen: closing the app disposes its wallet.
        final wallet = await FakeWallet.connect();
        wallet.core.returns(#bitcoinFeeBumpQuote, _quoteDto());

        final app = await openDetails(tester, wallet, tx);

        expect(speedUp, findsNothing, reason: '$tx');
        expect(wallet.core.count(#bitcoinFeeBumpQuote), 0, reason: '$tx');
        await app.close(tester);
      }
    });

    testWidgets('is off while a payment of the wallet has an unknown '
        'outcome', (tester) async {
      final wallet = await FakeWallet.connect();
      wallet.core.returns(#bitcoinFeeBumpQuote, _quoteDto());
      wallet.core.returns(#opsList, [_unknownPayment()]);

      final app = await openDetails(tester, wallet, _tx());

      expect(speedUp, findsOneWidget);
      expect(find.text(t.tx_speed_up_blocked), findsOneWidget);
      await tester.ensureVisible(speedUp);
      await tester.tap(speedUp);
      await app.settle(tester);
      expect(find.byType(SpeedUpTransactionScreen), findsNothing);
      await app.close(tester);
    });

    testWidgets('stays on while only a peg-in has an unknown outcome: a '
        'bump is a send', (tester) async {
      final wallet = await FakeWallet.connect();
      wallet.core.returns(#bitcoinFeeBumpQuote, _quoteDto());
      wallet.core.returns(#opsList, [_unknownPegIn()]);

      final app = await openDetails(tester, wallet, _tx());

      expect(find.text(t.tx_speed_up_blocked), findsNothing);
      await tester.ensureVisible(speedUp);
      await tester.tap(speedUp);
      await app.settle(tester);
      expect(find.byType(SpeedUpTransactionScreen), findsOneWidget);
      expect(find.text(t.speed_up_pending_operation), findsNothing);
      await app.close(tester);
    });

    testWidgets('opens the speed-up of that transaction', (tester) async {
      final wallet = await FakeWallet.connect();
      wallet.core.returns(#bitcoinFeeBumpQuote, _quoteDto());
      final app = await openDetails(tester, wallet, _tx());

      await tester.ensureVisible(speedUp);
      await tester.tap(speedUp);
      await app.settle(tester);

      final screen = tester.widget<SpeedUpTransactionScreen>(
        find.byType(SpeedUpTransactionScreen),
      );
      expect(screen.quote.txid, 'original');
      await app.close(tester);
    });

    // A send that a bump replaced reads replaced: not failed, and not a
    // second payment.
    testWidgets('a replaced send reads replaced and moved no money', (
      tester,
    ) async {
      final wallet = await FakeWallet.connect();
      final app = await openDetails(
        tester,
        wallet,
        _tx(status: TransactionStatus.replaced),
      );

      expect(find.text(t.tx_status_replaced_fem), findsWidgets);
      expect(find.text(t.tx_detail_replaced_note), findsOneWidget);
      expect(find.text(t.tx_status_failed_processed), findsNothing);
      expect(find.text(t.tx_status_failed), findsNothing);
      await app.close(tester);
    });
  });

  group('the speed-up screen', () {
    Future<(FakeWallet, TestApp)> openSpeedUp(
      WidgetTester tester, {
      FeeBumpQuote? quote,
      BitcoinFeeEstimate? rates,
    }) async {
      final wallet = await FakeWallet.connect();
      final estimate = rates ?? _rates();
      final app = await pumpApp(
        tester,
        home: SpeedUpTransactionScreen(quote: quote ?? _quote()),
        wallet: wallet,
        stubs: const ['/home'],
        overrides: [
          seededPrices({Asset.btc: 500000}),
          bitcoinFeeEstimateProvider.overrideWith((ref) async => estimate),
        ],
      );
      await app.settle(tester);
      return (wallet, app);
    }

    Future<void> review(WidgetTester tester, TestApp app) async {
      await tester.tap(find.text(t.speed_up_review));
      await app.settle(tester);
    }

    // The user confirms the fee the core built, and the slide signs that
    // draft and no other.
    testWidgets('reviews the bump the core built and confirms that draft', (
      tester,
    ) async {
      final (wallet, app) = await openSpeedUp(tester);
      wallet.core.answer<FeeBumpDraftDto>(
        #bitcoinPrepareFeeBump,
        (call) => _draftDto(call.arg<double>('feeRateSatPerVbyte')),
      );
      wallet.core.returns(#bitcoinConfirmFeeBump, _sent());

      await review(tester, app);

      final prepared = wallet.core.callsTo(#bitcoinPrepareFeeBump).single;
      expect(prepared.arg<String>('txid'), 'original');
      expect(prepared.arg<double>('feeRateSatPerVbyte'), 10);
      expect(find.text('1.410 sats'), findsOneWidget);
      expect(find.text('+1.128 sats'), findsOneWidget);
      expect(wallet.core.count(#bitcoinConfirmFeeBump), 0);

      await slideToConfirm(tester);
      await app.settle(tester);

      final confirmed = wallet.core.callsTo(#bitcoinConfirmFeeBump).single;
      expect(confirmed.arg<String>('draftId'), 'bump-draft');
      expect(find.text(t.speed_up_sent_title), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a rate below the minimum is not reviewed; the notice offers '
        'the minimum', (tester) async {
      final (wallet, app) = await openSpeedUp(tester, rates: _rates(fast: 2));
      wallet.core.answer<FeeBumpDraftDto>(
        #bitcoinPrepareFeeBump,
        (call) => _draftDto(call.arg<double>('feeRateSatPerVbyte')),
      );

      expect(find.text(t.speed_up_rate_too_low('3')), findsOneWidget);
      await review(tester, app);
      expect(wallet.core.count(#bitcoinPrepareFeeBump), 0);

      final useMinimum = find.text(t.speed_up_use_rate('3'));
      await tester.ensureVisible(useMinimum);
      await tester.pump();
      await tester.tap(useMinimum);
      await app.settle(tester);
      await review(tester, app);

      final prepared = wallet.core.callsTo(#bitcoinPrepareFeeBump).single;
      expect(prepared.arg<double>('feeRateSatPerVbyte'), 3);
      await app.close(tester);
    });

    testWidgets('a rate the change cannot pay is not reviewed', (tester) async {
      final (wallet, app) = await openSpeedUp(
        tester,
        quote: _quote(changeSat: 600, max: 6.2),
      );

      expect(find.text(t.speed_up_change_too_small('6,2')), findsOneWidget);
      await review(tester, app);

      expect(wallet.core.count(#bitcoinPrepareFeeBump), 0);
      await app.close(tester);
    });

    testWidgets('a send without change says why and offers no review', (
      tester,
    ) async {
      final (wallet, app) = await openSpeedUp(
        tester,
        quote: _quote(changeSat: 0, max: null),
      );

      expect(find.text(t.speed_up_no_change), findsOneWidget);
      await review(tester, app);

      expect(wallet.core.count(#bitcoinPrepareFeeBump), 0);
      await app.close(tester);
    });

    // It may have reached the network: the outcome screen checks it, and
    // nothing here sends it again.
    testWidgets('an unknown outcome opens the outcome screen and sends '
        'nothing again', (tester) async {
      final (wallet, app) = await openSpeedUp(tester);
      wallet.core.returns(#bitcoinPrepareFeeBump, _draftDto(10));
      wallet.core.fails(
        #bitcoinConfirmFeeBump,
        CoreErrorKind.submissionUnknown,
      );
      await review(tester, app);

      await slideToConfirm(tester);
      await app.settle(tester);

      expect(find.text(t.ops_unknown_body), findsOneWidget);
      expect(find.text(t.speed_up_sent_title), findsNothing);
      expect(wallet.core.count(#bitcoinConfirmFeeBump), 1);
      await app.close(tester);
    });

    testWidgets('a refused or stale confirm says why and goes back to the '
        'rate', (tester) async {
      final (wallet, app) = await openSpeedUp(tester);
      wallet.core.returns(#bitcoinPrepareFeeBump, _draftDto(10));
      wallet.core.fails(
        #bitcoinConfirmFeeBump,
        CoreErrorKind.feeBumpRefused,
        message: 'fee bump refused: operation_pending',
        once: true,
      );
      wallet.core.fails(#bitcoinConfirmFeeBump, CoreErrorKind.draftStale);

      await review(tester, app);
      await slideToConfirm(tester);
      await app.settle(tester);
      expect(find.text(t.speed_up_pending_operation), findsOneWidget);
      expect(find.text(t.speed_up_review), findsOneWidget);

      await review(tester, app);
      await slideToConfirm(tester);
      await app.settle(tester);
      expect(find.text(t.speed_up_review_again), findsOneWidget);
      expect(wallet.core.count(#bitcoinConfirmFeeBump), 2);
      await app.close(tester);
    });

    testWidgets('stays off while a payment has an unknown outcome', (
      tester,
    ) async {
      final wallet = await FakeWallet.connect();
      wallet.core.returns(#opsList, [_unknownPayment()]);
      final app = await pumpApp(
        tester,
        home: SpeedUpTransactionScreen(quote: _quote()),
        wallet: wallet,
        overrides: [
          bitcoinFeeEstimateProvider.overrideWith((ref) async => _rates()),
        ],
      );
      await app.settle(tester);

      expect(find.text(t.speed_up_pending_operation), findsOneWidget);
      await review(tester, app);

      expect(wallet.core.count(#bitcoinPrepareFeeBump), 0);
      await app.close(tester);
    });
  });
}
