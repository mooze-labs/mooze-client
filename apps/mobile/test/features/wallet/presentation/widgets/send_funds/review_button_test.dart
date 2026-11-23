import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/features/settings/presentation/providers/advanced_settings_provider.dart';
import 'package:mooze_mobile/features/wallet/data/providers/wallet_backend_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/data/services/bitcoin_fee_service.dart';
import 'package:mooze_mobile/features/wallet/domain/interfaces/fee_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/fee_speed_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_onchain_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/fee_speed_selection_widget.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/review_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';

import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

const _btcDestination = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
const _reviewOnchain = '/send-funds/review-onchain';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  /// A Bitcoin send of 100 000 sats at 2 sat/vB from a wallet of 1 000 000.
  /// With [customRate] null, the send takes the Normal rate of the fee
  /// sources, with Blockstream and BitGo down: only the wallet's backend
  /// can answer.
  Future<TestApp> open(
    WidgetTester tester,
    FakeWallet wallet, {
    double? customRate = 2,
  }) async {
    wallet.balances[Asset.btc] = BigInt.from(1000000);
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: ReviewButton()),
      wallet: wallet,
      stubs: const [_reviewOnchain],
      overrides: [
        seededPrices({Asset.btc: 500000}),
        currencySymbolProvider.overrideWithValue(r'R$'),
        bitcoinFeeServiceProvider.overrideWith(
          (ref) => BitcoinFeeService(
            providers: [
              _Down(),
              _Down(),
              WalletBackendFeeProvider(
                () => ref.read(v2.bitcoinWalletServiceProvider),
              ),
            ],
          ),
        ),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = Asset.btc;
        c.read(addressStateProvider.notifier).state = _btcDestination;
        c.read(amountStateProvider.notifier).state = 100000;
        c.read(customFeeRateProvider.notifier).state = customRate;
      },
    );
    await app
        .read(sendValidationControllerProvider.notifier)
        .validateTransaction();
    await tester.pump();
    return app;
  }

  testWidgets('Review builds the transaction on the wallet and opens the '
      'on-chain review with it', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.returns(
      #bitcoinPrepareSend,
      draftDto(
        id: 'draft-1',
        destination: _btcDestination,
        amountSat: 100000,
        feeSat: 282,
      ),
    );
    final app = await open(tester, wallet);

    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);

    final request = wallet.core
        .callsTo(#bitcoinPrepareSend)
        .last
        .arg<SendRequestDto>('request');
    expect(request.destination, _btcDestination);
    expect(request.amountSat, BigInt.from(100000));
    expect(request.feeRateOverrideSatPerVbyte, 2);
    expect(app.stubs.locations, [_reviewOnchain]);
    final prepared = app.read(preparedPsbtProvider)!;
    expect(prepared.destination, _btcDestination);
    expect(prepared.satoshi, BigInt.from(100000));
    expect(prepared.networkFees, BigInt.from(282));
    expect(prepared.draftId, 'draft-1');
    expect(wallet.core.count(#bitcoinConfirmSend), 0);
    await app.close(tester);
  });

  testWidgets('a build that fails shows its error and opens no review', (
    tester,
  ) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#bitcoinPrepareSend, CoreErrorKind.network);
    final app = await open(tester, wallet);

    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);

    expect(app.stubs.locations, isEmpty);
    expect(app.read(preparedPsbtProvider), isNull);
    expect(find.text(t.wallet_send_review_transaction), findsOneWidget);
    await app.close(tester);
  });
  // The core used to get no rate here and build at BDK's 1 sat/vB.
  testWidgets('with no fee rate from any source, Review builds nothing and '
      'says why', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#bitcoinFeeRates, CoreErrorKind.network);
    final app = await open(tester, wallet, customRate: null);

    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);

    expect(find.text(t.wallet_send_review_fee_unavailable), findsOneWidget);
    expect(wallet.core.count(#bitcoinPrepareSend), 0);
    expect(app.stubs.locations, isEmpty);
    expect(app.read(preparedPsbtProvider), isNull);
    await app.close(tester);
  });

  testWidgets('a send of the whole balance with no fee rate builds nothing '
      'either, with no other error on the form', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#bitcoinFeeRates, CoreErrorKind.network);
    final app = await open(tester, wallet, customRate: null);
    app.read(maxSendRequestedProvider.notifier).state = true;
    await app
        .read(sendValidationControllerProvider.notifier)
        .validateTransaction();
    await tester.pump();

    // Nothing the user entered is wrong: the fee choice says what is
    // missing, so the form shows no error of its own.
    expect(app.read(sendValidationControllerProvider).errors, isEmpty);

    await tester.tap(find.text(t.wallet_send_review_drain));
    await app.settle(tester);

    expect(find.text(t.wallet_send_review_fee_unavailable), findsOneWidget);
    expect(wallet.core.count(#bitcoinPrepareSend), 0);
    expect(app.stubs.locations, isEmpty);
    await app.close(tester);
  });

  testWidgets('Review asks for the rates again, and builds at the rate of '
      'the wallet backend once it answers', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#bitcoinFeeRates, CoreErrorKind.network, once: true);
    wallet.core.returns(
      #bitcoinFeeRates,
      BitcoinFeeRatesDto(
        lowSatPerVbyte: BigInt.from(3),
        mediumSatPerVbyte: BigInt.from(7),
        fastSatPerVbyte: BigInt.from(12),
      ),
    );
    wallet.core.returns(
      #bitcoinPrepareSend,
      draftDto(
        id: 'draft-1',
        destination: _btcDestination,
        amountSat: 100000,
        feeSat: 987,
      ),
    );
    final app = await open(tester, wallet, customRate: null);
    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);
    expect(find.text(t.wallet_send_review_fee_unavailable), findsOneWidget);

    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);

    expect(wallet.core.count(#bitcoinFeeRates), 2);
    final request = wallet.core
        .callsTo(#bitcoinPrepareSend)
        .single
        .arg<SendRequestDto>('request');
    expect(request.feeRateOverrideSatPerVbyte, 7);
    expect(app.stubs.locations, [_reviewOnchain]);
    await app.close(tester);
  });

  testWidgets('with no fee source, a rate typed by hand builds the draft at '
      'that rate, and the review shows the fee of that draft', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.balances[Asset.btc] = BigInt.from(1000000);
    wallet.core.fails(#bitcoinFeeRates, CoreErrorKind.network);
    wallet.core.returns(
      #bitcoinPrepareSend,
      draftDto(
        id: 'draft-1',
        destination: _btcDestination,
        amountSat: 100000,
        feeSat: 423,
      ),
    );
    // The fee choice and Review of the form, with the custom fee setting.
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: SingleChildScrollView(
          padding: EdgeInsets.all(20),
          child: Column(
            children: [
              FeeSpeedSelectionWidget(),
              SizedBox(height: 24),
              ReviewButton(),
            ],
          ),
        ),
      ),
      routes: [
        GoRoute(
          path: _reviewOnchain,
          builder: (_, _) => const ReviewOnchainTransactionScreen(),
        ),
      ],
      wallet: wallet,
      preferences: {SendCustomFeeEnabledNotifier.key: true},
      overrides: [
        seededPrices({Asset.btc: 500000}),
        currencySymbolProvider.overrideWithValue(r'R$'),
        bitcoinFeeServiceProvider.overrideWith(
          (ref) => BitcoinFeeService(
            providers: [
              _Down(),
              _Down(),
              WalletBackendFeeProvider(
                () => ref.read(v2.bitcoinWalletServiceProvider),
              ),
            ],
          ),
        ),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = Asset.btc;
        c.read(addressStateProvider.notifier).state = _btcDestination;
        c.read(amountStateProvider.notifier).state = 100000;
      },
    );
    await app
        .read(sendValidationControllerProvider.notifier)
        .validateTransaction();
    await app.settle(tester);
    expect(find.text(t.wallet_fee_unavailable_title), findsOneWidget);

    await tester.enterText(find.byType(TextField), '3');
    await app.settle(tester);
    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);

    final request = wallet.core
        .callsTo(#bitcoinPrepareSend)
        .single
        .arg<SendRequestDto>('request');
    expect(request.feeRateOverrideSatPerVbyte, 3);
    expect(find.byType(ReviewOnchainTransactionScreen), findsOneWidget);
    expect(find.text('423 Sats'), findsOneWidget);
    expect(find.text(t.wallet_fee_custom), findsOneWidget);
    expect(find.text('3 sat/vB'), findsOneWidget);
    expect(wallet.core.count(#bitcoinConfirmSend), 0);
    await app.close(tester);
  });
}

/// A public fee API that is down.
class _Down implements FeeProvider {
  @override
  String get providerName => 'down';

  @override
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() async => null;
}
