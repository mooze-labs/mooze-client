import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/swap/domain/usecases/peg_orchestrator.dart';

import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

import '../../../../support/log_capture.dart';

Transaction _tx({
  required String id,
  required int amount,
  required Blockchain blockchain,
  required Asset asset,
  required TransactionType type,
  DateTime? createdAt,
  String? sendTxId,
  String? receiveTxId,
  Asset? fromAsset,
  Asset? toAsset,
  int? sentAmount,
}) =>
    Transaction(
      id: id,
      amount: BigInt.from(amount),
      blockchain: blockchain,
      asset: asset,
      type: type,
      status: TransactionStatus.confirmed,
      createdAt: createdAt ?? DateTime.now(),
      sendTxId: sendTxId,
      receiveTxId: receiveTxId,
      fromAsset: fromAsset,
      toAsset: toAsset,
      sentAmount: sentAmount == null ? null : BigInt.from(sentAmount),
    );

Transaction _unifiedSwap({
  required String id,
  required int sentAmount,
  required Asset fromAsset,
  required Asset toAsset,
  DateTime? createdAt,
  String? sendTxId,
  String? receiveTxId,
}) =>
    _tx(
      id: id,
      amount: sentAmount,
      blockchain: toAsset == Asset.btc ? Blockchain.bitcoin : Blockchain.liquid,
      asset: toAsset,
      type: TransactionType.swap,
      createdAt: createdAt,
      sendTxId: sendTxId,
      receiveTxId: receiveTxId,
      fromAsset: fromAsset,
      toAsset: toAsset,
      sentAmount: sentAmount,
    );

// `SharedPreferences.getInstance()` caches the singleton across the
// test process — so `setMockInitialValues` only takes effect on the
// very first call and later tests see stale state. We clear + manually
// re-seed inside the helper to keep every test hermetic.
Future<ProviderContainer> _containerWithEmptyPrefs() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await prefs.clear();
  return ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
  ]);
}

Future<ProviderContainer> _containerWithSeededPrefs(
  Map<String, Object> initial,
) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  await prefs.clear();
  for (final entry in initial.entries) {
    final value = entry.value;
    if (value is String) await prefs.setString(entry.key, value);
    if (value is int) await prefs.setInt(entry.key, value);
    if (value is bool) await prefs.setBool(entry.key, value);
    if (value is double) await prefs.setDouble(entry.key, value);
    if (value is List<String>) await prefs.setStringList(entry.key, value);
  }
  return ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PendingSwapsNotifier', () {
    late ProviderContainer container;
    late PendingSwapsNotifier notifier;

    setUp(() async {
      container = await _containerWithEmptyPrefs();
      notifier = container.read(pendingSwapsProvider.notifier);
    });

    tearDown(() => container.dispose());

    test('start inserts a new pending swap in `preparing` phase', () {
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49000),
      );

      final state = container.read(pendingSwapsProvider);
      expect(state, hasLength(1));
      expect(state.single.localId, id);
      expect(state.single.phase, PendingSwapPhase.preparing);
      expect(state.single.isPegOut, isTrue);
    });

    test('phase transitions: preparing → broadcasting → broadcasted', () {
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49000),
      );

      notifier.markBroadcasting(id);
      expect(container.read(pendingSwapsProvider).single.phase,
          PendingSwapPhase.broadcasting);

      notifier.markBroadcasted(
        id,
        breezSwapId: 'swapId123',
        breezTxId: 'aa' * 32,
      );
      final after = container.read(pendingSwapsProvider).single;
      expect(after.phase, PendingSwapPhase.broadcasted);
      expect(after.breezSwapId, 'swapId123');
      expect(after.breezTxId, 'aa' * 32);
    });

    test('reconcileWith drops swaps when both legs of a unified row are paired',
        () {
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49000),
      );
      notifier.markBroadcasted(id, breezSwapId: 'swapId123');

      notifier.reconcileWith([
        _unifiedSwap(
          id: 'swapId123',
          sentAmount: 49000,
          fromAsset: Asset.lbtc,
          toAsset: Asset.btc,
          sendTxId: 'lbtcSendId',
          receiveTxId: 'btcReceiveId',
        ),
      ]);

      expect(container.read(pendingSwapsProvider), isEmpty);
    });

    test('reconcileWith drops swap when sendTxId on a paired unified row matches',
        () {
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(60000),
        estimatedReceivedAmount: BigInt.from(58000),
      );
      notifier.markBroadcasted(id, breezTxId: 'bb' * 32);

      notifier.reconcileWith([
        _unifiedSwap(
          id: 'someUnifiedId',
          sentAmount: 58000,
          fromAsset: Asset.lbtc,
          toAsset: Asset.btc,
          sendTxId: 'bb' * 32,
          receiveTxId: 'aa' * 32,
        ),
      ]);

      expect(container.read(pendingSwapsProvider), isEmpty);
    });

    test(
        'reconcileWith falls back to amount + time matching against a paired '
        'unified swap row when no ids were captured', () {
      // Simulates `markBroadcasted` never landing (SDK errored after
      // lockup, etc.). The optimistic row has no swap id; once the
      // unifier eventually produces the fully-paired swap row, the
      // amount + time fallback drops the optimistic.
      notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(70000),
        estimatedReceivedAmount: BigInt.from(67000),
      );
      final pendingCreatedAt =
          container.read(pendingSwapsProvider).single.createdAt;

      notifier.reconcileWith([
        _unifiedSwap(
          id: 'unifiedFallback',
          sentAmount: 70000,
          fromAsset: Asset.lbtc,
          toAsset: Asset.btc,
          sendTxId: 'lbtcSend',
          receiveTxId: 'btcReceive',
          createdAt: pendingCreatedAt.add(const Duration(seconds: 30)),
        ),
        // Same shape, but a historical row from a previous swap —
        // must be ignored by the "must be after pending" guard.
        _unifiedSwap(
          id: 'unrelatedSwap',
          sentAmount: 70000,
          fromAsset: Asset.lbtc,
          toAsset: Asset.btc,
          sendTxId: 'oldSend',
          receiveTxId: 'oldReceive',
          createdAt: pendingCreatedAt.subtract(const Duration(days: 5)),
        ),
      ]);

      expect(container.read(pendingSwapsProvider), isEmpty);
    });

    test(
        'reconcileWith does NOT drop on a partial unified row (sendTxId set, '
        'receiveTxId null) — the destination leg hasn\'t landed yet', () {
      // The unifier produces a "partial" unified swap row when only
      // the send leg is observed (anchor present, claim still
      // pending). That partial row tells the unifier's story but not
      // the user's — the destination funds haven't actually arrived
      // yet, so the optimistic row must stay.
      final id = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
      );
      notifier.markBroadcasted(id, breezTxId: 'cc' * 32);

      notifier.reconcileWith([
        _unifiedSwap(
          id: 'wCaunaTNZaHv',
          sentAmount: 28000,
          fromAsset: Asset.btc,
          toAsset: Asset.lbtc,
          sendTxId: 'cc' * 32,
          // receiveTxId intentionally null — the LBTC claim hasn't
          // landed yet.
        ),
      ]);

      expect(container.read(pendingSwapsProvider), hasLength(1));
    });

    test(
        'reconcileWith does NOT match a historical LBTC receive from a '
        'previous swap (regression: new peg-in for similar amount used to '
        'collapse into the prior session\'s claim)', () {
      // Simulates the wallet's persisted history containing an LBTC
      // receive from a previous test peg-in. A brand-new peg-in for
      // a similar amount used to falsely match that historical
      // receive the instant the home list rendered, retiring the
      // optimistic row immediately and leaving the user with a bare
      // "BTC sent pending" row.
      final yesterday = DateTime.now().subtract(const Duration(hours: 6));
      final id = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
      );
      notifier.markBroadcasted(id, breezTxId: 'cc' * 32);

      notifier.reconcileWith([
        // Historical LBTC receive from a previous peg-in — similar
        // amount, within ±12h of "now", but BEFORE the optimistic
        // was created. Must NOT trigger reconciliation.
        _tx(
          id: 'prevLbtcClaim',
          amount: 27379,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.receive,
          createdAt: yesterday,
        ),
      ]);

      expect(container.read(pendingSwapsProvider), hasLength(1));
    });

    test(
        'reconcileWith drops on a real LBTC receive landing after the pending '
        'was created (peg-in success case)', () {
      notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
      );
      final pendingCreatedAt =
          container.read(pendingSwapsProvider).single.createdAt;

      notifier.reconcileWith([
        _tx(
          id: 'realLbtcClaim',
          amount: 27379,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.receive,
          createdAt: pendingCreatedAt.add(const Duration(minutes: 40)),
        ),
      ]);

      expect(container.read(pendingSwapsProvider), isEmpty);
    });

    test('reconcileWith does NOT drop pending peg-in on a raw BDK send leg',
        () {
      // This is the asymmetry vs peg-out: for peg-in the BDK send tx
      // surfaces in the persisted list long before the LBTC claim
      // arrives. If reconciliation dropped on the raw send leg the
      // user would lose the swap context for the rest of the swap.
      final id = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
      );
      notifier.markBroadcasted(id, breezTxId: 'cc' * 32);

      notifier.reconcileWith([
        // Raw BDK send leg with the captured txid — but no unified
        // swap row yet.
        _tx(
          id: 'cc' * 32,
          amount: 28000,
          blockchain: Blockchain.bitcoin,
          asset: Asset.btc,
          type: TransactionType.send,
        ),
      ]);

      expect(container.read(pendingSwapsProvider), hasLength(1));
      expect(container.read(pendingSwapsProvider).single.phase,
          PendingSwapPhase.broadcasted);
    });

    test('reconcileWith drops pending peg-in when unified swap row arrives',
        () {
      final id = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
      );
      notifier.markBroadcasted(id, breezTxId: 'cc' * 32);

      notifier.reconcileWith([
        // Raw BDK send leg still in the list…
        _tx(
          id: 'cc' * 32,
          amount: 28000,
          blockchain: Blockchain.bitcoin,
          asset: Asset.btc,
          type: TransactionType.send,
        ),
        // …plus the unifier's paired row. This one matches the
        // pending swap by `sendTxId` and direction.
        _unifiedSwap(
          id: 'wCaunaTNZaHv', // Breez anchor id
          sentAmount: 28000,
          fromAsset: Asset.btc,
          toAsset: Asset.lbtc,
          sendTxId: 'cc' * 32,
          receiveTxId: 'dd' * 32,
        ),
      ]);

      expect(container.read(pendingSwapsProvider), isEmpty);
    });

    test('reconcileWith does NOT drop peg-out optimistic row on a raw LWK send',
        () {
      // Symmetric guard: a raw LBTC send leg arriving without the
      // unified swap row must not retire the optimistic peg-out.
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49000),
      );
      notifier.markBroadcasted(id, breezTxId: 'ee' * 32);

      notifier.reconcileWith([
        _tx(
          id: 'ee' * 32,
          amount: 50000,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.send,
        ),
      ]);

      expect(container.read(pendingSwapsProvider), hasLength(1));
    });

    test(
        'reconcileWith does NOT cross-match peg-in optimistic vs peg-out swap '
        'row (or vice versa)', () {
      notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
      );

      notifier.reconcileWith([
        // Unified swap row but going the OTHER way (LBTC → BTC).
        // Direction mismatch — must NOT reconcile.
        _unifiedSwap(
          id: 'oppositeDirection',
          sentAmount: 28000,
          fromAsset: Asset.lbtc,
          toAsset: Asset.btc,
        ),
      ]);

      expect(container.read(pendingSwapsProvider), hasLength(1));
    });

    test('reconcileWith does NOT drop unrelated transactions', () {
      notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49000),
      );

      // Persisted list has only an unrelated incoming BTC tx.
      notifier.reconcileWith([
        _tx(
          id: 'unrelated',
          amount: 12345,
          blockchain: Blockchain.bitcoin,
          asset: Asset.btc,
          type: TransactionType.receive,
        ),
      ]);

      expect(container.read(pendingSwapsProvider), hasLength(1));
    });

    test('markFailed transitions to failed phase and keeps row briefly', () {
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49000),
      );
      notifier.markFailed(id, error: 'fee too low');

      final s = container.read(pendingSwapsProvider).single;
      expect(s.phase, PendingSwapPhase.failed);
      expect(s.errorMessage, 'fee too low');
      // Auto-evict timing is covered by the Future.delayed in the
      // notifier; we don't assert wall-clock removal here to keep
      // the test fast and deterministic.
    });

    test('failed rows survive reconcileWith (they have their own eviction)',
        () {
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49000),
      );
      notifier.markFailed(id, error: 'boom');

      notifier.reconcileWith([
        _tx(
          id: 'unrelated',
          amount: 1,
          blockchain: Blockchain.bitcoin,
          asset: Asset.btc,
          type: TransactionType.receive,
        ),
      ]);

      expect(container.read(pendingSwapsProvider), hasLength(1));
      expect(container.read(pendingSwapsProvider).single.phase,
          PendingSwapPhase.failed);
    });

    test('markRefundable flips phase + persists the swap address', () {
      final id = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(3000),
        estimatedReceivedAmount: BigInt.from(2900),
      );
      notifier.markBroadcasted(id, breezTxId: 'aa' * 32);

      notifier.markRefundable(id, swapAddress: 'bc1qSwapLockup...');

      final s = container.read(pendingSwapsProvider).single;
      expect(s.phase, PendingSwapPhase.refundable);
      expect(s.swapAddress, 'bc1qSwapLockup...');
    });

    test('refundable rows are NOT retired by destination-credit events', () {
      // Optimistic peg-in goes refundable (no LBTC ever arrived).
      // Even if some unrelated LBTC receive matches by amount, the
      // refundable branch in reconcileWith ignores destination credits.
      final id = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(3000),
        estimatedReceivedAmount: BigInt.from(2900),
      );
      notifier.markRefundable(id);
      final created = container.read(pendingSwapsProvider).single.createdAt;

      notifier.reconcileWith([
        // A destination-side LBTC receive that would normally retire
        // a `broadcasted` row — must NOT retire this refundable one.
        _tx(
          id: 'unrelatedLbtcCredit',
          amount: 2900,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.receive,
          createdAt: created.add(const Duration(seconds: 60)),
        ),
      ]);

      expect(container.read(pendingSwapsProvider), hasLength(1));
      expect(container.read(pendingSwapsProvider).single.phase,
          PendingSwapPhase.refundable);
    });

    test('refundable peg-in is retired when refund BTC lands back', () {
      final id = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(3000),
        estimatedReceivedAmount: BigInt.from(2900),
      );
      notifier.markRefundable(id);
      final created = container.read(pendingSwapsProvider).single.createdAt;

      notifier.reconcileWith([
        // Refund credit arrives back on the source chain (BTC), close
        // to the original sent amount minus Boltz's refund fee. The
        // 30 % tolerance covers small-amount edge cases like 3 000 sats.
        _tx(
          id: 'refundBtcTxId',
          amount: 2500,
          blockchain: Blockchain.bitcoin,
          asset: Asset.btc,
          type: TransactionType.receive,
          createdAt: created.add(const Duration(minutes: 5)),
        ),
      ]);

      expect(container.read(pendingSwapsProvider), isEmpty);
    });

    test('refundable peg-out is retired when refund LBTC lands back', () {
      // Mirror of the peg-in test, source chain = Liquid.
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49000),
      );
      notifier.markRefundable(id);
      final created = container.read(pendingSwapsProvider).single.createdAt;

      notifier.reconcileWith([
        _tx(
          id: 'refundLbtcTxId',
          amount: 49500,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.receive,
          createdAt: created.add(const Duration(minutes: 2)),
        ),
      ]);

      expect(container.read(pendingSwapsProvider), isEmpty);
    });

    test('refundable row does NOT retire on a historical source credit', () {
      // Defensive: an old BTC receive from a previous transaction
      // shouldn't be mistaken for a refund.
      final id = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(3000),
        estimatedReceivedAmount: BigInt.from(2900),
      );
      notifier.markRefundable(id);
      final created = container.read(pendingSwapsProvider).single.createdAt;

      notifier.reconcileWith([
        _tx(
          id: 'oldBtcReceive',
          amount: 2800,
          blockchain: Blockchain.bitcoin,
          asset: Asset.btc,
          type: TransactionType.receive,
          createdAt: created.subtract(const Duration(hours: 2)),
        ),
      ]);

      expect(container.read(pendingSwapsProvider), hasLength(1));
      expect(container.read(pendingSwapsProvider).single.phase,
          PendingSwapPhase.refundable);
    });

    test('peg-in flag is set when fromAsset=btc and toAsset=lbtc', () {
      final id = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49500),
      );
      final s = container
          .read(pendingSwapsProvider)
          .firstWhere((p) => p.localId == id);
      expect(s.isPegIn, isTrue);
      expect(s.isPegOut, isFalse);
    });
  });

  group('PendingSwap JSON round-trip', () {
    test('toJson / fromJson preserves every field', () {
      final original = PendingSwap(
        localId: 'pending_123_0',
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
        destination: 'bc1q...',
        phase: PendingSwapPhase.broadcasted,
        createdAt: DateTime.fromMillisecondsSinceEpoch(1717000000000),
        breezSwapId: 'wCaunaTNZaHv',
        breezTxId: 'aa' * 32,
        errorMessage: null,
        pegOrderId: 'order-1',
        payoutTxId: 'bb' * 32,
        completedAt: DateTime.fromMillisecondsSinceEpoch(1717000600000),
      );

      final round = PendingSwap.fromJson(original.toJson())!;

      expect(round.localId, original.localId);
      expect(round.fromAsset, original.fromAsset);
      expect(round.toAsset, original.toAsset);
      expect(round.sentAmount, original.sentAmount);
      expect(round.estimatedReceivedAmount, original.estimatedReceivedAmount);
      expect(round.destination, original.destination);
      expect(round.phase, original.phase);
      expect(round.createdAt, original.createdAt);
      expect(round.breezSwapId, original.breezSwapId);
      expect(round.breezTxId, original.breezTxId);
      expect(round.errorMessage, original.errorMessage);
      expect(round.pegOrderId, original.pegOrderId);
      expect(round.payoutTxId, original.payoutTxId);
      expect(round.completedAt, original.completedAt);
    });

    test('a row saved before the payout fields reads without them', () {
      final json = PendingSwap(
        localId: 'old',
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
        destination: null,
        phase: PendingSwapPhase.broadcasted,
        createdAt: DateTime.fromMillisecondsSinceEpoch(1717000000000),
      ).toJson()
        ..remove('payoutTxId')
        ..remove('completedAt');

      final round = PendingSwap.fromJson(json)!;

      expect(round.payoutTxId, isNull);
      expect(round.completedAt, isNull);
    });
  });

  group('PendingSwapsNotifier persistence', () {
    setUp(TestWidgetsFlutterBinding.ensureInitialized);

    test('start persists; a fresh notifier reads it back (hot-restart sim)',
        () async {
      // Session A: create a pending swap, capture the serialised blob.
      final containerA = await _containerWithEmptyPrefs();
      final notifierA = containerA.read(pendingSwapsProvider.notifier);
      final id = notifierA.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
      );
      notifierA.markBroadcasted(
        id,
        breezSwapId: 'wCaunaTNZaHv',
        breezTxId: 'aa' * 32,
      );

      final prefsAfterA = await SharedPreferences.getInstance();
      final blob = prefsAfterA.getString('pending_swaps_v1');
      expect(blob, isNotNull);
      containerA.dispose();

      // Session B: simulates hot restart — new container, same prefs
      // backing store. The pending row should hydrate before any
      // mutation happens.
      final containerB = await _containerWithSeededPrefs({
        'pending_swaps_v1': blob!,
      });
      final restored = containerB.read(pendingSwapsProvider);
      expect(restored, hasLength(1));
      expect(restored.single.localId, id);
      expect(restored.single.breezSwapId, 'wCaunaTNZaHv');
      expect(restored.single.phase, PendingSwapPhase.broadcasted);
      containerB.dispose();
    });

    test('clear wipes the key entirely (no empty "[]" lingering)', () async {
      final container = await _containerWithEmptyPrefs();
      final notifier = container.read(pendingSwapsProvider.notifier);
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(50000),
        estimatedReceivedAmount: BigInt.from(49000),
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('pending_swaps_v1'), isNotNull);

      notifier.clear(id);
      expect(prefs.getString('pending_swaps_v1'), isNull);
      container.dispose();
    });

    test('corrupt blob is dropped silently — fresh container starts empty',
        () async {
      final container = await _containerWithSeededPrefs({
        'pending_swaps_v1': 'not-valid-json',
      });
      expect(container.read(pendingSwapsProvider), isEmpty);
      // And the corrupt key was cleaned up so the next persist
      // doesn't have to fight with it.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('pending_swaps_v1'), isNull);
      container.dispose();
    });

    test('a corrupt blob that is dropped is logged as an error', () async {
      final logs = LogCapture();
      final container = await _containerWithSeededPrefs({
        'pending_swaps_v1': 'not-valid-json',
      });

      expect(container.read(pendingSwapsProvider), isEmpty);
      final [entry] = await logs.of('PendingSwaps', level: LogLevel.error);
      expect(entry.message, 'stored rows unreadable, dropped');
      container.dispose();
    });

    test('rows past _maxAge are filtered on load', () async {
      // Hand-craft a 7-hour-old persisted row (older than the 6h
      // ceiling). It should not survive the load filter.
      final stale = PendingSwap(
        localId: 'stale_row',
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
        destination: null,
        phase: PendingSwapPhase.broadcasted,
        createdAt: DateTime.now().subtract(const Duration(hours: 7)),
      );
      final fresh = PendingSwap(
        localId: 'fresh_row',
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(28000),
        estimatedReceivedAmount: BigInt.from(27400),
        destination: null,
        phase: PendingSwapPhase.broadcasted,
        createdAt: DateTime.now().subtract(const Duration(minutes: 10)),
      );
      // Hand-roll the persisted JSON the same way the notifier would.
      final blob =
          '[${stale.toJsonString()},${fresh.toJsonString()}]';

      final container = await _containerWithSeededPrefs({
        'pending_swaps_v1': blob,
      });

      final loaded = container.read(pendingSwapsProvider);
      expect(loaded, hasLength(1));
      expect(loaded.single.localId, 'fresh_row');
      container.dispose();
    });

    // A restart in the middle of a peg may follow its broadcast: the row
    // comes back unknown, however old, never dropped and never failed.
    test('a row the app stopped mid-swap comes back unknown, at any age',
        () async {
      PendingSwap row(String id, PendingSwapPhase phase, Duration age) =>
          PendingSwap(
            localId: id,
            fromAsset: Asset.lbtc,
            toAsset: Asset.btc,
            sentAmount: BigInt.from(30000),
            estimatedReceivedAmount: BigInt.from(29000),
            destination: null,
            phase: phase,
            createdAt: DateTime.now().subtract(age),
          );
      final rows = [
        row('preparing', PendingSwapPhase.preparing, const Duration(hours: 7)),
        row('broadcasting', PendingSwapPhase.broadcasting,
            const Duration(minutes: 1)),
        row('unknown', PendingSwapPhase.unknown, const Duration(days: 3)),
        row('old', PendingSwapPhase.broadcasted, const Duration(hours: 7)),
      ];
      final container = await _containerWithSeededPrefs({
        'pending_swaps_v1': '[${rows.map((r) => r.toJsonString()).join(',')}]',
      });

      final loaded = container.read(pendingSwapsProvider);

      expect({for (final s in loaded) s.localId: s.phase}, {
        'preparing': PendingSwapPhase.unknown,
        'broadcasting': PendingSwapPhase.unknown,
        'unknown': PendingSwapPhase.unknown,
      });
      container.dispose();
    });
  });

  group('a peg whose funding outcome is unknown', () {
    late ProviderContainer container;
    late PendingSwapsNotifier notifier;

    setUp(() async {
      container = await _containerWithEmptyPrefs();
      notifier = container.read(pendingSwapsProvider.notifier);
    });

    tearDown(() => container.dispose());

    /// An unknown peg-out row of 30 000 sats.
    String unknownRow({String? orderId, String? txid, int amount = 30000}) {
      final id = notifier.start(
        fromAsset: Asset.lbtc,
        toAsset: Asset.btc,
        sentAmount: BigInt.from(amount),
        estimatedReceivedAmount: BigInt.from(amount - 1000),
      );
      notifier.markUnknown(id, pegOrderId: orderId, fundingTxId: txid);
      return id;
    }

    StoredPeg order(
      String orderId,
      StoredPegStatus status, {
      int amount = 30000,
      PegDirection direction = PegDirection.pegOut,
      String? txid,
      String? error,
      DateTime? createdAt,
    }) => StoredPeg(
      orderId: orderId,
      direction: direction,
      amountSat: BigInt.from(amount),
      createdAt: createdAt ?? DateTime.now(),
      status: status,
      fundingTxId: txid,
      errorMessage: error,
    );

    PendingSwap rowOf(String id) =>
        container.read(pendingSwapsProvider).firstWhere((s) => s.localId == id);

    test('keeps its order and funding txid, and is never dropped by age', () {
      final id = unknownRow(orderId: 'order-1', txid: 'funding-tx');
      expect(rowOf(id).phase, PendingSwapPhase.unknown);
      expect(rowOf(id).pegOrderId, 'order-1');
      expect(rowOf(id).breezTxId, 'funding-tx');

      // Rows older than six hours go; this one stays.
      final old = notifier.state.single.copyWith();
      notifier.state = [
        PendingSwap(
          localId: old.localId,
          fromAsset: old.fromAsset,
          toAsset: old.toAsset,
          sentAmount: old.sentAmount,
          estimatedReceivedAmount: old.estimatedReceivedAmount,
          destination: null,
          phase: old.phase,
          createdAt: DateTime.now().subtract(const Duration(days: 2)),
          breezTxId: old.breezTxId,
          pegOrderId: old.pegOrderId,
        ),
      ];
      notifier.reconcileWith(const []);
      expect(rowOf(id).phase, PendingSwapPhase.unknown);
    });

    test('becomes broadcasted once its funding shows in the wallet history',
        () {
      final id = unknownRow(orderId: 'order-1', txid: 'funding-tx');
      notifier.reconcileWith([
        _tx(
          id: 'other-tx',
          amount: 30000,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.send,
        ),
      ]);
      expect(rowOf(id).phase, PendingSwapPhase.unknown);

      notifier.reconcileWith([
        _tx(
          id: 'funding-tx',
          amount: 30000,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.send,
        ),
      ]);

      expect(rowOf(id).phase, PendingSwapPhase.broadcasted);
    });

    test('settles against the stored orders, on proof only', () {
      final noOrder = unknownRow();
      final failedOrder = unknownRow(orderId: 'failed');
      final pendingOrder = unknownRow(orderId: 'pending');
      final doneOrder = unknownRow(orderId: 'done');
      final missingOrder = unknownRow(orderId: 'not-stored-yet');

      notifier.settleUnknownPegs([
        order('failed', StoredPegStatus.failed, error: 'não foi enviada'),
        order('pending', StoredPegStatus.pending, txid: 'funding-tx'),
        order('done', StoredPegStatus.completed, txid: 'done-tx'),
      ]);

      // No order of its own: the core records one before any funding, so
      // nothing left the wallet.
      expect(rowOf(noOrder).phase, PendingSwapPhase.failed);
      expect(rowOf(failedOrder).phase, PendingSwapPhase.failed);
      expect(rowOf(failedOrder).errorMessage, 'não foi enviada');
      expect(rowOf(pendingOrder).phase, PendingSwapPhase.unknown);
      expect(rowOf(pendingOrder).breezTxId, 'funding-tx');
      expect(rowOf(doneOrder).phase, PendingSwapPhase.broadcasted);
      expect(rowOf(missingOrder).phase, PendingSwapPhase.unknown);
    });

    test('without its order id, a row takes the stored order that is its own',
        () {
      final earlier = DateTime.now().subtract(const Duration(minutes: 5));
      final mine = unknownRow();
      notifier.settleUnknownPegs([
        // Before the row: an older peg.
        order('older', StoredPegStatus.pending, createdAt: earlier),
        // Another amount, another direction.
        order('other-amount', StoredPegStatus.pending, amount: 40000),
        order(
          'peg-in',
          StoredPegStatus.pending,
          direction: PegDirection.pegIn,
        ),
        order('mine', StoredPegStatus.pending, txid: 'funding-tx'),
      ]);

      expect(rowOf(mine).pegOrderId, 'mine');
      expect(rowOf(mine).breezTxId, 'funding-tx');
      expect(rowOf(mine).phase, PendingSwapPhase.unknown);

      // A second row of the same amount does not take an order already
      // taken: with none left, nothing of it went out.
      final second = unknownRow();
      notifier.settleUnknownPegs([
        order('mine', StoredPegStatus.pending, txid: 'funding-tx'),
      ]);
      expect(rowOf(mine).phase, PendingSwapPhase.unknown);
      expect(rowOf(second).phase, PendingSwapPhase.failed);
    });

    testWidgets('a failed row still goes after its eight seconds; an unknown '
        'never', (tester) async {
      final unknown = unknownRow(orderId: 'order-1');
      final failed = notifier.start(
        fromAsset: Asset.btc,
        toAsset: Asset.lbtc,
        sentAmount: BigInt.from(20000),
        estimatedReceivedAmount: BigInt.from(19000),
      );
      notifier.markFailed(failed, error: 'refused');

      await tester.pump(const Duration(seconds: 9));

      final ids = container.read(pendingSwapsProvider).map((s) => s.localId);
      expect(ids, [unknown]);
    });

    testWidgets('an order below the minimum needs attention, and its row '
        'stays past the eight seconds', (tester) async {
      final low = unknownRow(orderId: 'low');

      notifier.settleUnknownPegs([
        order('low', StoredPegStatus.insufficientAmount, txid: 'low-tx'),
      ]);
      await tester.pump(const Duration(seconds: 9));

      expect(rowOf(low).phase, PendingSwapPhase.needsAttention);
      expect(rowOf(low).breezTxId, 'low-tx');
    });
  });

  // The core follows a funded peg until SideSwap ends it, which can take
  // longer than six hours (a peg-in waits for 102 confirmations).
  group('a funded peg the core follows', () {
    late ProviderContainer container;
    late PendingSwapsNotifier notifier;

    setUp(() async {
      container = await _containerWithEmptyPrefs();
      notifier = container.read(pendingSwapsProvider.notifier);
    });

    tearDown(() => container.dispose());

    PendingSwap row(
      String id, {
      String? orderId,
      PendingSwapPhase phase = PendingSwapPhase.broadcasted,
      Duration age = const Duration(minutes: 5),
      String? error,
      String? destination,
      String? payout,
      Duration? completedAgo,
    }) =>
        PendingSwap(
          localId: id,
          fromAsset: Asset.btc,
          toAsset: Asset.lbtc,
          sentAmount: BigInt.from(30000),
          estimatedReceivedAmount: BigInt.from(29000),
          destination: destination,
          phase: phase,
          createdAt: DateTime.now().subtract(age),
          breezTxId: orderId == null ? null : 'funding-$orderId',
          errorMessage: error,
          pegOrderId: orderId,
          payoutTxId: payout,
          completedAt:
              completedAgo == null ? null : DateTime.now().subtract(completedAgo),
        );

    StoredPeg order(
      String orderId,
      StoredPegStatus status, {
      String? error,
      String? payout,
    }) =>
        StoredPeg(
          orderId: orderId,
          direction: PegDirection.pegIn,
          amountSat: BigInt.from(30000),
          createdAt: DateTime.now(),
          status: status,
          fundingTxId: 'funding-$orderId',
          payoutTxId: payout,
          errorMessage: error,
        );

    Map<String, PendingSwap> rows() =>
        {for (final s in container.read(pendingSwapsProvider)) s.localId: s};

    Transaction funding(String orderId) => _tx(
          id: 'funding-$orderId',
          amount: 30000,
          blockchain: Blockchain.bitcoin,
          asset: Asset.btc,
          type: TransactionType.send,
        );

    // SideSwap completes the order as it sends the payout; the wallet shows
    // the payout a sync later. Meanwhile the row stays, so the funding never
    // shows alone as a plain BTC send.
    test('a completed peg stays until its payout shows in the wallet history',
        () {
      notifier.state = [row('peg', orderId: 'o1')];

      notifier.settlePegs([
        order('o1', StoredPegStatus.completed, payout: 'payout-o1'),
      ]);
      notifier.reconcileWith([funding('o1')]);

      expect(rows().keys, ['peg']);
      expect(rows()['peg']!.payoutTxId, 'payout-o1');
      expect(rows()['peg']!.completedAt, isNotNull);

      // Settled again: nothing changes.
      notifier.settlePegs([
        order('o1', StoredPegStatus.completed, payout: 'payout-o1'),
      ]);
      expect(rows().keys, ['peg']);

      // The payout, dated before the row: the txid is proof by itself.
      notifier.reconcileWith([
        funding('o1'),
        _tx(
          id: 'payout-o1',
          amount: 20000,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.receive,
          createdAt: DateTime.now().subtract(const Duration(hours: 1)),
        ),
      ]);
      expect(rows(), isEmpty);
    });

    test('a completed peg leaves once the swap row names its payout', () {
      notifier.state = [row('peg', orderId: 'o1', payout: 'payout-o1')];

      notifier.reconcileWith([
        _unifiedSwap(
          id: 'funding-o1_payout-o1_swap',
          sentAmount: 1,
          fromAsset: Asset.btc,
          toAsset: Asset.lbtc,
          createdAt: DateTime.now().subtract(const Duration(days: 1)),
          sendTxId: 'funding-o1',
          receiveTxId: 'payout-o1',
        ),
      ]);

      expect(rows(), isEmpty);
    });

    test('a peg paid outside the wallet leaves when it completes', () {
      notifier.state = [
        row('external', orderId: 'o1', destination: 'bc1qexternal'),
      ];

      notifier.settlePegs([
        order('o1', StoredPegStatus.completed, payout: 'payout-o1'),
      ]);

      expect(rows(), isEmpty);
    });

    test('a payout the wallet history never shows lets the row go after '
        '30 minutes', () {
      notifier.state = [
        row('recent',
            orderId: 'o1',
            payout: 'payout-o1',
            completedAgo: const Duration(minutes: 29)),
        row('overdue',
            orderId: 'o2',
            payout: 'payout-o2',
            completedAgo: const Duration(minutes: 31)),
      ];

      notifier.reconcileWith(const []);

      expect(rows().keys, ['recent']);
    });

    test('outlives six hours at a restart, and so does a row that needs '
        'attention', () async {
      const old = Duration(hours: 7);
      final seeded = [
        row('followed', orderId: 'o1', age: old),
        row('no-order', age: old),
        row('attention',
            orderId: 'o2',
            phase: PendingSwapPhase.needsAttention,
            age: const Duration(days: 3)),
        row('failed', orderId: 'o3', phase: PendingSwapPhase.failed, age: old),
      ];
      final restarted = await _containerWithSeededPrefs({
        'pending_swaps_v1':
            '[${seeded.map((r) => r.toJsonString()).join(',')}]',
      });

      final loaded = restarted.read(pendingSwapsProvider);

      expect(loaded.map((s) => s.localId), ['followed', 'attention']);
      restarted.dispose();
    });

    test('outlives six hours in the reconcile; a row that needs attention '
        'leaves only when the user dismisses it', () {
      const old = Duration(hours: 7);
      notifier.state = [
        row('followed', orderId: 'o1', age: old),
        row('no-order', age: old),
        row('attention',
            orderId: 'o2',
            phase: PendingSwapPhase.needsAttention,
            age: const Duration(days: 3)),
      ];

      notifier.reconcileWith(const []);
      expect(rows().keys, ['followed', 'attention']);

      // The destination credit of a peg-in that went through.
      notifier.reconcileWith([
        _tx(
          id: 'credit',
          amount: 30000,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.receive,
          createdAt: DateTime.now(),
        ),
      ]);
      expect(rows().keys, ['attention']);

      notifier.clear('attention');
      expect(rows(), isEmpty);
    });

    // A credit of the same amount can be anything: SideSwap paid nothing.
    test('a row that needs attention is not taken by a credit of its amount',
        () {
      notifier.state = [
        row('attention', orderId: 'o2', phase: PendingSwapPhase.needsAttention),
      ];

      notifier.reconcileWith([
        _tx(
          id: 'credit',
          amount: 30000,
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.receive,
          createdAt: DateTime.now(),
        ),
      ]);

      expect(rows().keys, ['attention']);
    });

    test('settles against the stored orders', () {
      notifier.state = [
        row('completed', orderId: 'completed'),
        row('low', orderId: 'low'),
        row('failed', orderId: 'failed'),
        row('pending', orderId: 'pending'),
        row('young-missing', orderId: 'young-missing'),
        row('old-missing',
            orderId: 'old-missing', age: const Duration(hours: 7)),
        row('no-order'),
        row('unknown', orderId: 'low', phase: PendingSwapPhase.unknown),
      ];

      notifier.settlePegs([
        order('completed', StoredPegStatus.completed),
        order('low', StoredPegStatus.insufficientAmount),
        order('failed', StoredPegStatus.failed, error: 'Ordem não encontrada'),
        order('pending', StoredPegStatus.pending),
      ]);

      final settled = rows();
      expect(settled.keys, [
        'low',
        'failed',
        'pending',
        'young-missing',
        'no-order',
        'unknown',
      ]);
      expect(settled['low']!.phase, PendingSwapPhase.needsAttention);
      expect(settled['low']!.errorMessage, isNull);
      expect(settled['failed']!.phase, PendingSwapPhase.needsAttention);
      expect(settled['failed']!.errorMessage, 'Ordem não encontrada');
      expect(settled['pending']!.phase, PendingSwapPhase.broadcasted);
      expect(settled['young-missing']!.phase, PendingSwapPhase.broadcasted);
      // Unknown rows are `settleUnknownPegs`'s.
      expect(settled['unknown']!.phase, PendingSwapPhase.unknown);
    });

    test('with nothing settled, the rows and the storage stay as they are',
        () {
      notifier.state = [row('pending', orderId: 'pending')];
      var updates = 0;
      container.listen(pendingSwapsProvider, (_, _) => updates++);

      notifier.settlePegs([order('pending', StoredPegStatus.pending)]);

      expect(updates, 0);
    });
  });
}

/// Tiny extension only used inside this test file to keep the
/// hand-crafted blob in the "_maxAge filter" test readable.
extension on PendingSwap {
  String toJsonString() {
    final m = toJson();
    final entries = m.entries.map((e) {
      final v = e.value;
      if (v == null) return '"${e.key}":null';
      if (v is String) return '"${e.key}":"${v.replaceAll('"', r'\"')}"';
      return '"${e.key}":$v';
    }).join(',');
    return '{$entries}';
  }
}
