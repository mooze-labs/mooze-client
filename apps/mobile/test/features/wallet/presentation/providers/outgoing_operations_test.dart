import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/fee_speed_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_onchain_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/pending_operation_banner.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/review_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets/buttons/slide_to_confirm_button.dart';

import '../../../../support/fake_prices.dart';
import '../../../../support/fake_wallet.dart';
import '../../../../support/log_capture.dart';
import '../../../../support/pump_app.dart';

const _btcDestination = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';

OutgoingOperationDto _op({
  String id = 'op-1',
  OperationStateDto state = OperationStateDto.unknown,
  ChainDto wallet = ChainDto.bitcoin,
  bool? blocks,
}) => OutgoingOperationDto(
  localId: id,
  kind: wallet == ChainDto.bitcoin
      ? OperationKindDto.btcSend
      : OperationKindDto.liquidSend,
  wallet: wallet,
  state: state,
  blocksWallet:
      blocks ??
      const {
        OperationStateDto.signed,
        OperationStateDto.submitting,
        OperationStateDto.unknown,
      }.contains(state),
  createdAtMs: BigInt.from(1700000000000),
  destination: _btcDestination,
  amountSat: BigInt.from(100000),
  feeSat: BigInt.from(150),
  txid: 'tx-1',
);

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  group('the journal provider', () {
    late FakeWallet wallet;
    late ProviderContainer c;

    setUp(() async {
      wallet = await FakeWallet.connect();
      c = ProviderContainer(overrides: wallet.overrides);
      addTearDown(c.dispose);
    });

    test('an unknown send blocks its wallet only', () async {
      wallet.core.returns(#opsList, [_op()]);

      final ops = await c.read(outgoingOperationsProvider.future);

      expect(ops.single.state, OperationState.unknown);
      expect(ops.single.outcomeUnknown, isTrue);
      expect(
        c.read(blockingOperationProvider(ChainId.bitcoin))?.localId,
        'op-1',
      );
      expect(c.read(blockingOperationProvider(ChainId.liquid)), isNull);
    });

    test('a check asks the core about each wallet with an open operation, '
        'then reads the journal again', () async {
      wallet.core.returns(#opsList, [
        _op(),
        _op(
          id: 'op-2',
          wallet: ChainDto.liquid,
          state: OperationStateDto.rejected,
        ),
        _op(id: 'op-3', state: OperationStateDto.succeeded),
      ], once: true);
      wallet.core.returns(#opsCheck, const <OutgoingOperationDto>[]);
      await c.read(outgoingOperationsProvider.future);
      wallet.core.returns(#opsList, [_op(state: OperationStateDto.succeeded)]);

      await c.read(outgoingOperationsProvider.notifier).checkStatus();

      final asked = wallet.core
          .callsTo(#opsCheck)
          .map((call) => call.arg<ChainDto>('wallet'))
          .toSet();
      expect(asked, {ChainDto.bitcoin, ChainDto.liquid});
      expect(c.read(blockingOperationProvider(ChainId.bitcoin)), isNull);
    });

    test('a failed check leaves the outcome unknown', () async {
      wallet.core.returns(#opsList, [_op()]);
      wallet.core.fails(#opsCheck, CoreErrorKind.network);
      await c.read(outgoingOperationsProvider.future);

      await c.read(outgoingOperationsProvider.notifier).checkStatus();

      expect(c.read(blockingOperationProvider(ChainId.bitcoin)), isNotNull);
    });

    test('a failed check is logged, and the other wallets are still checked, '
        'with every record left as it was', () async {
      wallet.core.returns(#opsList, [
        _op(),
        _op(id: 'op-2', wallet: ChainDto.liquid),
      ]);
      wallet.core.fails(#opsCheck, CoreErrorKind.network, once: true);
      wallet.core.returns(#opsCheck, const <OutgoingOperationDto>[]);
      await c.read(outgoingOperationsProvider.future);
      final logs = LogCapture();

      await c.read(outgoingOperationsProvider.notifier).checkStatus();

      expect(wallet.core.callsTo(#opsCheck), hasLength(2));
      final failed = await logs.of(
        'OutgoingOperations',
        level: LogLevel.warning,
      );
      expect(failed, hasLength(1));
      expect(failed.single.message, startsWith('status check of '));
      expect(c.read(blockingOperationProvider(ChainId.bitcoin)), isNotNull);
      expect(c.read(blockingOperationProvider(ChainId.liquid)), isNotNull);
    });

    test(
      'a rebroadcast sends the operation id and reads the journal again',
      () async {
        wallet.core.returns(#opsList, [_op()], once: true);
        wallet.core.returns(
          #opsRebroadcast,
          _op(state: OperationStateDto.submitted),
        );
        await c.read(outgoingOperationsProvider.future);
        wallet.core.returns(#opsList, [
          _op(state: OperationStateDto.submitted),
        ]);

        await c.read(outgoingOperationsProvider.notifier).rebroadcast('op-1');

        expect(
          wallet.core.callsTo(#opsRebroadcast).single.arg<String>('localId'),
          'op-1',
        );
        expect(c.read(blockingOperationProvider(ChainId.bitcoin)), isNull);
      },
    );

    test('each successful sync counts in the journal of its wallet', () async {
      await wallet.bitcoin.sync();
      await wallet.liquid.sync();
      expect(
        wallet.core
            .callsTo(#opsRecordSync)
            .map((c) => c.arg<ChainDto>('wallet')),
        [ChainDto.bitcoin, ChainDto.liquid],
      );
    });
  });

  testWidgets('while an operation is open the journal is checked every '
      'minute, and stops once it settles', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.returns(#opsList, [_op()], once: true);
    wallet.core.returns(#opsCheck, const <OutgoingOperationDto>[]);
    wallet.core.returns(#opsList, [_op(state: OperationStateDto.succeeded)]);
    final c = ProviderContainer(overrides: wallet.overrides);
    addTearDown(c.dispose);
    c.listen(outgoingOperationsProvider, (_, _) {});
    await tester.pump();

    await tester.pump(OutgoingOperationsNotifier.pollInterval);
    await tester.pump();
    expect(wallet.core.count(#opsCheck), 1);

    await tester.pump(OutgoingOperationsNotifier.pollInterval * 3);
    expect(wallet.core.count(#opsCheck), 1, reason: 'nothing open any more');
  });

  testWidgets('the banner tells not to send again, and its check clears it '
      'once the core settles the payment', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.returns(#opsList, [_op()], once: true);
    wallet.core.returns(#opsCheck, const <OutgoingOperationDto>[]);
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: PendingOperationBanner()),
      wallet: wallet,
    );
    await app.settle(tester);
    expect(find.text(t.ops_unknown_body), findsOneWidget);
    wallet.core.returns(#opsList, [_op(state: OperationStateDto.succeeded)]);

    await tester.tap(find.text(t.ops_check_status));
    await app.settle(tester);

    expect(wallet.core.count(#opsCheck), 1);
    expect(find.text(t.ops_unknown_body), findsNothing);
    await app.close(tester);
  });

  testWidgets('Review stays off while a send of the same wallet is unknown', (
    tester,
  ) async {
    final wallet = await FakeWallet.connect();
    wallet.balances[Asset.btc] = BigInt.from(1000000);
    wallet.core.returns(#opsList, [_op()]);
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: ReviewButton()),
      wallet: wallet,
      stubs: const ['/send-funds/review-onchain'],
      overrides: [
        seededPrices({Asset.btc: 500000}),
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
    await app.settle(tester);

    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);
    expect(wallet.core.count(#bitcoinPrepareSend), 0, reason: 'nothing built');

    // Once the core settles the payment, Review works again.
    wallet.core.returns(
      #bitcoinPrepareSend,
      draftDto(
        id: 'draft-1',
        destination: _btcDestination,
        amountSat: 100000,
        feeSat: 282,
      ),
    );
    wallet.core.returns(#opsList, [_op(state: OperationStateDto.succeeded)]);
    await app.read(outgoingOperationsProvider.notifier).reload();
    await tester.pump();
    await tester.tap(find.text(t.wallet_send_review_transaction));
    await app.settle(tester);
    expect(wallet.core.count(#bitcoinPrepareSend), 1);
    expect(app.stubs.locations, ['/send-funds/review-onchain']);
    await app.close(tester);
  });

  testWidgets('the on-chain slide stays off while a send of the wallet is '
      'unknown', (tester) async {
    final wallet = await FakeWallet.connect();
    wallet.core.returns(#opsList, [_op()]);
    final app = await pumpApp(
      tester,
      home: const ReviewOnchainTransactionScreen(),
      wallet: wallet,
      overrides: [
        seededPrices({Asset.btc: 500000}),
      ],
      before: (c) => c.read(preparedPsbtProvider.notifier).state =
          PreparedOnchainBitcoinTransaction(
            draftId: 'btc-draft',
            destination: _btcDestination,
            amount: BigInt.from(100000),
            networkFees: BigInt.from(150),
            drain: false,
          ),
    );
    await app.settle(tester);

    expect(
      tester
          .widget<SlideToConfirmButton>(find.byType(SlideToConfirmButton))
          .isEnabled,
      isFalse,
    );
    await slideToConfirm(tester);
    await app.settle(tester);
    expect(wallet.core.count(#bitcoinConfirmSend), 0);
    await app.close(tester);
  });
}
