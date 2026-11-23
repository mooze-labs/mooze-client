import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/drain_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/partially_signed_transaction_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/auto_validation_listener.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/drain_info_widget.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/review_button.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/validation_errors_widget.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';

import '../../../infra/core/core_test_fixtures.dart' show balanceDto;
import '../../../support/fake_prices.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';

const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';
const _reviewSimple = '/send-funds/review-simple';

/// One unit of a token, in base units (10⁻⁸).
const _unit = 100000000;

/// The network fee of every Liquid send the core builds here, in sats of
/// L-BTC.
const _fee = 40;

/// The core's text for a send whose L-BTC does not cover the fee
/// (`Error::InsufficientFeeAsset`), as the bridge passes it.
String _lbtcShort(int missing) =>
    'insufficient L-BTC for fees: missing $missing sats';

/// A send of USDt or DePix on Liquid pays its network fee in L-BTC. The
/// amount is checked against the token balance and the fee against the
/// L-BTC balance, each on its own: an L-BTC fee is never added to a token
/// amount. The fee is the one the core builds.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  /// The send form of [asset] to a Liquid address, on a wallet with
  /// [tokens] base units of it and [lbtc] sats of L-BTC, with [amount]
  /// typed unless null.
  ///
  /// The core builds every Liquid send with a fee of [_fee] sats, unless
  /// [buildError] is set: then every build fails with that text.
  Future<(TestApp, FakeWallet)> open(
    WidgetTester tester, {
    required Asset asset,
    required int tokens,
    required int lbtc,
    int? amount,
    String? buildError,
  }) async {
    final wallet = await FakeWallet.connect();
    wallet.balances[asset] = BigInt.from(tokens);
    wallet.balances[Asset.lbtc] = BigInt.from(lbtc);
    wallet.core.returns(
      #liquidBalance,
      balanceDto(ChainDto.liquid, {asset.id: tokens, Asset.lbtc.id: lbtc}),
    );
    if (buildError == null) {
      var drafts = 0;
      wallet.core.answer<SendDraftDto>(#liquidPrepareSend, (call) {
        final request = call.arg<SendRequestDto>('request');
        return draftDto(
          id: 'lq-draft-${++drafts}',
          destination: request.destination,
          amountSat: request.amountSat.toInt(),
          feeSat: _fee,
          chain: ChainDto.liquid,
          assetId: request.assetId,
          drain: request.drain,
        );
      });
    } else {
      wallet.core.fails(
        #liquidPrepareSend,
        CoreErrorKind.other,
        message: buildError,
      );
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
                ValidationErrorsWidget(),
                SizedBox(height: 16),
                ReviewButton(),
              ],
            ),
          ),
        ),
      ),
      stubs: const [_reviewSimple],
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

  /// Checks the form once more, as the next edit would, and lets it draw.
  Future<SendValidationState> validate(WidgetTester tester, TestApp app) async {
    await app
        .read(sendValidationControllerProvider.notifier)
        .validateTransaction();
    await app.settle(tester);
    return app.read(sendValidationControllerProvider);
  }

  List<SendValidationErrorCode> codes(SendValidationState state) => [
    for (final e in state.errors) e.code,
  ];

  /// The L-BTC error of [asset], as the list of errors of the form shows it.
  Finder lbtcErrorShown(Asset asset) => find.descendant(
    of: find.byType(ValidationErrorsWidget),
    matching: find.text(
      t.wallet_send_error_insufficient_lbtc_fee(asset.ticker),
    ),
  );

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
      testWidgets('10 $ticker of a 10 $ticker balance, a $_fee-sat fee and '
          '1,000 sats of L-BTC: valid', (tester) async {
        final (app, wallet) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: 1000,
          amount: 10 * _unit,
        );

        final state = await validate(tester, app);

        expect(state.errors, isEmpty);
        expect(state.isValid, isTrue);
        expect(state.canProceed, isTrue);
        expect(reviewEnabled(tester), isTrue);
        // The fee checked is the one the core built for this exact send.
        final request = wallet.core
            .callsTo(#liquidPrepareSend)
            .last
            .arg<SendRequestDto>('request');
        expect(request.assetId, asset.id);
        expect(request.amountSat, BigInt.from(10 * _unit));
        expect(request.drain, isFalse);
        expect(lbtcErrorShown(asset), findsNothing);
        expect(
          find.textContaining(t.wallet_send_error_amount_exceeds_balance),
          findsNothing,
        );
        await app.close(tester);
      });

      testWidgets('no L-BTC: the form shows the L-BTC error, not a token '
          'shortfall, and Review stays off', (tester) async {
        final (app, _) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: 0,
          amount: 10 * _unit,
          buildError: _lbtcShort(_fee),
        );

        final state = await validate(tester, app);

        expect(codes(state), [SendValidationErrorCode.insufficientLbtcForFee]);
        expect(state.canProceed, isFalse);
        expect(lbtcErrorShown(asset), findsOneWidget);
        expect(reviewEnabled(tester), isFalse);
        await app.close(tester);
      });

      testWidgets('some L-BTC, but less than the fee the core needs: the '
          'L-BTC error', (tester) async {
        final (app, _) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: 10,
          amount: 10 * _unit,
          buildError: _lbtcShort(_fee - 10),
        );

        final state = await validate(tester, app);

        expect(codes(state), [SendValidationErrorCode.insufficientLbtcForFee]);
        expect(lbtcErrorShown(asset), findsOneWidget);
        await app.close(tester);
      });

      testWidgets('a built fee above the L-BTC balance: the L-BTC error, '
          'never a token shortfall', (tester) async {
        final (app, _) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: _fee - 1,
          amount: 10 * _unit,
        );

        final state = await validate(tester, app);

        expect(codes(state), [SendValidationErrorCode.insufficientLbtcForFee]);
        await app.close(tester);
      });

      testWidgets('L-BTC that pays the built fee exactly is enough', (
        tester,
      ) async {
        final (app, _) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: _fee,
          amount: 10 * _unit,
        );

        final state = await validate(tester, app);

        expect(state.errors, isEmpty);
        expect(state.canProceed, isTrue);
        await app.close(tester);
      });

      testWidgets('an amount above the token balance is the token error '
          'alone while the L-BTC is there', (tester) async {
        final (app, _) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: 1000,
          amount: 11 * _unit,
          buildError:
              'lwk buildAssetTx failed: InsufficientFunds { missing_sats: '
              '$_unit, asset_id: ${asset.id} }',
        );

        final state = await validate(tester, app);

        expect(codes(state), [SendValidationErrorCode.amountExceedsBalance]);
        await app.close(tester);
      });

      testWidgets('short of both the token and L-BTC: one message for each', (
        tester,
      ) async {
        final (app, _) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: 0,
          amount: 11 * _unit,
          buildError:
              'lwk buildAssetTx failed: InsufficientFunds { missing_sats: '
              '$_unit, asset_id: ${asset.id} }',
        );

        final state = await validate(tester, app);

        expect(codes(state), [
          SendValidationErrorCode.amountExceedsBalance,
          SendValidationErrorCode.insufficientLbtcForFee,
        ]);
        expect(lbtcErrorShown(asset), findsOneWidget);
        await app.close(tester);
      });

      testWidgets('Max sends the whole $ticker balance, with the fee paid in '
          'L-BTC', (tester) async {
        final (app, wallet) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: 1000,
        );

        await tester.tap(find.text(t.common_max));
        await app.settle(tester);
        final state = await validate(tester, app);

        expect(app.read(amountStateProvider), 10 * _unit);
        expect(app.read(isDrainTransactionProvider), isTrue);
        expect(state.errors, isEmpty);
        expect(state.canProceed, isTrue);
        expect(find.text(t.wallet_send_drain_ready_token), findsOneWidget);
        expect(find.text(t.wallet_send_drain_ready), findsNothing);

        await tester.tap(find.text(t.wallet_send_review_drain));
        await app.settle(tester);

        final request = wallet.core
            .callsTo(#liquidPrepareSend)
            .last
            .arg<SendRequestDto>('request');
        expect(request.assetId, asset.id);
        expect(request.drain, isTrue);
        expect(request.amountSat, BigInt.from(10 * _unit));
        expect(app.stubs.locations, [_reviewSimple]);
        final built = (await app.read(psbtProvider.future)).toNullable()!;
        expect(built.satoshi, BigInt.from(10 * _unit));
        expect(built.networkFees, BigInt.from(_fee));
        await app.close(tester);
      });

      testWidgets('Max with no L-BTC: the L-BTC error', (tester) async {
        final (app, _) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: 0,
          buildError: _lbtcShort(_fee),
        );

        await tester.tap(find.text(t.common_max));
        await app.settle(tester);
        final state = await validate(tester, app);

        expect(app.read(isDrainTransactionProvider), isTrue);
        expect(codes(state), [SendValidationErrorCode.insufficientLbtcForFee]);
        expect(lbtcErrorShown(asset), findsOneWidget);
        await app.close(tester);
      });

      testWidgets('Max with less L-BTC than the built fee: the L-BTC error', (
        tester,
      ) async {
        final (app, _) = await open(
          tester,
          asset: asset,
          tokens: 10 * _unit,
          lbtc: _fee - 1,
        );

        await tester.tap(find.text(t.common_max));
        await app.settle(tester);
        final state = await validate(tester, app);

        expect(app.read(isDrainTransactionProvider), isTrue);
        expect(codes(state), [SendValidationErrorCode.insufficientLbtcForFee]);
        await app.close(tester);
      });
    });
  }

  group('L-BTC', () {
    testWidgets('pays its fee out of its own balance: the amount and the fee '
        'must both fit', (tester) async {
      final (app, _) = await open(
        tester,
        asset: Asset.lbtc,
        tokens: 1000,
        lbtc: 1000,
        amount: 1000,
      );

      final state = await validate(tester, app);

      expect(codes(state), [SendValidationErrorCode.insufficientWithFees]);
      expect(state.errors.single.params['total'], '${1000 + _fee}');
      await app.close(tester);
    });

    testWidgets('an amount that leaves the fee in the balance is valid', (
      tester,
    ) async {
      final (app, _) = await open(
        tester,
        asset: Asset.lbtc,
        tokens: 1000,
        lbtc: 1000,
        amount: 1000 - _fee,
      );

      final state = await validate(tester, app);

      expect(state.errors, isEmpty);
      await app.close(tester);
    });
  });

  testWidgets('Review: a build the L-BTC cannot pay for says L-BTC, even with '
      'L-BTC above zero', (tester) async {
    final (app, wallet) = await open(
      tester,
      asset: Asset.usdt,
      tokens: 10 * _unit,
      lbtc: 1000,
      amount: 10 * _unit,
    );
    expect((await validate(tester, app)).canProceed, isTrue);
    final builds = wallet.core.count(#liquidPrepareSend);
    // Review checks the form again, which still finds the L-BTC, then
    // builds the send, which no longer does: it was spent in between.
    wallet.core.returns(
      #liquidPrepareSend,
      draftDto(
        id: 'lq-check',
        destination: _lq,
        amountSat: 10 * _unit,
        feeSat: _fee,
        chain: ChainDto.liquid,
        assetId: Asset.usdt.id,
      ),
      once: true,
    );
    wallet.core.fails(
      #liquidPrepareSend,
      CoreErrorKind.other,
      message: _lbtcShort(_fee - 10),
      once: true,
    );

    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);

    expect(wallet.core.count(#liquidPrepareSend), builds + 2);
    expect(app.stubs.locations, isEmpty);
    expect(app.read(preparedPsbtProvider), isNull);
    expect(
      find.text(t.wallet_send_review_lbtc_insufficient_error('USDT')),
      findsOneWidget,
    );
    expect(find.text(t.wallet_send_review_insufficient_error), findsNothing);
    await app.close(tester);
  });
}
