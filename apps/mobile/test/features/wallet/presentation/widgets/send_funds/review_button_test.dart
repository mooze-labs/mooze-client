import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/fee_speed_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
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
  Future<TestApp> open(WidgetTester tester, FakeWallet wallet) async {
    wallet.balances[Asset.btc] = BigInt.from(1000000);
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: ReviewButton()),
      wallet: wallet,
      stubs: const [_reviewOnchain],
      overrides: [
        seededPrices({Asset.btc: 500000}),
        currencySymbolProvider.overrideWithValue(r'R$'),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = Asset.btc;
        c.read(addressStateProvider.notifier).state = _btcDestination;
        c.read(amountStateProvider.notifier).state = 100000;
        c.read(customFeeRateProvider.notifier).state = 2;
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
    wallet.core.answer<FeeEstimateDto>(
      #bitcoinEstimateFee,
      (_) => FeeEstimateDto(
        chain: ChainDto.bitcoin,
        priority: FeePriorityDto.medium,
        absoluteFeeSat: BigInt.from(282),
        feeRateSatPerVbyte: 2,
      ),
    );
    final app = await open(tester, wallet);

    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);

    final request = wallet.core
        .callsTo(#bitcoinEstimateFee)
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
    expect(wallet.core.count(#bitcoinSend), 0);
    await app.close(tester);
  });

  testWidgets('a build that fails shows its error and opens no review', (
    tester,
  ) async {
    final wallet = await FakeWallet.connect();
    wallet.core.fails(#bitcoinEstimateFee, CoreErrorKind.network);
    final app = await open(tester, wallet);

    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);

    expect(app.stubs.locations, isEmpty);
    expect(app.read(preparedPsbtProvider), isNull);
    expect(find.text(t.wallet_send_review_transaction), findsOneWidget);
    await app.close(tester);
  });
}
