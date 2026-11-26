import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mooze_mobile/features/swap/domain/usecases/peg_orchestrator.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

/// Phases an optimistic peg swap moves through between "user confirmed
/// the swap" and "the persisted transaction store has caught up".
///
/// The pipeline is intentionally short: once the persisted store
/// surfaces a matching row (`pendingSwapsReconciliationProvider` does
/// the match), the optimistic record is dropped and the home list
/// renders the real one instead.
enum PendingSwapPhase {
  /// User confirmed, the SDK call is being prepared (address fetch,
  /// fee estimate, audit row recorded).
  preparing,

  /// SDK call is in-flight — the LBTC PSET is being signed and handed
  /// to the Boltz lockup / Breez chain-swap broadcaster.
  broadcasting,

  /// SDK returned a Payment. The lockup tx is on the wire; we are
  /// waiting for the persisted store to surface the Breez swap row
  /// (then `reconcile` retires the optimistic entry).
  broadcasted,

  /// SDK or repository returned an error. Rendered briefly as a red
  /// row, then auto-evicted after [_failedRetentionDuration].
  failed,

  /// Boltz / Breez has flagged the swap as refundable — typically
  /// because the lockup tx never reached the expected amount, the
  /// swap timed out, or the claim path is otherwise blocked. The
  /// optimistic row stops looking like "in progress" and switches to
  /// a refund-focused affordance ("Tap to claim refund") that hands
  /// off to the existing `GetRefundScreen` flow. Stays in this phase
  /// until either the refund BTC lands back in the wallet (reconciler
  /// retires it) or [_maxAge] expires.
  refundable,

  /// The funding may be on the network: no answer settled its broadcast,
  /// or the app stopped mid-swap. Never evicted by time. It becomes
  /// [broadcasted] once the funding shows in the wallet history, and
  /// [failed] once the core proves nothing left the wallet (see
  /// [PendingSwapsNotifier.settleUnknownPegs]).
  unknown,

  /// The deposit reached SideSwap, which ended the peg without paying it
  /// out: below its minimum (no [PendingSwap.errorMessage]), or failed
  /// (the core's reason in [PendingSwap.errorMessage]). Never evicted by
  /// time or by the wallet history: the user dismisses it.
  needsAttention,
}

class PendingSwap {
  final String localId;
  final Asset fromAsset;
  final Asset toAsset;
  final BigInt sentAmount;
  final BigInt estimatedReceivedAmount;

  /// For a peg, the payout address the user named outside the wallet; null
  /// when the payout comes to the wallet.
  final String? destination;
  final PendingSwapPhase phase;
  final DateTime createdAt;
  final String? breezSwapId;
  final String? breezTxId;
  final String? errorMessage;
  // Boltz swap address (source-chain lockup destination). Captured
  // when available so the refund watcher can match this row against
  // `RefundableSwap.swapAddress` exactly, instead of relying on the
  // weaker amount + time heuristic.
  final String? swapAddress;

  /// The SideSwap peg order, once known.
  final String? pegOrderId;

  /// The payout of a completed peg that the wallet history does not show
  /// yet, and when the app saw the order complete. The row stays until the
  /// payout shows, so the funding never stands alone as a plain send.
  final String? payoutTxId;
  final DateTime? completedAt;

  const PendingSwap({
    required this.localId,
    required this.fromAsset,
    required this.toAsset,
    required this.sentAmount,
    required this.estimatedReceivedAmount,
    required this.destination,
    required this.phase,
    required this.createdAt,
    this.breezSwapId,
    this.breezTxId,
    this.errorMessage,
    this.swapAddress,
    this.pegOrderId,
    this.payoutTxId,
    this.completedAt,
  });

  bool get isPegOut => fromAsset == Asset.lbtc && toAsset == Asset.btc;
  bool get isPegIn => fromAsset == Asset.btc && toAsset == Asset.lbtc;

  PendingSwap copyWith({
    PendingSwapPhase? phase,
    String? breezSwapId,
    String? breezTxId,
    String? errorMessage,
    String? swapAddress,
    String? pegOrderId,
    String? payoutTxId,
    DateTime? completedAt,
  }) {
    return PendingSwap(
      localId: localId,
      fromAsset: fromAsset,
      toAsset: toAsset,
      sentAmount: sentAmount,
      estimatedReceivedAmount: estimatedReceivedAmount,
      destination: destination,
      createdAt: createdAt,
      phase: phase ?? this.phase,
      breezSwapId: breezSwapId ?? this.breezSwapId,
      breezTxId: breezTxId ?? this.breezTxId,
      errorMessage: errorMessage ?? this.errorMessage,
      swapAddress: swapAddress ?? this.swapAddress,
      pegOrderId: pegOrderId ?? this.pegOrderId,
      payoutTxId: payoutTxId ?? this.payoutTxId,
      completedAt: completedAt ?? this.completedAt,
    );
  }

  /// Serialise to JSON for SharedPreferences persistence.
  /// `Asset` round-trips via its [Asset.id] (the stable hex asset id),
  /// not its enum `.name` — that getter is overridden on `Asset` to
  /// return a human-facing label like "Bitcoin", which `Asset.values
  /// .byName()` can't resolve. Phase uses the enum identifier name
  /// (no override there). `BigInt`s as decimal strings; timestamp as
  /// ms-since-epoch.
  Map<String, dynamic> toJson() => {
        'localId': localId,
        'fromAsset': fromAsset.id,
        'toAsset': toAsset.id,
        'sentAmount': sentAmount.toString(),
        'estimatedReceivedAmount': estimatedReceivedAmount.toString(),
        'destination': destination,
        'phase': phase.name,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'breezSwapId': breezSwapId,
        'breezTxId': breezTxId,
        'errorMessage': errorMessage,
        'swapAddress': swapAddress,
        'pegOrderId': pegOrderId,
        'payoutTxId': payoutTxId,
        'completedAt': completedAt?.millisecondsSinceEpoch,
      };

  /// The stored swap, or `null` when one of its assets is not one Mooze
  /// knows: a record that cannot be shown truthfully is dropped.
  static PendingSwap? fromJson(Map<String, dynamic> json) {
    final fromAsset = Asset.tryFromId(json['fromAsset'] as String);
    final toAsset = Asset.tryFromId(json['toAsset'] as String);
    if (fromAsset == null || toAsset == null) return null;
    return PendingSwap(
      localId: json['localId'] as String,
      fromAsset: fromAsset,
      toAsset: toAsset,
      sentAmount: BigInt.parse(json['sentAmount'] as String),
      estimatedReceivedAmount:
          BigInt.parse(json['estimatedReceivedAmount'] as String),
      destination: json['destination'] as String?,
      phase: PendingSwapPhase.values.byName(json['phase'] as String),
      createdAt:
          DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
      breezSwapId: json['breezSwapId'] as String?,
      breezTxId: json['breezTxId'] as String?,
      errorMessage: json['errorMessage'] as String?,
      swapAddress: json['swapAddress'] as String?,
      pegOrderId: json['pegOrderId'] as String?,
      payoutTxId: json['payoutTxId'] as String?,
      completedAt: switch (json['completedAt']) {
        final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
        _ => null,
      },
    );
  }
}

/// Optimistic-swap store. Persists to SharedPreferences so hot
/// restarts and full app kills don't strand the user with "where did
/// my money go" mid-swap — on cold start the saved rows hydrate
/// before the home list mounts and the reconciler picks up where it
/// left off as soon as the V2 store finishes its first emission.
///
/// Storage layout: a single JSON-encoded array under [_storageKey].
/// Schema is name-keyed (enums) and string-keyed (BigInt as decimal
/// string) so we can evolve the value types without silently
/// remapping older rows. If parsing fails (corrupt blob, mid-schema
/// version skew), the blob is dropped and state starts empty —
/// degraded path, not a crash.
class PendingSwapsNotifier extends Notifier<List<PendingSwap>> {
  static const _storageKey = 'pending_swaps_v1';
  static const _failedRetentionDuration = Duration(seconds: 8);
  // Defensive cap: a swap that never gets reconciled (SDK crashed
  // mid-flight, the persisted store never surfaced the destination
  // credit) shouldn't sit in storage forever. Filtered out both on
  // load (so a stale row from days ago doesn't haunt the home list)
  // and on every `reconcileWith` pass.
  static const _maxAge = Duration(hours: 6);

  /// How long the row of a completed peg waits for its payout to show in
  /// the wallet history. Past it, the row leaves as the order did.
  static const _payoutGrace = Duration(minutes: 30);

  /// Phases a swap is in only while its funding call runs.
  static const _interrupted = {
    PendingSwapPhase.preparing,
    PendingSwapPhase.broadcasting,
  };

  /// Rows that proof or the user ends, never their age: an unknown row, a
  /// row that needs the user's attention, and the row of a funded peg,
  /// which the core follows until SideSwap ends it (see [settlePegs]).
  static bool _outlivesMaxAge(PendingSwap s) =>
      s.phase == PendingSwapPhase.unknown ||
      s.phase == PendingSwapPhase.needsAttention ||
      (s.phase == PendingSwapPhase.broadcasted && s.pegOrderId != null);

  // Monotonic counter on top of the timestamp so two starts within
  // the same millisecond get unique ids.
  int _seq = 0;

  late final SharedPreferences _prefs;

  @override
  List<PendingSwap> build() {
    _prefs = ref.read(sharedPreferencesProvider);
    return _loadFromPrefs();
  }

  /// Forgets every swap, shown and saved, when the wallet is deleted.
  /// Throws if they may still be saved.
  Future<void> clearAll() async {
    state = const [];
    if (!await _prefs.remove(_storageKey)) {
      throw StateError('pending swaps were not removed');
    }
  }

  void markRefundable(String localId, {String? swapAddress}) {
    state = [
      for (final s in state)
        if (s.localId == localId)
          s.copyWith(
            phase: PendingSwapPhase.refundable,
            swapAddress: swapAddress,
          )
        else
          s,
    ];
    _persist();
  }

  List<PendingSwap> _loadFromPrefs() {
    final raw = _prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = (jsonDecode(raw) as List)
          .cast<Map<String, dynamic>>()
          .map(PendingSwap.fromJson)
          .whereType<PendingSwap>()
          .toList(growable: false);
      final now = DateTime.now();
      return [
        for (final s in list)
          // A swap the app stopped in the middle of may have sent its
          // funding: unknown, never dropped by age.
          if (_interrupted.contains(s.phase))
            s.copyWith(phase: PendingSwapPhase.unknown)
          else if (_outlivesMaxAge(s) ||
              now.difference(s.createdAt) <= _maxAge)
            s,
      ];
    } catch (e, st) {
      // Schema change, partial write, or someone tampered with the
      // value — log + drop, never crash on a cold start. The core's
      // journal still holds every operation, and keeps its wallet blocked
      // while the outcome is unknown.
      AppLoggerService().caught(
          'PendingSwaps', 'stored rows unreadable, dropped', e,
          stackTrace: st, level: LogLevel.error);
      _prefs.remove(_storageKey);
      return const [];
    }
  }

  void _persist() {
    if (state.isEmpty) {
      // Avoid leaving an empty "[]" string under the key — clean
      // wipe keeps hot-restart's first read trivial.
      _prefs.remove(_storageKey);
      return;
    }
    final json =
        jsonEncode(state.map((s) => s.toJson()).toList(growable: false));
    _prefs.setString(_storageKey, json);
  }

  String start({
    required Asset fromAsset,
    required Asset toAsset,
    required BigInt sentAmount,
    required BigInt estimatedReceivedAmount,
    String? destination,
  }) {
    final localId = 'pending_${DateTime.now().millisecondsSinceEpoch}_${_seq++}';
    final swap = PendingSwap(
      localId: localId,
      fromAsset: fromAsset,
      toAsset: toAsset,
      sentAmount: sentAmount,
      estimatedReceivedAmount: estimatedReceivedAmount,
      destination: destination,
      phase: PendingSwapPhase.preparing,
      createdAt: DateTime.now(),
    );
    state = [...state, swap];
    _persist();
    return localId;
  }

  void markBroadcasting(String localId) {
    _updatePhase(localId, PendingSwapPhase.broadcasting);
  }

  void markBroadcasted(
    String localId, {
    String? breezSwapId,
    String? breezTxId,
    String? pegOrderId,
  }) {
    state = [
      for (final s in state)
        if (s.localId == localId)
          s.copyWith(
            phase: PendingSwapPhase.broadcasted,
            breezSwapId: breezSwapId,
            breezTxId: breezTxId,
            pegOrderId: pegOrderId,
          )
        else
          s,
    ];
    _persist();
  }

  /// The funding may be on the network. The row stays until its outcome
  /// is proven, whatever its age, and offers no retry.
  void markUnknown(
    String localId, {
    String? pegOrderId,
    String? fundingTxId,
  }) {
    state = [
      for (final s in state)
        if (s.localId == localId)
          s.copyWith(
            phase: PendingSwapPhase.unknown,
            pegOrderId: pegOrderId,
            breezTxId: fundingTxId,
          )
        else
          s,
    ];
    _persist();
  }

  /// Settles the unknown rows against the peg orders the core stored.
  ///
  /// The core records an order before any of its funding goes out, so a
  /// row with no order of its own proves nothing left the wallet. A failed
  /// order fails its row; a completed one went out, and so did one below
  /// SideSwap's minimum, which needs the user's attention. A pending order
  /// keeps its row unknown, with the funding txid it learns.
  void settleUnknownPegs(List<StoredPeg> stored) {
    if (!state.any((s) => s.phase == PendingSwapPhase.unknown)) return;
    final claimed = {
      for (final s in state)
        if (s.pegOrderId != null) s.pegOrderId!,
    };
    final failed = <String, String?>{};
    final next = <PendingSwap>[];
    for (final row in state) {
      if (row.phase != PendingSwapPhase.unknown) {
        next.add(row);
        continue;
      }
      final order = row.pegOrderId != null
          ? stored.where((p) => p.orderId == row.pegOrderId).firstOrNull
          : _orderOf(row, stored, claimed);
      if (order == null) {
        if (row.pegOrderId == null) {
          failed[row.localId] = null;
        }
        next.add(row);
        continue;
      }
      claimed.add(order.orderId);
      final adopted = row.copyWith(
        pegOrderId: order.orderId,
        breezTxId: order.fundingTxId,
      );
      switch (order.status) {
        case StoredPegStatus.pending:
          next.add(adopted);
        case StoredPegStatus.completed:
          next.add(adopted.copyWith(phase: PendingSwapPhase.broadcasted));
        case StoredPegStatus.insufficientAmount:
          // The deposit went out and reached SideSwap.
          next.add(adopted.copyWith(phase: PendingSwapPhase.needsAttention));
        case StoredPegStatus.failed:
          next.add(adopted);
          failed[row.localId] = order.errorMessage;
      }
    }
    state = next;
    _persist();
    failed.forEach((localId, error) => markFailed(localId, error: error));
  }

  /// The order stored for [row]: same direction and amount, created after
  /// the row, and no other row's.
  static StoredPeg? _orderOf(
    PendingSwap row,
    List<StoredPeg> stored,
    Set<String> claimed,
  ) {
    const grace = Duration(seconds: 5);
    for (final order in stored) {
      if (claimed.contains(order.orderId)) continue;
      if (order.direction.isPegIn != row.isPegIn) continue;
      if (order.amountSat != row.sentAmount) continue;
      if (order.createdAt.isBefore(row.createdAt.subtract(grace))) continue;
      return order;
    }
    return null;
  }

  /// Settles the rows of funded pegs against the orders the core stored.
  ///
  /// Such a row outlives [_maxAge] while its order is pending: the core
  /// follows it until SideSwap ends it. A completed order whose payout
  /// comes to the wallet keeps the row until the payout shows in the wallet
  /// history ([reconcileWith]), for at most [_payoutGrace]; one paid outside
  /// the wallet, or without a payout, takes the row out. One SideSwap ended
  /// without paying out turns it into a row that needs the user's
  /// attention, with the reason of a failed order. A row whose order the
  /// core does not have ages out as before.
  void settlePegs(List<StoredPeg> stored) {
    final now = DateTime.now();
    final next = <PendingSwap>[];
    var changed = false;
    for (final row in state) {
      final orderId = row.pegOrderId;
      if (row.phase != PendingSwapPhase.broadcasted || orderId == null) {
        next.add(row);
        continue;
      }
      final order = stored.where((p) => p.orderId == orderId).firstOrNull;
      switch (order?.status) {
        case StoredPegStatus.pending:
          next.add(row);
        case null:
          if (now.difference(row.createdAt) <= _maxAge) {
            next.add(row);
          } else {
            changed = true;
          }
        case StoredPegStatus.completed:
          final payout = order!.payoutTxId;
          if (payout == null || row.destination != null) {
            // Nothing of it will show in the wallet history.
            changed = true;
          } else if (row.payoutTxId == null) {
            next.add(row.copyWith(payoutTxId: payout, completedAt: now));
            changed = true;
          } else {
            next.add(row);
          }
        case StoredPegStatus.insufficientAmount:
          next.add(row.copyWith(phase: PendingSwapPhase.needsAttention));
          changed = true;
        case StoredPegStatus.failed:
          next.add(row.copyWith(
            phase: PendingSwapPhase.needsAttention,
            errorMessage: order!.errorMessage,
          ));
          changed = true;
      }
    }
    if (!changed) return;
    state = next;
    _persist();
  }

  void markFailed(String localId, {String? error}) {
    state = [
      for (final s in state)
        if (s.localId == localId)
          s.copyWith(
            phase: PendingSwapPhase.failed,
            errorMessage: error,
          )
        else
          s,
    ];
    _persist();
    // Auto-evict failed rows after a short window so they show up,
    // communicate the failure, and then make space for the user to
    // retry without manual cleanup.
    Future.delayed(_failedRetentionDuration, () => clear(localId));
  }

  void clear(String localId) {
    state = [for (final s in state) if (s.localId != localId) s];
    _persist();
  }

  /// Called by [pendingSwapsReconciliationProvider] every time the
  /// persisted transaction list updates. Drops any optimistic row
  /// that the real store has caught up to, and any row that has
  /// outlived [_maxAge] (see [_outlivesMaxAge]).
  void reconcileWith(List<Transaction> persisted) {
    if (state.isEmpty) return;

    final now = DateTime.now();
    final survivors = <PendingSwap>[];
    var changed = false;
    for (final pending in state) {
      if (pending.phase == PendingSwapPhase.unknown) {
        // Never by age: only proof settles it.
        if (_isReconciled(pending, persisted)) continue;
        if (_isFundingSeen(pending, persisted)) {
          // The funding is in the wallet history: it went out.
          survivors.add(pending.copyWith(phase: PendingSwapPhase.broadcasted));
          changed = true;
          continue;
        }
        survivors.add(pending);
        continue;
      }
      if (pending.phase == PendingSwapPhase.needsAttention) {
        // Only the user dismisses it.
        survivors.add(pending);
        continue;
      }
      if (now.difference(pending.createdAt) > _maxAge &&
          !_outlivesMaxAge(pending)) {
        continue;
      }
      if (pending.phase == PendingSwapPhase.failed) {
        // Let the time-based eviction in `markFailed` handle these.
        survivors.add(pending);
        continue;
      }
      if (pending.phase == PendingSwapPhase.refundable) {
        // Refundable rows retire when the refund BTC lands back in
        // the wallet (a source-chain credit), not when the swap's
        // destination credit shows up — that one's never coming.
        if (_isRefundLanded(pending, persisted)) continue;
        survivors.add(pending);
        continue;
      }
      final completedAt = pending.completedAt;
      if (completedAt != null && now.difference(completedAt) > _payoutGrace) {
        // The wallet history never showed the payout.
        continue;
      }
      if (_isReconciled(pending, persisted)) {
        continue;
      }
      survivors.add(pending);
    }

    if (changed || survivors.length != state.length) {
      state = survivors;
      _persist();
    }
  }

  void _updatePhase(String localId, PendingSwapPhase phase) {
    state = [
      for (final s in state)
        if (s.localId == localId) s.copyWith(phase: phase) else s,
    ];
    _persist();
  }
}

/// Refund landed on the source chain — peg-in's BTC refunded back
/// into the BDK wallet, or peg-out's LBTC refunded back into LWK.
/// Lighter than [_isReconciled]: no direction match against unified
/// swap rows (the refund tx is a plain receive, never paired by the
/// unifier into a swap row), and the amount tolerance is wider
/// because Boltz deducts its refund fee on top of the swap fee.
bool _isRefundLanded(PendingSwap pending, List<Transaction> persisted) {
  // Refund returns to the *source* chain (where the lockup came
  // from), not the destination — that's the whole point of a refund.
  final sourceBlockchain =
      pending.isPegIn ? Blockchain.bitcoin : Blockchain.liquid;
  final sourceAsset = pending.fromAsset;
  const window = Duration(hours: 12);
  const grace = Duration(seconds: 5);

  for (final t in persisted) {
    if (t.type != TransactionType.receive) continue;
    if (t.blockchain != sourceBlockchain || t.asset != sourceAsset) continue;
    final delta = t.createdAt.difference(pending.createdAt);
    if (delta < -grace) continue;
    if (delta > window) continue;
    // Wider tolerance — Boltz refund fee + miner fee can take a
    // noticeable chunk on small amounts (this is exactly the test
    // amount we're shipping, 3000 sats).
    if (_amountsApproxMatch(t.amount, pending.sentAmount, 0.30)) return true;
  }
  return false;
}

/// The funding transaction of [pending] is in the wallet history.
bool _isFundingSeen(PendingSwap pending, List<Transaction> persisted) {
  final txid = pending.breezTxId;
  if (txid == null) return false;
  return persisted.any((t) => t.id == txid || t.sendTxId == txid);
}

bool _isReconciled(PendingSwap pending, List<Transaction> persisted) {
  // The optimistic row should retire only when the *destination*
  // credit is actually visible — peg-in: an LBTC receive on Liquid;
  // peg-out: a BTC receive on Bitcoin. That's what tells the user
  // "your money actually arrived". Anything else — raw send legs,
  // partial unified swap rows that the unifier built before the
  // claim landed, historical LBTC receives from previous swaps —
  // leaves the optimistic row in place so the "in progress"
  // narrative survives.
  //
  // Critical: the matching persisted row must have been observed
  // *after* the optimistic was created. Otherwise an old LBTC
  // receive from a previous test swap with a similar amount falsely
  // retires the brand-new optimistic the instant the home list
  // renders (which is the bug the user just hit).
  //
  // The payout of a completed peg is proof by itself, whatever the date
  // the history gives it.
  final payout = pending.payoutTxId;
  if (payout != null &&
      persisted.any(
        (t) => t.id == payout || t.sendTxId == payout || t.receiveTxId == payout,
      )) {
    return true;
  }
  final destBlockchain =
      pending.isPegIn ? Blockchain.liquid : Blockchain.bitcoin;
  final destAsset = pending.toAsset;
  const window = Duration(hours: 12);
  // Small grace for clock skew between device wall time and the
  // chain timestamps copied into the V2 store.
  const grace = Duration(seconds: 5);

  for (final t in persisted) {
    final delta = t.createdAt.difference(pending.createdAt);
    if (delta < -grace) continue; // historical — belongs to a previous swap
    if (delta > window) continue; // far future — clock skew or sync clamp

    // Case 1: unified swap row that already has the receive leg
    // paired by the unifier (peg-in/out both halves observed).
    if (_isUnifiedSwapMatchingDirection(t, pending) && t.receiveTxId != null) {
      if (_idsMatch(t, pending)) return true;
      final sent = t.sentAmount ?? t.amount;
      if (_amountsApproxMatch(sent, pending.sentAmount, 0.10)) return true;
    }

    // Case 2: a raw receive of the destination asset on its rail —
    // the user can now see the funds landed even if the unifier
    // hasn't paired the legs yet.
    if (t.type == TransactionType.receive &&
        t.asset == destAsset &&
        t.blockchain == destBlockchain) {
      if (_amountsApproxMatch(t.amount, pending.sentAmount, 0.10)) return true;
    }
  }
  return false;
}

bool _isUnifiedSwapMatchingDirection(Transaction t, PendingSwap pending) {
  if (t.type != TransactionType.swap) return false;
  if (pending.isPegIn) {
    return t.fromAsset == Asset.btc && t.toAsset == Asset.lbtc;
  }
  if (pending.isPegOut) {
    return t.fromAsset == Asset.lbtc && t.toAsset == Asset.btc;
  }
  return false;
}

bool _idsMatch(Transaction t, PendingSwap pending) {
  final swapId = pending.breezSwapId;
  if (swapId != null) {
    if (t.id == swapId) return true;
    if (t.sendTxId == swapId || t.receiveTxId == swapId) return true;
  }
  final txId = pending.breezTxId;
  if (txId != null) {
    if (t.id == txId) return true;
    if (t.sendTxId == txId || t.receiveTxId == txId) return true;
  }
  return false;
}

bool _amountsApproxMatch(BigInt a, BigInt b, double tolerance) {
  if (a == BigInt.zero || b == BigInt.zero) return false;
  final larger = a > b ? a : b;
  final smaller = a > b ? b : a;
  final diff = larger - smaller;
  return diff.toDouble() / larger.toDouble() <= tolerance;
}

final pendingSwapsProvider =
    NotifierProvider<PendingSwapsNotifier, List<PendingSwap>>(
  PendingSwapsNotifier.new,
);

/// Side-effect-only provider: watches the persisted transaction list
/// and trims the optimistic store as the real rows show up. Has no
/// readable value — consumers (the home transaction list)
/// `ref.watch` it just to keep the listener alive while they're on
/// screen.
final pendingSwapsReconciliationProvider = Provider<void>((ref) {
  ref.listen(
    v2LegacyTransactionsProvider,
    (_, next) {
      next.whenData((list) {
        ref.read(pendingSwapsProvider.notifier).reconcileWith(list);
      });
    },
    fireImmediately: true,
  );
});
