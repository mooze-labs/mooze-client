import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/fee_speed_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/partially_signed_transaction_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_onchain_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/send_outcome_unknown_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/transaction_sent_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/review_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';

import '../../../support/fake_prices.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';

const _btc = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';
const _reviewOnchain = '/send-funds/review-onchain';
const _reviewSimple = '/send-funds/review-simple';

/// The confirm signs the draft that the review showed, by its id. When the
/// core can no longer sign that draft as it is, nothing is signed and the
/// user goes back to the form to review again.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  /// The send form (its Review button) with the review on top, as Review
  /// leaves it: a Bitcoin send of 100 000 sats reviewed as `btc-draft-1`.
  Future<TestApp> reviewing(WidgetTester tester, FakeWallet wallet) async {
    wallet.balances[Asset.btc] = BigInt.from(1000000);
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: ReviewButton()),
      routes: [
        GoRoute(
          path: _reviewOnchain,
          builder: (_, _) => const ReviewOnchainTransactionScreen(),
        ),
      ],
      wallet: wallet,
      overrides: [
        seededPrices({Asset.btc: 500000}),
        currencySymbolProvider.overrideWithValue(r'R$'),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = Asset.btc;
        c.read(addressStateProvider.notifier).state = _btc;
        c.read(amountStateProvider.notifier).state = 100000;
        c.read(customFeeRateProvider.notifier).state = 2;
        c
            .read(preparedPsbtProvider.notifier)
            .state = PreparedOnchainBitcoinTransaction(
          draftId: 'btc-draft-1',
          destination: _btc,
          amount: BigInt.from(100000),
          networkFees: BigInt.from(150),
          drain: false,
        );
      },
    );
    await app
        .read(sendValidationControllerProvider.notifier)
        .validateTransaction();
    app.router.push(_reviewOnchain);
    await app.settle(tester);
    return app;
  }

  List<String> confirmed(FakeWallet wallet, Symbol member) => [
    for (final c in wallet.core.callsTo(member)) c.arg<String>('draftId'),
  ];

  for (final (kind, message) in [
    (CoreErrorKind.amountChanged, t.wallet_errors_amount_changed),
    (CoreErrorKind.feeLimitExceeded, t.wallet_errors_fee_changed),
    (CoreErrorKind.draftStale, t.wallet_errors_draft_stale),
  ]) {
    testWidgets('${kind.name}: back to the form, which says why, and the '
        'next review signs its own new draft', (tester) async {
      final wallet = await FakeWallet.connect();
      wallet.core.fails(#bitcoinConfirmSend, kind, once: true);
      wallet.core.returns(
        #bitcoinConfirmSend,
        broadcastDto(txid: 'btc-txid', destination: _btc, amountSat: 100000),
      );
      wallet.core.returns(
        #bitcoinPrepareSend,
        draftDto(
          id: 'btc-draft-2',
          destination: _btc,
          amountSat: 100000,
          feeSat: 300,
        ),
      );
      final app = await reviewing(tester, wallet);

      await slideToConfirm(tester);
      await app.settle(tester);

      expect(confirmed(wallet, #bitcoinConfirmSend), ['btc-draft-1']);
      expect(find.byType(ReviewOnchainTransactionScreen), findsNothing);
      expect(find.text(message), findsOneWidget);
      expect(find.byType(TransactionSentScreen), findsNothing);
      expect(find.byType(SendOutcomeUnknownScreen), findsNothing);

      // Review again: the wallet builds a new draft, and that one is signed.
      await tester.tap(find.text(t.wallet_send_review_transaction));
      await app.settle(tester);
      expect(find.byType(ReviewOnchainTransactionScreen), findsOneWidget);
      expect(app.read(preparedPsbtProvider)!.networkFees, BigInt.from(300));
      await slideToConfirm(tester);
      await app.settle(tester);

      expect(confirmed(wallet, #bitcoinConfirmSend), [
        'btc-draft-1',
        'btc-draft-2',
      ]);
      expect(find.byType(TransactionSentScreen), findsOneWidget);
      await app.close(tester);
    });
  }

  testWidgets('any other failure keeps the review on screen', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#bitcoinConfirmSend, CoreErrorKind.network);
    final app = await reviewing(tester, wallet);

    await slideToConfirm(tester);
    await app.settle(tester);

    expect(confirmed(wallet, #bitcoinConfirmSend), ['btc-draft-1']);
    expect(find.byType(ReviewOnchainTransactionScreen), findsOneWidget);
    expect(find.byType(TransactionSentScreen), findsNothing);
    await app.close(tester);
  });

  testWidgets('a Liquid review the core can no longer sign goes back to the '
      'form, which says why', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#liquidConfirmSend, CoreErrorKind.draftStale);
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: ReviewButton()),
      routes: [
        GoRoute(
          path: _reviewSimple,
          builder: (_, _) => const ReviewTransactionScreen(),
        ),
      ],
      wallet: wallet,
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
    // As Review does: the draft is built before the review opens.
    await app.read(psbtProvider.future);
    app.router.push(_reviewSimple);
    await app.settle(tester);

    await slideToConfirm(tester);
    await app.settle(tester);

    expect(confirmed(wallet, #liquidConfirmSend), ['lq-draft']);
    expect(wallet.core.count(#liquidSend), 0, reason: 'never unbounded');
    expect(find.byType(ReviewTransactionScreen), findsNothing);
    expect(find.text(t.wallet_errors_draft_stale), findsOneWidget);
    expect(find.text(t.wallet_send_tx_error_title), findsNothing);
    await app.close(tester);
  });

  test('only the outcomes where nothing was signed send the user back to '
      'review', () {
    const back = {
      WalletErrorType.amountChanged,
      WalletErrorType.feeLimitExceeded,
      WalletErrorType.draftStale,
    };
    for (final type in WalletErrorType.values) {
      expect(
        WalletError(type).needsNewReview,
        back.contains(type),
        reason: '$type',
      );
    }
  });
}
