import '../../services/app_logger_service.dart';
import '../../services/log_redaction.dart';

/// Logging of an error that the code catches and handles itself.
///
/// The text of such an error is not the app's own: a core, platform or
/// server message can carry an address, an amount or a txid. It is redacted
/// like an uncaught error before it is kept.
extension CaughtErrorLog on AppLoggerService {
  /// Logs [error], caught where [tag] runs. [message] says what failed and
  /// what happens instead. A failure that leaves a record, a balance or a
  /// payment in doubt is a warning or worse; a cosmetic one is a debug line,
  /// which release builds do not keep.
  void caught(
    String tag,
    String message,
    Object error, {
    StackTrace? stackTrace,
    LogLevel level = LogLevel.warning,
  }) {
    final text = redactUntrustedText('$error');
    final stack = stackTrace == null
        ? null
        : StackTrace.fromString(redactUntrustedText('$stackTrace'));
    switch (level) {
      case LogLevel.debug:
        debug(tag, message, error: text, stackTrace: stack);
      case LogLevel.info:
        info(tag, message, error: text, stackTrace: stack);
      case LogLevel.warning:
        warning(tag, message, error: text, stackTrace: stack);
      case LogLevel.error:
        this.error(tag, message, error: text, stackTrace: stack);
      case LogLevel.critical:
        critical(tag, message, error: text, stackTrace: stack);
    }
  }
}
