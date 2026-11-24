import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Time that only moves forward, whatever the device clock says.
///
/// Setting the clock of the device, by hand or by a network sync, does not
/// move it, so it measures how long something took where the wall clock
/// cannot be trusted.
abstract interface class MonotonicClock {
  /// Time since a fixed, arbitrary origin. Only differences mean anything.
  Duration elapsed();
}

/// A [MonotonicClock] backed by a [Stopwatch] started when it is built.
class StopwatchMonotonicClock implements MonotonicClock {
  StopwatchMonotonicClock() : _watch = Stopwatch()..start();

  final Stopwatch _watch;

  @override
  Duration elapsed() => _watch.elapsed;
}

final monotonicClockProvider = Provider<MonotonicClock>(
  (_) => StopwatchMonotonicClock(),
);
