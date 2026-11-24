import 'package:mooze_mobile/shared/clock/monotonic_clock.dart';

/// A [MonotonicClock] the test moves by hand. It only goes forward.
class FakeMonotonicClock implements MonotonicClock {
  Duration _elapsed = Duration.zero;

  @override
  Duration elapsed() => _elapsed;

  /// Moves the clock forward by [step].
  void advance(Duration step) {
    assert(!step.isNegative, 'a monotonic clock never goes back');
    _elapsed += step;
  }
}
