import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';

/// The entries that the app's logger writes while a test runs.
///
/// Start one in the test (or its `setUp`); it stops with the test.
class LogCapture {
  LogCapture() {
    _sub = AppLoggerService().logStream.listen(_entries.add);
    addTearDown(_sub.cancel);
  }

  final _entries = <LogEntry>[];
  late final StreamSubscription<LogEntry> _sub;

  /// The entries written so far with [tag], and [level] when given. The log
  /// stream delivers in a microtask: this waits for it.
  Future<List<LogEntry>> of(String tag, {LogLevel? level}) async {
    await pumpEventQueue();
    return seen(tag, level: level);
  }

  /// As [of], for a widget test, where the event queue runs on a pump:
  /// call it after one.
  List<LogEntry> seen(String tag, {LogLevel? level}) => _entries
      .where((e) => e.tag == tag && (level == null || e.level == level))
      .toList();
}
