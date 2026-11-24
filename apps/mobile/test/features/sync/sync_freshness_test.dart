import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/sync/domain/sync_freshness.dart';
import 'package:mooze_mobile/features/sync/domain/sync_state.dart';

final _now = DateTime.utc(2026, 11, 23, 12);

/// A sync whose chains last synced [ago], and whose last attempt failed
/// for [failed].
SyncState _state(
  Map<ChainId, Duration> ago, {
  Set<ChainId> failed = const {},
}) => SyncState(
  phase: SyncPhase.cooling,
  perChain: const {},
  lastSuccessAtByChain: {
    for (final e in ago.entries) e.key: _now.subtract(e.value),
  },
  failedChains: failed,
);

SyncFreshness _of(SyncState state) => SyncFreshness.of(state, _now);

const _m = Duration(minutes: 1);
const _s = Duration(seconds: 1);

void main() {
  test('data synced in the last 3 min is fresh', () {
    for (final ago in [_m * 2 + _s * 30, _m * 3]) {
      final f = _of(_state({ChainId.liquid: ago, ChainId.bitcoin: _s}));
      expect(f.level, SyncFreshnessLevel.fresh, reason: '$ago');
      expect(f.isBehind, isFalse, reason: '$ago');
    }
    expect(
      _of(_state({ChainId.liquid: _m * 3, ChainId.bitcoin: _s})).age,
      _m * 3,
    );
  });

  test('past 3 min it is stale, and tells its age in whole minutes', () {
    final f = _of(
      _state({ChainId.liquid: _m * 3 + _s, ChainId.bitcoin: _s * 10}),
    );
    expect(f.level, SyncFreshnessLevel.stale);
    expect(f.age, _m * 3);
    expect(f.isBehind, isTrue);
  });

  test('past 10 min it is failed, still with its age', () {
    final f = _of(_state({ChainId.liquid: _m * 10 + _s, ChainId.bitcoin: _s}));
    expect(f.level, SyncFreshnessLevel.failed);
    expect(f.age, _m * 10);
    expect(
      _of(_state({ChainId.liquid: _m * 10, ChainId.bitcoin: _s})).level,
      SyncFreshnessLevel.stale,
    );
  });

  test('the chain that synced last decides: one stale chain makes the '
      'total stale', () {
    final f = _of(_state({ChainId.liquid: _s, ChainId.bitcoin: _m * 5}));
    expect(f.level, SyncFreshnessLevel.stale);
    expect(f.age, _m * 5);
  });

  test('a chain that failed before it ever synced fails the total at '
      'once, with no age', () {
    final f = _of(_state({ChainId.liquid: _s}, failed: {ChainId.bitcoin}));
    expect(f.level, SyncFreshnessLevel.failed);
    expect(f.age, isNull);
  });

  test('a start offline fails as soon as both chains answered', () {
    final f = _of(_state({}, failed: {ChainId.liquid, ChainId.bitcoin}));
    expect(f.level, SyncFreshnessLevel.failed);
  });

  test('a failed sync of a chain that synced a minute ago is not yet an '
      'error: its age decides', () {
    final f = _of(
      _state(
        {ChainId.liquid: _m, ChainId.bitcoin: _s},
        failed: {ChainId.bitcoin},
      ),
    );
    expect(f.level, SyncFreshnessLevel.fresh);
  });

  test('a chain that waits for its first sync tells nothing yet', () {
    final f = _of(_state({ChainId.liquid: _s}));
    expect(f.level, SyncFreshnessLevel.pending);
    expect(f.age, isNull);
    expect(_of(SyncState.idle()).level, SyncFreshnessLevel.pending);
  });

  test('the answer changes at the next whole minute of the oldest sync', () {
    final state = _state({ChainId.liquid: _m * 2 + _s * 20});
    expect(SyncFreshness.untilNextChange(state, _now), _s * 40);
    expect(
      SyncFreshness.untilNextChange(_state({ChainId.bitcoin: _m * 3}), _now),
      _m,
    );
    expect(SyncFreshness.untilNextChange(SyncState.idle(), _now), isNull);
  });
}
