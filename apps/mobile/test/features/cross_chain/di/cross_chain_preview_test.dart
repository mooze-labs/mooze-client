import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_preview.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_quote.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';

import '../support/fake_cross_chain.dart';

void main() {
  test('should stay off unless a debug build sets the define', () {
    expect(crossChainPreviewEnabled, isFalse);
  });

  test('should offer the 18 routes of the core, memo on TON and Stellar', () {
    final usdt = previewRoutes.where((r) => r.coin == CrossChainCoin.usdt);
    final usdc = previewRoutes.where((r) => r.coin == CrossChainCoin.usdc);
    expect((usdt.length, usdc.length), (9, 9));
    expect(
      {
        for (final r in previewRoutes)
          if (r.needsMemo) (r.coin, r.network),
      },
      {
        (CrossChainCoin.usdt, CrossChainNetwork.ton),
        (CrossChainCoin.usdc, CrossChainNetwork.stellar),
      },
    );
  });

  test('should hand out deposit addresses no wallet can pay', () async {
    final repository = PreviewCrossChainRepository(PreviewCrossChainStore());
    final rules = FakeCrossChainAddressRules();
    for (final route in previewRoutes) {
      final created = await repository
          .createReceive(network: route.network, coin: route.coin)
          .run();
      final transfer = created.getOrElse((f) => throw f);
      expect(transfer.depositAddress, contains('PREVIEW'));
      expect(
        rules.check(route.network, transfer.depositAddress!),
        isNotNull,
        reason: '${route.network.name} must refuse the preview address',
      );
      expect(transfer.depositMemo != null, route.needsMemo);
    }
  });

  test('should "send" without a wallet and keep the transfer', () async {
    final store = PreviewCrossChainStore();
    final repository = PreviewCrossChainRepository(store);
    final quote =
        (await repository
                .sendQuote(
                  network: CrossChainNetwork.base,
                  amountUnits: 10000000000,
                  coin: CrossChainCoin.usdc,
                )
                .run())
            .getOrElse((f) => throw f);
    expect(quote.settleAmount, '98.10');

    final sent =
        (await repository
                .executeSend(
                  CrossChainSendRequest(
                    quoteId: quote.quoteId,
                    network: CrossChainNetwork.base,
                    coin: CrossChainCoin.usdc,
                    destination: evmAddress,
                    depositUnits: quote.depositUnits,
                    maxFeeSat: 100,
                  ),
                )
                .run())
            .getOrElse((f) => throw f);
    expect(sent.outcomeUnknown, isFalse);
    expect(sent.transfer.coin, CrossChainCoin.usdc);
    expect(sent.transfer.amountUnits, 10000000000);
    expect(store.transfers.single.id, sent.transfer.id);
  });

  test('should walk a transfer through its phases up to completed', () async {
    final store = PreviewCrossChainStore();
    final repository = PreviewCrossChainRepository(store);
    final tracker = PreviewCrossChainTracker(
      store,
      step: const Duration(milliseconds: 5),
      awaitingReceive: const Duration(milliseconds: 5),
    );
    addTearDown(tracker.dispose);
    final created =
        (await repository.createReceive(network: CrossChainNetwork.tron).run())
            .getOrElse((f) => throw f);

    final seen = <CrossChainPhase>{};
    final sub = tracker.transfers.listen(
      (all) => seen.add(all.firstWhere((t) => t.id == created.id).phase),
    );
    addTearDown(sub.cancel);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final done = tracker.current.firstWhere((t) => t.id == created.id);
    expect(done.phase, CrossChainPhase.completed);
    expect(done.isTerminal, isTrue);
    expect(done.amountUnits, 10000000000);
    expect(
      seen,
      containsAll([
        CrossChainPhase.depositDetected,
        CrossChainPhase.processing,
        CrossChainPhase.sending,
        CrossChainPhase.completed,
      ]),
    );
  });

  test('should keep a receive waiting for its deposit longer than the other '
      'phases', () async {
    final store = PreviewCrossChainStore();
    final repository = PreviewCrossChainRepository(store);
    final tracker = PreviewCrossChainTracker(
      store,
      step: const Duration(milliseconds: 5),
      awaitingReceive: const Duration(seconds: 5),
    );
    addTearDown(tracker.dispose);
    final receive =
        (await repository.createReceive(network: CrossChainNetwork.tron).run())
            .getOrElse((f) => throw f);
    final send =
        (await repository
                .executeSend(
                  const CrossChainSendRequest(
                    quoteId: 'q',
                    network: CrossChainNetwork.tron,
                    destination: 'T-dest',
                    depositUnits: 10000000000,
                    maxFeeSat: 100,
                  ),
                )
                .run())
            .getOrElse((f) => throw f)
            .transfer;

    await Future<void>.delayed(const Duration(milliseconds: 200));

    CrossChainPhase phaseOf(String id) =>
        tracker.current.firstWhere((t) => t.id == id).phase;
    // The send went its way; the receive still shows its address.
    expect(phaseOf(send.id), CrossChainPhase.completed);
    expect(phaseOf(receive.id), CrossChainPhase.awaitingDeposit);
  });

  test('should never round through a double', () {
    expect(previewSettleAmount(2000000000), '19.62');
    expect(previewSettleAmount(1), '0.00');
    expect(previewSettleAmount(6000000000000), '58860.00');
  });
}
