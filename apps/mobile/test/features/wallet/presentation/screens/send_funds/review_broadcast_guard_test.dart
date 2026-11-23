import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_onchain_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/transaction_sent_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_outcome_listener.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../../../support/fake_mooze_core.dart';
import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

const _btc = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';

BroadcastResultDto _sent() =>
    broadcastDto(txid: 'btc-txid', destination: _btc, amountSat: 100000);

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  /// The review on top of home, with its broadcast held in flight.
  Future<(FakeWallet, TestApp, HeldCalls<BroadcastResultDto>)> confirming(
    WidgetTester tester, {
    GlobalKey<NavigatorState>? navigatorKey,
    Widget Function(Widget app)? around,
  }) async {
    final wallet = await FakeWallet.connect();
    final broadcast = wallet.core.hold<BroadcastResultDto>(#bitcoinConfirmSend);
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: Text('home')),
      routes: [
        GoRoute(
          path: '/review',
          builder: (_, _) => const ReviewOnchainTransactionScreen(),
        ),
      ],
      wallet: wallet,
      navigatorKey: navigatorKey,
      around: around,
      overrides: [
        seededPrices({Asset.btc: 500000}),
      ],
      before: (c) {
        c.read(amountStateProvider.notifier).state = 100000;
        c
            .read(preparedPsbtProvider.notifier)
            .state = PreparedOnchainBitcoinTransaction(
          draftId: 'btc-draft',
          destination: _btc,
          amount: BigInt.from(100000),
          networkFees: BigInt.from(150),
          drain: false,
        );
      },
    );
    app.router.push('/review');
    await app.settle(tester);
    await slideToConfirm(tester);
    await app.settle(tester);
    expect(broadcast.waiting, 1);
    return (wallet, app, broadcast);
  }

  testWidgets('while the broadcast runs, back leaves the review in place', (
    tester,
  ) async {
    final (_, app, broadcast) = await confirming(tester);

    await tester.binding.handlePopRoute();
    await app.settle(tester);

    expect(find.byType(ReviewOnchainTransactionScreen), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);

    broadcast.release(_sent());
    await app.settle(tester);
    expect(find.byType(TransactionSentScreen), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a send that ends after its review was removed still shows as '
      'sent, and the form is cleared', (tester) async {
    final key = GlobalKey<NavigatorState>();
    final (wallet, app, broadcast) = await confirming(
      tester,
      navigatorKey: key,
      around: (child) => SendOutcomeListener(navigatorKey: key, child: child),
    );

    // The system takes the review away while the broadcast runs.
    app.router.go('/');
    await app.settle(tester);
    expect(find.byType(ReviewOnchainTransactionScreen), findsNothing);

    broadcast.release(_sent());
    await app.settle(tester);

    expect(find.byType(TransactionSentScreen), findsOneWidget);
    expect(app.read(amountStateProvider), 0);
    expect(wallet.core.count(#bitcoinConfirmSend), 1);
    await app.close(tester);
  });

  testWidgets('an unknown outcome after the review was removed still says '
      'not to send again', (tester) async {
    final key = GlobalKey<NavigatorState>();
    final (wallet, app, broadcast) = await confirming(
      tester,
      navigatorKey: key,
      around: (child) => SendOutcomeListener(navigatorKey: key, child: child),
    );
    wallet.core.returns(#opsList, const <OutgoingOperationDto>[]);

    app.router.go('/');
    await app.settle(tester);
    broadcast.fail(CoreErrorKind.submissionUnknown);
    await app.settle(tester);

    expect(find.text(t.ops_unknown_body), findsOneWidget);
    expect(find.byType(TransactionSentScreen), findsNothing);
    await app.close(tester);
  });

  testWidgets('with the review still there, the outcome shows once', (
    tester,
  ) async {
    final key = GlobalKey<NavigatorState>();
    final (_, app, broadcast) = await confirming(
      tester,
      navigatorKey: key,
      around: (child) => SendOutcomeListener(navigatorKey: key, child: child),
    );

    broadcast.release(_sent());
    await app.settle(tester);

    // Counted offstage too: a second sent screen would hide the first.
    expect(
      find.byType(TransactionSentScreen, skipOffstage: false),
      findsOneWidget,
    );
    await app.close(tester);
  });
}
