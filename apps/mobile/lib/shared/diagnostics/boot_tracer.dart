import 'dart:async';
import 'package:flutter/foundation.dart';

import '../../app/env.dart';

/// Master switch. Off in release builds and off by default in debug: pass
/// `--dart-define=MOOZE_BOOT_TRACE=true` to a debug or profile run to trace a
/// boot. The `BootTracer.mark(...)` calls can stay in production code paths:
/// in release they compile down to a constant check.
const bool kBootTraceEnabled = !kReleaseMode && Env.bootTraceRequested;

/// Diagnostic helper for finding UI-thread freezes during app boot.
///
/// Two outputs:
///
/// 1. **Heartbeat** — `Timer.periodic(100 ms)` running on the UI
///    isolate prints `[HB #N +Tms Δms]` every tick. Because the timer
///    can only fire when the main isolate is free, any `Δ` larger
///    than the expected 100 ms means the UI thread was blocked for
///    `Δ - 100` ms before that tick. Lines with `Δ > 200 ms` get a
///    `JANK` tag so they stand out in the log.
///
/// 2. **Marks** — `BootTracer.mark('label')` prints
///    `[MARK +Tms label]` synchronously where called. Drop these at
///    boot waypoints (start, lifecycle, PIN entered, first stream
///    emission, before/after heavy compute) and the relative
///    positions vs. the heartbeats locate which phase blocks.
///
/// All output goes through `debugPrint`, which also prints in release, so
/// marks must never carry amounts, txids, addresses or other wallet data.
/// The heartbeat stops when the app is ready, and after [maxRunTime] at the
/// latest.
class BootTracer {
  BootTracer._();

  /// Hard limit for the heartbeat, in case the app never reaches ready.
  static const Duration maxRunTime = Duration(seconds: 30);

  static final Stopwatch _stopwatch = Stopwatch();
  static Timer? _timer;
  static Timer? _hardStop;
  static int _lastTickMs = 0;
  static int _seq = 0;
  static bool _forcedOn = false;

  static bool get _enabled => kBootTraceEnabled || _forcedOn;

  /// Turns tracing on in tests. Ignored outside debug builds.
  @visibleForTesting
  static set debugEnabledForTest(bool value) {
    assert(() {
      _forcedOn = value;
      return true;
    }());
  }

  /// Whether the heartbeat timer is running.
  @visibleForTesting
  static bool get isRunning => _timer != null;

  /// Begin the periodic heartbeat. Idempotent — calling twice is a
  /// no-op (avoids double-timers when the app rebuilds the widget
  /// tree during hot-reload).
  static void start() {
    if (!_enabled) return;
    if (_timer != null) return;
    _stopwatch.start();
    _lastTickMs = _stopwatch.elapsedMilliseconds;
    _seq = 0;
    mark('tracer.start');
    _hardStop = Timer(maxRunTime, stop);
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final now = _stopwatch.elapsedMilliseconds;
      final delta = now - _lastTickMs;
      _lastTickMs = now;
      _seq += 1;
      final tag = delta > 200 ? 'JANK ' : '';
      debugPrint('[HB $tag#$_seq +${now}ms Δ${delta}ms]');
    });
  }

  /// Stamp a milestone. Cheap and synchronous so it can sit on the
  /// hot path without adding measurable cost.
  static void mark(String label, [Map<String, Object?>? extra]) {
    if (!_enabled) return;
    final ms = _stopwatch.elapsedMilliseconds;
    final extraStr = (extra == null || extra.isEmpty)
        ? ''
        : ' ${extra.entries.map((e) => '${e.key}=${e.value}').join(' ')}';
    debugPrint('[MARK +${ms}ms $label$extraStr]');
  }

  /// Convenience: measure the wall-clock cost of a synchronous block.
  /// Logs `before` immediately and `after Δ=Nms` when the block
  /// returns. Useful for wrapping things like `compute()` calls.
  static Future<T> measureAsync<T>(
    String label,
    Future<T> Function() body,
  ) async {
    if (!_enabled) return body();
    mark('$label.before');
    final start = _stopwatch.elapsedMilliseconds;
    try {
      final result = await body();
      final delta = _stopwatch.elapsedMilliseconds - start;
      mark('$label.after', {'Δ': '${delta}ms'});
      return result;
    } catch (e) {
      final delta = _stopwatch.elapsedMilliseconds - start;
      mark('$label.threw', {'Δ': '${delta}ms', 'err': '$e'});
      rethrow;
    }
  }

  /// Stop the heartbeat. Called when the app lifecycle reaches ready. The
  /// clock keeps running so later marks still show their time since start.
  static void stop() {
    _timer?.cancel();
    _timer = null;
    _hardStop?.cancel();
    _hardStop = null;
  }
}
