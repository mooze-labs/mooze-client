import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/auto_validation_listener.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/review_button.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/validation_errors_widget.dart';
import 'package:mooze_mobile/infra/core/core_sync_helpers.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';

import '../../../shared/fake_core_sync_helpers.dart';
import '../../../support/fake_prices.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';
import '../../swap/presentation/fixed_fee_provider.dart';

/// A native SegWit address: its minimum is 294 sats.
const _segwit = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';

/// A Taproot address: its minimum is 330 sats.
const _taproot =
    'bc1p5d7rjq7g6rdk2yhzks9smlaqtedr4dekq08ge8ztwac72sfr9rusxg3297';

/// The rule of mooze-core is out of reach, as when the native library
/// fails.
class _UnreadableRule extends FakeCoreSyncHelpers {
  const _UnreadableRule();

  @override
  BigInt? bitcoinMinSendSat(String address) =>
      throw StateError('native library not loaded');
}

/// Bitcoin does not relay an output below the dust limit of its address
/// type, so the wallet cannot build it. The form names that minimum while
/// the user types, before any build, instead of a generic failure at
/// Review.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  useCoreSyncHelpers();

  /// The send form of [amount] sats of BTC to [address], on a wallet with
  /// 1 000 000 sats. Every build answers a draft with a 150-sat fee.
  Future<(TestApp, FakeWallet)> open(
    WidgetTester tester, {
    required String address,
    required int amount,
  }) async {
    final wallet = await FakeWallet.connect();
    wallet.balances[Asset.btc] = BigInt.from(1000000);
    wallet.core.answer<SendDraftDto>(#bitcoinPrepareSend, (call) {
      final request = call.arg<SendRequestDto>('request');
      return draftDto(
        id: 'btc-draft',
        destination: request.destination,
        amountSat: request.amountSat.toInt(),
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
        bitcoinFeeServiceProvider.overrideWithValue(FixedFeeProvider().service),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = Asset.btc;
        c.read(addressStateProvider.notifier).state = address;
        c.read(amountStateProvider.notifier).state = amount;
      },
    );
    await app.settle(tester);
    return (app, wallet);
  }

  List<SendValidationErrorCode> codes(TestApp app) => [
    for (final e in app.read(sendValidationControllerProvider).errors) e.code,
  ];

  Finder minimumShown(int minimum) => find.descendant(
    of: find.byType(ValidationErrorsWidget),
    matching: find.text(t.wallet_send_error_below_dust_limit('$minimum')),
  );

  bool reviewEnabled(WidgetTester tester) => tester
      .widget<PrimaryButton>(
        find.descendant(
          of: find.byType(ReviewButton),
          matching: find.byType(PrimaryButton),
        ),
      )
      .isEnabled;

  testWidgets('200 sats to a SegWit address: the form names the 294-sat '
      'minimum, Review stays off and nothing is built', (tester) async {
    final (app, wallet) = await open(tester, address: _segwit, amount: 200);

    expect(codes(app), [SendValidationErrorCode.belowDustLimit]);
    expect(minimumShown(294), findsOneWidget);
    expect(reviewEnabled(tester), isFalse);
    expect(wallet.core.count(#bitcoinPrepareSend), 0);
    await app.close(tester);
  });

  testWidgets('the minimum itself is a valid amount', (tester) async {
    final (app, _) = await open(tester, address: _segwit, amount: 294);

    expect(codes(app), isNot(contains(SendValidationErrorCode.belowDustLimit)));
    expect(find.byType(ValidationErrorsWidget), findsOneWidget);
    expect(minimumShown(294), findsNothing);
    await app.close(tester);
  });

  testWidgets('the minimum follows the address type: 300 sats to a Taproot '
      'address is below its 330', (tester) async {
    final (app, _) = await open(tester, address: _taproot, amount: 300);

    expect(codes(app), [SendValidationErrorCode.belowDustLimit]);
    expect(minimumShown(330), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('raising the amount to the minimum clears the error', (
    tester,
  ) async {
    final (app, _) = await open(tester, address: _segwit, amount: 200);
    expect(minimumShown(294), findsOneWidget);

    app.read(amountStateProvider.notifier).state = 294;
    await app.settle(tester);

    expect(codes(app), isNot(contains(SendValidationErrorCode.belowDustLimit)));
    expect(minimumShown(294), findsNothing);
    await app.close(tester);
  });

  group('without the rule of the core', () {
    setUp(() => CoreSyncHelpers.instance = const _UnreadableRule());

    testWidgets('the form adds no error of its own: the build still '
        'refuses dust', (tester) async {
      final (app, _) = await open(tester, address: _segwit, amount: 200);

      expect(
        codes(app),
        isNot(contains(SendValidationErrorCode.belowDustLimit)),
      );
      expect(
        codes(app),
        isNot(contains(SendValidationErrorCode.validateLimits)),
      );
      await app.close(tester);
    });
  });
}
