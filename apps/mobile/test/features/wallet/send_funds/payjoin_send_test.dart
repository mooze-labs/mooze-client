import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/partially_signed_transaction_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/auto_validation_listener.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/drain_info_widget.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/fee_estimation_widget.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/payjoin_fee_text.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/review_button.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/validation_errors_widget.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';

import '../../../infra/core/core_test_fixtures.dart' show balanceDto;
import '../../../support/fake_prices.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';

const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

/// One unit of a token, in base units (10⁻⁸).
const _unit = 100000000;

/// SideSwap's fee of every PayJoin here, in base units of the token.
const _assetFee = 8524882;

/// The core's text for a send whose L-BTC does not cover the fee.
const _noLbtc = 'insufficient L-BTC for fees: missing 40 sats';

/// A USDT or DePix send of a wallet without L-BTC for the fee becomes a
/// PayJoin: SideSwap's L-BTC pays the network fee and SideSwap takes a fee
/// in the token. The form no longer blocks; it shows that fee.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  /// The send form of [asset] on a wallet with [tokens] base units of it
  /// and [lbtc] sats of L-BTC, with [amount] typed unless null. With
  /// [lbtc] at zero the core refuses each plain build for the fee, and
  /// [payjoinError], when set, refuses each PayJoin with that text.
  Future<(TestApp, FakeWallet)> open(
    WidgetTester tester, {
    required Asset asset,
    required int tokens,
    int lbtc = 0,
    int? amount,
    String? payjoinError,
  }) async {
    final wallet = await FakeWallet.connect();
    wallet.balances[asset] = BigInt.from(tokens);
    wallet.balances[Asset.lbtc] = BigInt.from(lbtc);
    wallet.core.returns(
      #liquidBalance,
      balanceDto(ChainDto.liquid, {asset.id: tokens, Asset.lbtc.id: lbtc}),
    );
    var drafts = 0;
    if (lbtc > 0) {
      wallet.core.answer<SendDraftDto>(#liquidPrepareSend, (call) {
        final request = call.arg<SendRequestDto>('request');
        return draftDto(
          id: 'lq-draft-${++drafts}',
          destination: request.destination,
          amountSat: request.amountSat.toInt(),
          feeSat: 40,
          chain: ChainDto.liquid,
          assetId: request.assetId,
          drain: request.drain,
        );
      });
    } else {
      wallet.core.fails(
        #liquidPrepareSend,
        CoreErrorKind.other,
        message: _noLbtc,
      );
    }
    if (payjoinError != null) {
      wallet.core.fails(
        #liquidPreparePayjoinSend,
        CoreErrorKind.payjoinRejected,
        message: payjoinError,
      );
    } else {
      wallet.core.answer<SendDraftDto>(#liquidPreparePayjoinSend, (call) {
        final request = call.arg<SendRequestDto>('request');
        return draftDto(
          id: 'payjoin-${++drafts}',
          destination: request.destination,
          // A drain sends the balance minus SideSwap's fee.
          amountSat: request.drain
              ? tokens - _assetFee
              : request.amountSat.toInt(),
          feeSat: 46,
          chain: ChainDto.liquid,
          assetId: request.assetId,
          drain: request.drain,
          feeAssetId: request.assetId,
          assetFeeSat: _assetFee,
        );
      });
    }
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: AutoValidationListener(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: Column(
              children: [
                AmountFieldSend(),
                DrainInfoWidget(),
                FeeEstimationWidget(),
                ValidationErrorsWidget(),
                SizedBox(height: 16),
                ReviewButton(),
              ],
            ),
          ),
        ),
      ),
      stubs: const ['/send-funds/review-simple'],
      wallet: wallet,
      overrides: [
        seededPrices({Asset.btc: 500000}),
        isOnlineProvider.overrideWithValue(true),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = asset;
        c.read(addressStateProvider.notifier).state = _lq;
        if (amount != null) c.read(amountStateProvider.notifier).state = amount;
      },
    );
    await app.settle(tester);
    return (app, wallet);
  }

  Future<SendValidationState> validate(WidgetTester tester, TestApp app) async {
    await app
        .read(sendValidationControllerProvider.notifier)
        .validateTransaction();
    await app.settle(tester);
    return app.read(sendValidationControllerProvider);
  }

  bool reviewEnabled(WidgetTester tester) => tester
      .widget<PrimaryButton>(
        find.descendant(
          of: find.byType(ReviewButton),
          matching: find.byType(PrimaryButton),
        ),
      )
      .isEnabled;

  for (final asset in [Asset.usdt, Asset.depix]) {
    final ticker = asset.ticker;

    group(ticker, () {
      testWidgets('no L-BTC: the send becomes a PayJoin, the form shows '
          "SideSwap's fee in $ticker and Review is on", (tester) async {
        final (app, wallet) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          amount: 5 * _unit,
        );

        final state = await validate(tester, app);

        expect(state.errors, isEmpty);
        expect(state.canProceed, isTrue);
        expect(reviewEnabled(tester), isTrue);
        expect(
          find.text(payjoinFeeText(t, asset, BigInt.from(_assetFee))),
          findsOneWidget,
        );
        expect(
          find.text(t.wallet_send_fee_payjoin_note(ticker)),
          findsOneWidget,
        );
        expect(find.text(t.wallet_send_fee_free), findsNothing);
        expect(
          find.text(t.wallet_send_error_insufficient_lbtc_fee(ticker)),
          findsNothing,
        );
        final asked = wallet.core
            .callsTo(#liquidPreparePayjoinSend)
            .last
            .arg<SendRequestDto>('request');
        expect(
          (asked.assetId, asked.amountSat),
          (asset.id, BigInt.from(5 * _unit)),
        );
        await app.close(tester);
      });

      testWidgets('Max with no L-BTC sends the balance minus the fee', (
        tester,
      ) async {
        final (app, _) = await open(tester, asset: asset, tokens: 10 * _unit);

        await tester.tap(find.text(t.common_max));
        await app.settle(tester);
        final state = await validate(tester, app);

        expect(state.errors, isEmpty);
        expect(
          find.text(t.wallet_send_drain_ready_payjoin(ticker)),
          findsOneWidget,
        );
        expect(find.text(t.wallet_send_drain_ready_token), findsNothing);
        await tester.tap(find.text(t.wallet_send_review_drain));
        await app.settle(tester);
        final built =
            (await app.read(psbtProvider.future)).toNullable()!
                as PreparedStablecoinTransaction;
        expect(built.satoshi, BigInt.from(10 * _unit - _assetFee));
        expect(built.networkFees, BigInt.zero);
        expect(built.assetFee, BigInt.from(_assetFee));
        await app.close(tester);
      });
    });
  }

  testWidgets('a PayJoin that cannot help keeps the L-BTC error', (
    tester,
  ) async {
    final (app, _) = await open(
      tester,
      asset: Asset.usdt,
      tokens: 10 * _unit,
      amount: 5 * _unit,
      payjoinError: 'payjoin refused: fee_above_cap',
    );

    final state = await validate(tester, app);

    expect(state.errors.map((e) => e.code), [
      SendValidationErrorCode.insufficientLbtcForFee,
    ]);
    expect(reviewEnabled(tester), isFalse);
    await app.close(tester);
  });

  testWidgets('with L-BTC for the fee, no PayJoin is asked for', (
    tester,
  ) async {
    final (app, wallet) = await open(
      tester,
      asset: Asset.usdt,
      tokens: 10 * _unit,
      lbtc: 1000,
      amount: 5 * _unit,
    );

    await validate(tester, app);

    expect(wallet.core.callsTo(#liquidPreparePayjoinSend), isEmpty);
    expect(
      find.text(t.wallet_send_fee_payjoin_note(Asset.usdt.ticker)),
      findsNothing,
    );
    await app.close(tester);
  });

  testWidgets("the review shows SideSwap's fee in the token, not a free fee", (
    tester,
  ) async {
    final app = await pumpApp(
      tester,
      home: const ReviewTransactionScreen(),
      overrides: [
        seededPrices({Asset.btc: 500000}),
        currencySymbolProvider.overrideWithValue(r'R$'),
        psbtProvider.overrideWith(
          (ref) async => Right(
            PreparedStablecoinTransaction(
              draftId: 'payjoin-1',
              destination: _lq,
              asset: Asset.usdt,
              amount: 5,
              networkFees: BigInt.zero,
              drain: false,
              assetFee: BigInt.from(_assetFee),
            ),
          ),
        ),
      ],
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      find.text(payjoinFeeText(t, Asset.usdt, BigInt.from(_assetFee))),
      findsOneWidget,
    );
    expect(
      find.text(t.wallet_send_fee_payjoin_note(Asset.usdt.ticker)),
      findsOneWidget,
    );
    expect(find.text(t.wallet_send_free), findsNothing);
    await app.close(tester);
  });
}
