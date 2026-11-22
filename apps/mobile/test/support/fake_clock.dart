import 'dart:async';

import 'package:mooze_mobile/shared/clock/clock.dart';

/// A [Clock] the test moves by hand.
///
/// Time stands still until [advance] or [set]. A [sleep] ends once the
/// clock reaches its deadline, so code that waits on the clock runs only
/// as far as the test lets it.
class FakeClock implements Clock {
  FakeClock([DateTime? start]) : _now = start ?? DateTime.utc(2026, 11, 22, 12);

  DateTime _now;
  final _sleepers = <({DateTime until, Completer<void> done})>[];

  @override
  DateTime now() => _now;

  /// Moves the clock forward by [step].
  void advance(Duration step) => set(_now.add(step));

  /// Sets the clock to [instant], earlier or later. A later instant ends
  /// the sleeps it reaches.
  void set(DateTime instant) {
    _now = instant;
    final due = _sleepers.where((s) => !s.until.isAfter(_now)).toList();
    for (final s in due) {
      _sleepers.remove(s);
      s.done.complete();
    }
  }

  /// Sleeps that have not reached their deadline.
  int get sleeping => _sleepers.length;

  @override
  Future<void> sleep(Duration duration) {
    if (duration <= Duration.zero) return Future.value();
    final done = Completer<void>();
    _sleepers.add((until: _now.add(duration), done: done));
    return done.future;
  }
}
