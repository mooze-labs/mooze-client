import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/app_logger_service.dart';
import '../../services/log_redaction.dart';
import 'crash_capture.dart';

/// Keeps the crashes that ended earlier runs where Dart could not see them:
/// a signal in native code, an ANR, a kill by the watchdog. Android keeps
/// them in its exit records (Android 11 and later); iOS hands them over
/// through MetricKit on a later launch. `CrashReportBridge.kt` and
/// `CrashReports` in `AppDelegate.swift` read them.
///
/// Each one becomes a critical entry of the app logger, tagged like the
/// crashes [CrashCapture] records, with its description redacted. Nothing
/// leaves the device.
class NativeCrashReports {
  NativeCrashReports({
    required AppLoggerService logger,
    required SharedPreferences preferences,
    MethodChannel channel = defaultChannel,
    TargetPlatform? platform,
  }) : _logger = logger,
       _preferences = preferences,
       _channel = channel,
       _platform = platform;

  static const defaultChannel = MethodChannel('com.mooze/crash_reports');

  /// The end of the last crash kept, in epoch milliseconds. Android keeps
  /// its exit records across launches: older ones were already kept. It
  /// stays when the wallet is deleted, or the crashes of the deleted wallet
  /// would come back on the next launch.
  static const cursorKey = 'crash_reports.last_crash_ms';

  static const _maxDetailChars = 500;

  final AppLoggerService _logger;
  final SharedPreferences _preferences;
  final MethodChannel _channel;
  final TargetPlatform? _platform;

  /// Keeps the crashes the platform reports since the last call. Call it at
  /// launch and when the app comes back: iOS may deliver them a while after
  /// the launch. Never throws.
  Future<void> collect() async {
    final platform = _platform ?? defaultTargetPlatform;
    if (kIsWeb ||
        (platform != TargetPlatform.android &&
            platform != TargetPlatform.iOS)) {
      return;
    }
    final since = _preferences.getInt(cursorKey) ?? 0;
    final List<Object?>? reports;
    try {
      reports = await _channel.invokeListMethod<Object?>('previousCrashes', {
        'since': since,
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }

    var latest = since;
    for (final report in reports ?? const <Object?>[]) {
      if (report is! Map) continue;
      final time = report['time'];
      final kind = report['kind'];
      if (time is! int || kind is! String || time <= since) continue;
      if (time > latest) latest = time;
      final detail = report['detail'];
      final ended = DateTime.fromMillisecondsSinceEpoch(time, isUtc: true);
      _logger.critical(
        CrashCapture.tag,
        'An earlier run ended in a ${_kindName(kind)} at '
        '${ended.toIso8601String()}',
        error: detail is String ? _redact(detail) : null,
      );
    }
    if (latest > since) await _preferences.setInt(cursorKey, latest);
  }

  /// The kinds the platforms report, by name. An unknown one stays generic
  /// rather than carry a text the platform made up.
  static String _kindName(String kind) => switch (kind) {
    'java_crash' => 'Java crash',
    'native_crash' => 'native crash',
    'anr' => 'ANR',
    'start_failure' => 'failure to start',
    _ => 'crash',
  };

  static String _redact(String detail) {
    final clipped = detail.length > _maxDetailChars
        ? detail.substring(0, _maxDetailChars)
        : detail;
    return redactUntrustedText(clipped);
  }
}
