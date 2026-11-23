import 'package:flutter/foundation.dart';

import '../../services/app_logger_service.dart';
import '../../services/log_redaction.dart';

/// Keeps the errors nobody caught in the app logger, as critical entries.
///
/// The logger keeps them on the device, in its file and its database; they
/// reach support only in an export the user shares. Nothing is sent
/// anywhere (docs/decisions/0003-local-crash-capture.md).
///
/// The text of such an error is not written by the app: it may quote an
/// address, an amount, a txid, a key or words of the recovery phrase. It goes
/// through [redactUntrustedText] before the logger sees it.
class CrashCapture {
  CrashCapture._(this._logger, this._dispatcher, this._release);

  /// Records Flutter errors (build, layout, paint, gestures) and the errors
  /// no zone caught. Call it once in `main`, before `runApp`. The previous
  /// handlers still run, after the record.
  static CrashCapture install(
    AppLoggerService logger, {
    PlatformDispatcher? dispatcher,
    bool release = kReleaseMode,
  }) {
    final capture = CrashCapture._(
      logger,
      dispatcher ?? PlatformDispatcher.instance,
      release,
    );
    capture._previousFlutterHandler = FlutterError.onError;
    capture._previousPlatformHandler = capture._dispatcher.onError;
    FlutterError.onError = capture._onFlutterError;
    capture._dispatcher.onError = capture._onPlatformError;
    return capture;
  }

  /// The tag of every record.
  static const tag = 'Crash';

  /// Distinct errors kept in one run. A broken widget may fail on every
  /// frame; past this, the rest of the run is dropped.
  static const maxRecordsPerRun = 20;

  static const _maxErrorChars = 2000;
  static const _maxStackLines = 60;

  final AppLoggerService _logger;
  final PlatformDispatcher _dispatcher;
  final bool _release;

  FlutterExceptionHandler? _previousFlutterHandler;
  bool Function(Object, StackTrace)? _previousPlatformHandler;

  final _seen = <String>{};
  bool _recording = false;

  /// Puts the previous handlers back.
  void uninstall() {
    FlutterError.onError = _previousFlutterHandler;
    _dispatcher.onError = _previousPlatformHandler;
  }

  void _onFlutterError(FlutterErrorDetails details) {
    _record(
      source: 'Flutter',
      context: details.context?.toDescription(),
      error: details.exceptionAsString(),
      type: details.exception.runtimeType,
      stack: details.stack,
      // A silent error is one the framework expects, such as an image that
      // failed to load. Not a crash.
      critical: !details.silent,
    );
    _previousFlutterHandler?.call(details);
  }

  bool _onPlatformError(Object error, StackTrace stack) {
    _record(
      source: 'async',
      error: error.toString(),
      type: error.runtimeType,
      stack: stack,
    );
    final handled = _previousPlatformHandler?.call(error, stack) ?? false;
    // Unhandled, the engine prints the error to the device console, which
    // other apps can read in release. The record is enough there.
    return handled || _release;
  }

  void _record({
    required String source,
    required String error,
    required Type type,
    String? context,
    StackTrace? stack,
    bool critical = true,
  }) {
    // An error raised while recording must not come back here.
    if (_recording) return;
    _recording = true;
    try {
      final text = _clip(redactUntrustedText(error), _maxErrorChars);
      final where = context == null
          ? ''
          : ' (${_clip(redactUntrustedText(context), 200)})';
      if (_seen.length >= maxRecordsPerRun) return;
      if (!_seen.add('$source|$type|$where|$text')) return;
      final message = 'Uncaught $source error$where: $type';
      final trace = stack == null ? null : _redactStack(stack);
      if (critical) {
        _logger.critical(tag, message, error: text, stackTrace: trace);
      } else {
        _logger.warning(tag, message, error: text, stackTrace: trace);
      }
      if (_seen.length == maxRecordsPerRun) {
        _logger.warning(
          tag,
          'Too many uncaught errors: the rest of this run is not kept',
        );
      }
    } catch (_) {
      // Losing a record beats failing inside the error handler.
    } finally {
      _recording = false;
    }
  }

  static StackTrace _redactStack(StackTrace stack) {
    final lines = stack.toString().split('\n');
    final kept = lines.length > _maxStackLines
        ? [...lines.take(_maxStackLines), '…']
        : lines;
    return StackTrace.fromString(redactUntrustedText(kept.join('\n')));
  }

  static String _clip(String text, int max) =>
      text.length > max ? '${text.substring(0, max)}…' : text;
}
