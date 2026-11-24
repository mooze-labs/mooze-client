import '../../services/app_logger_service.dart';
import '../logging/caught_error_log.dart';

class CancellationException implements Exception {
  const CancellationException([this.reason]);
  final String? reason;
  @override
  String toString() => 'CancellationException(${reason ?? ''})';
}

class CancellationToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final l in listeners) {
      try {
        l();
      } catch (e, st) {
        // One listener that throws must not keep the others from hearing
        // of the cancellation.
        AppLoggerService().caught(
          'CancellationToken',
          'cancel listener threw',
          e,
          stackTrace: st,
        );
      }
    }
  }

  void onCancel(void Function() callback) {
    if (_cancelled) {
      callback();
      return;
    }
    _listeners.add(callback);
  }

  void throwIfCancelled() {
    if (_cancelled) throw const CancellationException();
  }
}
