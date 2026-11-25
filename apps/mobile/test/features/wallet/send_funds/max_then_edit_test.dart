import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/drain_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/auto_validation_listener.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/fee_estimation_widget.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/review_button.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/validation_errors_widget.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../infra/core/core_test_fixtures.dart' show balanceDto;
import '../../../support/fake_prices.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';

const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

const _balance = 1111316;
const _fee = 26;
const _buildTime = Duration(seconds: 3);

/// MAX sends the whole balance. Editing the amount after it is a plain
/// send of what is typed: the form checks that amount, as if MAX had never
/// been pressed, and shows no error left over from the whole balance.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  Future<(TestApp, FakeWallet)> open(WidgetTester tester) async {
    final wallet = await FakeWallet.connect();
    wallet.balances[Asset.lbtc] = BigInt.from(_balance);
    wallet.core.returns(
      #liquidBalance,
      balanceDto(ChainDto.liquid, {Asset.lbtc.id: _balance}),
    );
    var drafts = 0;
    // As on a phone: the core builds one send at a time, and each build
    // takes seconds.
    var queue = Future<void>.value();
    wallet.core.answer<SendDraftDto>(#liquidPrepareSend, (call) async {
      final before = queue;
      final done = Completer<void>();
      queue = done.future;
      await before;
      await Future<void>.delayed(_buildTime);
      done.complete();
      final request = call.arg<SendRequestDto>('request');
      return draftDto(
        id: 'lq-draft-${++drafts}',
        destination: request.destination,
        amountSat: request.drain ? _balance - _fee : request.amountSat.toInt(),
        feeSat: _fee,
        chain: ChainDto.liquid,
        drain: request.drain,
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
        c.read(sendConversionTypeProvider.notifier).state =
            SendConversionType.sats;
      },
    );
    await app.settle(tester);
    return (app, wallet);
  }

  Finder amountField() => find.descendant(
    of: find.byType(AmountFieldSend),
    matching: find.byType(TextField),
  );

  /// The builds the core was asked for, as `drain` flags, from [from] on.
  List<bool> drainFlags(FakeWallet wallet, {int from = 0}) => [
    for (final call in wallet.core.callsTo(#liquidPrepareSend).skip(from))
      call.arg<SendRequestDto>('request').drain,
  ];

  /// What a check of the form sees at each new amount of [edit], as the
  /// drain flag and the amount: the form checks as soon as the amount
  /// changes (see `AutoValidationListener`).
  List<(bool, int)> checksAfter(TestApp app, void Function() edit) {
    final seen = <(bool, int)>[];
    final sub = app.container.listen<int>(
      amountStateProvider,
      (_, amount) => seen.add((app.read(isDrainTransactionProvider), amount)),
    );
    edit();
    sub.close();
    return seen;
  }

  testWidgets('MAX, then deleting digits one by one: the typed amount, no '
      'balance error', (tester) async {
    final (app, wallet) = await open(tester);
    await tester.tap(find.text(t.common_max));
    await app.settle(tester, frames: 100);
    expect(app.read(isDrainTransactionProvider), isTrue);
    expect(app.read(sendValidationControllerProvider).errors, isEmpty);
    final beforeEdit = wallet.core.count(#liquidPrepareSend);

    // Backspace from the end, a key every 150 ms, as on the phone.
    await tester.showKeyboard(amountField());
    for (final text in ['111.131', '11.113', '1.111']) {
      tester.testTextInput.enterText(text);
      await tester.pump(const Duration(milliseconds: 150));
    }
    await app.settle(tester, frames: 600);

    final state = app.read(sendValidationControllerProvider);
    expect(app.read(isDrainTransactionProvider), isFalse);
    expect(app.read(amountStateProvider), 1111);
    // Once the user edits, nothing asks the core for the whole balance.
    expect(drainFlags(wallet, from: beforeEdit), everyElement(isFalse));
    expect(state.errors, isEmpty);
    expect(state.canProceed, isTrue);
    expect(find.text(t.wallet_send_error_balance_check), findsNothing);
    await app.close(tester);
  });

  testWidgets('the first key after MAX leaves MAX before the typed amount '
      'lands: no moment sends a typed amount as the whole balance', (
    tester,
  ) async {
    final (app, _) = await open(tester);
    await tester.tap(find.text(t.common_max));
    await app.settle(tester, frames: 100);
    await tester.showKeyboard(amountField());

    final seen = checksAfter(
      app,
      () => tester.testTextInput.enterText('111.131'),
    );

    expect(seen, isNot(contains((true, 111131))));
    expect(app.read(isDrainTransactionProvider), isFalse);
    await app.settle(tester, frames: 100);
    await app.close(tester);
  });

  testWidgets('MAX, then one digit deleted and the form left alone: no '
      'balance error', (tester) async {
    final (app, wallet) = await open(tester);
    await tester.tap(find.text(t.common_max));
    await app.settle(tester, frames: 100);
    final beforeEdit = wallet.core.count(#liquidPrepareSend);

    await tester.showKeyboard(amountField());
    tester.testTextInput.enterText('111.131');
    await app.settle(tester, frames: 600);

    final state = app.read(sendValidationControllerProvider);
    expect(app.read(amountStateProvider), 111131);
    expect(drainFlags(wallet, from: beforeEdit), everyElement(isFalse));
    expect(state.errors, isEmpty);
    expect(find.text(t.wallet_send_error_balance_check), findsNothing);
    await app.close(tester);
  });
}
