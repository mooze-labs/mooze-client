import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/auto_validation_listener.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/fee_estimation_widget.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/review_button.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/validation_errors_widget.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../infra/core/core_test_fixtures.dart' show balanceDto;
import '../../../support/fake_prices.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';

const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

/// The core runs one build at a time, and a build cannot be called off
/// once it starts: every fee estimate the form asks for waits for the ones
/// before it. The form asks for one per amount the user settles on, not
/// one per key, nor one more each time its checks run again.
void main() {
  /// The send form of L-BTC to a Liquid address, with the fee row, on a
  /// wallet with 100 000 sats. Every build answers a 26-sat fee.
  Future<(TestApp, FakeWallet)> open(WidgetTester tester, {int? amount}) async {
    final wallet = await FakeWallet.connect();
    wallet.balances[Asset.lbtc] = BigInt.from(100000);
    wallet.core.returns(
      #liquidBalance,
      balanceDto(ChainDto.liquid, {Asset.lbtc.id: 100000}),
    );
    var drafts = 0;
    wallet.core.answer<SendDraftDto>(#liquidPrepareSend, (call) {
      final request = call.arg<SendRequestDto>('request');
      return draftDto(
        id: 'lq-draft-${++drafts}',
        destination: request.destination,
        amountSat: request.amountSat.toInt(),
        feeSat: 26,
        chain: ChainDto.liquid,
      );
    });
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: AutoValidationListener(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: Column(
              children: [
                AmountFieldSend(),
                FeeEstimationWidget(),
                ValidationErrorsWidget(),
                SizedBox(height: 16),
                ReviewButton(),
              ],
            ),
          ),
        ),
      ),
      wallet: wallet,
      overrides: [
        seededPrices({Asset.btc: 500000}),
        isOnlineProvider.overrideWithValue(true),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = Asset.lbtc;
        c.read(addressStateProvider.notifier).state = _lq;
        if (amount != null) c.read(amountStateProvider.notifier).state = amount;
      },
    );
    await app.settle(tester);
    return (app, wallet);
  }

  List<BigInt> builtAmounts(FakeWallet wallet) => [
    for (final call in wallet.core.callsTo(#liquidPrepareSend))
      call.arg<SendRequestDto>('request').amountSat,
  ];

  testWidgets('typing 1234 builds one fee estimate, for 1234, once the '
      'typing stops', (tester) async {
    final (app, wallet) = await open(tester);
    expect(wallet.core.count(#liquidPrepareSend), 0);

    // One key every 100 ms, as a person types.
    for (final amount in [1, 12, 123, 1234]) {
      app.read(amountStateProvider.notifier).state = amount;
      await tester.pump(const Duration(milliseconds: 100));
    }
    await app.settle(tester);

    expect(builtAmounts(wallet), [BigInt.from(1234)]);
    expect(app.read(sendValidationControllerProvider).errors, isEmpty);
    await app.close(tester);
  });

  testWidgets('checking the form again builds no new fee estimate', (
    tester,
  ) async {
    final (app, wallet) = await open(tester, amount: 25000);
    final builds = wallet.core.count(#liquidPrepareSend);
    expect(builds, 1);

    await app
        .read(sendValidationControllerProvider.notifier)
        .validateTransaction();
    await app.settle(tester);
    await app
        .read(sendValidationControllerProvider.notifier)
        .validateTransaction();
    await app.settle(tester);

    expect(wallet.core.count(#liquidPrepareSend), builds);
    expect(app.read(sendValidationControllerProvider).canProceed, isTrue);
    await app.close(tester);
  });

  testWidgets('a new amount after a pause builds a new fee estimate', (
    tester,
  ) async {
    final (app, wallet) = await open(tester, amount: 25000);

    app.read(amountStateProvider.notifier).state = 30000;
    await app.settle(tester);

    expect(builtAmounts(wallet), [BigInt.from(25000), BigInt.from(30000)]);
    await app.close(tester);
  });
}
