import 'package:flutter/foundation.dart';

import '../../../domain/entities/chain.dart';
import 'sync_state.dart';

/// How current the wallet data on screen is.
enum SyncFreshnessLevel {
  /// No answer yet: the wallet is opening, or a chain still waits for its
  /// first sync. Nothing to tell the user.
  pending,

  /// Every chain synced in the last [SyncFreshness.staleAfter].
  fresh,

  /// A chain last synced more than [SyncFreshness.staleAfter] ago. The
  /// screen tells how long ago.
  stale,

  /// The wallet did not open, a chain failed before it ever synced this
  /// session, or a chain last synced more than [SyncFreshness.failedAfter]
  /// ago. The screen tells only the age, as for stale data, and nothing
  /// without one: the supervisor tries again by itself.
  failed,
}

/// How current the wallet data is, and since when.
///
/// The worst chain decides: a total holds the assets of every chain, so it
/// is only as current as the chain that synced last.
@immutable
class SyncFreshness {
  const SyncFreshness(this.level, {this.age});

  /// Older than this, the data shows its age. The sync ticks every minute,
  /// so a single slow or missed tick stays quiet.
  static const Duration staleAfter = Duration(minutes: 3);

  /// Older than this, the data counts as failed.
  static const Duration failedAfter = Duration(minutes: 10);

  /// The chains of the wallet. Lightning has no service of its own.
  static const Set<ChainId> walletChains = {ChainId.liquid, ChainId.bitcoin};

  static const SyncFreshness pending = SyncFreshness(
    SyncFreshnessLevel.pending,
  );

  /// The wallet did not open: no chain synced.
  static const SyncFreshness bootFailed = SyncFreshness(
    SyncFreshnessLevel.failed,
  );

  final SyncFreshnessLevel level;

  /// Time since the chain that synced last did, in whole minutes. Null when
  /// some chain has not synced this session.
  final Duration? age;

  /// The freshness of [state] at [now].
  factory SyncFreshness.of(
    SyncState state,
    DateTime now, {
    Set<ChainId> chains = walletChains,
  }) {
    DateTime? oldest;
    var failed = false;
    var waiting = false;
    for (final chain in chains) {
      final at = state.lastSuccessAtByChain[chain];
      if (at == null) {
        // Never synced this session: failed once it got an answer, waiting
        // for its first sync otherwise.
        if (state.failedChains.contains(chain)) {
          failed = true;
        } else {
          waiting = true;
        }
      } else if (oldest == null || at.isBefore(oldest)) {
        oldest = at;
      }
    }
    final age = (failed || waiting || oldest == null)
        ? null
        : _wholeMinutes(now.difference(oldest));
    final elapsed = oldest == null ? null : now.difference(oldest);
    final SyncFreshnessLevel level;
    if (failed || (elapsed != null && elapsed > failedAfter)) {
      level = SyncFreshnessLevel.failed;
    } else if (waiting) {
      level = SyncFreshnessLevel.pending;
    } else if (elapsed != null && elapsed > staleAfter) {
      level = SyncFreshnessLevel.stale;
    } else {
      level = SyncFreshnessLevel.fresh;
    }
    return SyncFreshness(level, age: age);
  }

  /// Whether a refresh would bring newer data.
  bool get isBehind =>
      level == SyncFreshnessLevel.stale || level == SyncFreshnessLevel.failed;

  /// The wait until [SyncFreshness.of] may give another answer for
  /// [state] when only the clock moves: the next whole minute of the oldest
  /// sync. Null when no chain synced, so only a new state can change it.
  static Duration? untilNextChange(
    SyncState state,
    DateTime now, {
    Set<ChainId> chains = walletChains,
  }) {
    DateTime? oldest;
    for (final chain in chains) {
      final at = state.lastSuccessAtByChain[chain];
      if (at != null && (oldest == null || at.isBefore(oldest))) oldest = at;
    }
    if (oldest == null) return null;
    final elapsed = now.difference(oldest);
    if (elapsed.isNegative) return -elapsed;
    final next = Duration(minutes: elapsed.inMinutes + 1);
    return next - elapsed;
  }

  static Duration _wholeMinutes(Duration d) =>
      d.isNegative ? Duration.zero : Duration(minutes: d.inMinutes);

  @override
  bool operator ==(Object other) =>
      other is SyncFreshness && other.level == level && other.age == age;

  @override
  int get hashCode => Object.hash(level, age);

  @override
  String toString() => 'SyncFreshness(${level.name}, age: $age)';
}
