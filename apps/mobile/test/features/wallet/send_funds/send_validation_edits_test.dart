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
import '../../../support/fake_mooze_core.dart';
import '../../../support/fake_prices.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';

const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

/// The form checks itself at each edit. A check reads the edit as it
/// stands, and a check waits for the fee the core builds, seconds on a
/// phone: one that a newer edit replaced while it waited must not write
/// its stale verdict over the newer one.
void main() {
  SendDraftDto draft(int amount) => draftDto(
    id: 'lq-draft',
    destination: _lq,
    amountSat: amount,
    feeSat: 26,
    chain: ChainDto.liquid,
  );

  /// The L-BTC send form of 25 000 sats to [_lq], on a wallet with
  /// 100 000 sats. Builds wait on the returned [HeldCalls] when [hold];
  /// otherwise they answer at once.
  Future<(TestApp, HeldCalls<SendDraftDto>?)> open(
    WidgetTester tester, {
    bool hold = false,
  }) async {
    final wallet = await FakeWallet.connect();
    wallet.balances[Asset.lbtc] = BigInt.from(100000);
    wallet.core.returns(
      #liquidBalance,
      balanceDto(ChainDto.liquid, {Asset.lbtc.id: 100000}),
    );
    HeldCalls<SendDraftDto>? builds;
    if (hold) {
      builds = wallet.core.hold<SendDraftDto>(#liquidPrepareSend);
    } else {
      wallet.core.answer<SendDraftDto>(
        #liquidPrepareSend,
        (call) => draft(call.arg<SendRequestDto>('request').amountSat.toInt()),
      );
    }
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: AutoValidationListener(
          child: SingleChildScrollView(
            child: Column(
              children: [
                AmountFieldSend(),
                FeeEstimationWidget(),
                ValidationErrorsWidget(),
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
        c.read(amountStateProvider.notifier).state = 25000;
      },
    );
    await app.settle(tester);
    return (app, builds);
  }

  List<SendValidationErrorCode> codes(TestApp app) => [
    for (final e in app.read(sendValidationControllerProvider).errors) e.code,
  ];

  testWidgets('a new address is checked as typed, not as it was before the '
      'key', (tester) async {
    final (app, _) = await open(tester);
    expect(codes(app), isEmpty);

    app.read(addressStateProvider.notifier).state = 'not an address';
    await app.settle(tester);

    expect(codes(app), [SendValidationErrorCode.addressInvalid]);
    expect(app.read(sendValidationControllerProvider).canProceed, isFalse);
    await app.close(tester);
  });

  testWidgets('a check still waiting for its fee does not overwrite the '
      'check of a newer edit', (tester) async {
    final (app, builds) = await open(tester, hold: true);
    // The check of 25 000 sats waits for its fee.
    expect(builds!.waiting, 1);

    // The user clears the address: that check ends at once.
    app.read(addressStateProvider.notifier).state = '';
    await app.settle(tester);
    builds.release(draft(25000));
    await app.settle(tester);

    expect(codes(app), [SendValidationErrorCode.addressRequired]);
    expect(app.read(sendValidationControllerProvider).canProceed, isFalse);
    await app.close(tester);
  });
}
