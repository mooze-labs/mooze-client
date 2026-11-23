import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kReleaseMode;

import '../../services/app_logger_service.dart';
import '../../services/log_redaction.dart';
import 'structured_logger.dart' as structured;

/// Copies the records of [source] into [logger], whose file and database the
/// support export reads: the failures of boot, sync and wallet deletion,
/// which the orchestrators log as structured records, reach support too.
///
/// In release only warnings and errors go, as on the console. The fields
/// are the app's own (the log hygiene test checks their names); the error of
/// a record is not, so it is redacted like an uncaught error.
StreamSubscription<structured.LogRecord> bridgeToAppLogger(
  structured.StructuredLogger source,
  AppLoggerService logger, {
  bool release = kReleaseMode,
}) {
  final minLevel = release
      ? structured.LogLevel.warn
      : structured.LogLevel.debug;
  return source.records.listen((record) {
    if (record.level.index < minLevel.index) return;
    final message = redactUntrustedText(
      jsonEncode(record.fields, toEncodable: (value) => '$value'),
    );
    final error = record.error == null
        ? null
        : redactUntrustedText('${record.error}');
    final stack = record.stackTrace == null
        ? null
        : StackTrace.fromString(redactUntrustedText('${record.stackTrace}'));
    switch (record.level) {
      case structured.LogLevel.debug:
        logger.debug(record.tag, message, error: error, stackTrace: stack);
      case structured.LogLevel.info:
        logger.info(record.tag, message, error: error, stackTrace: stack);
      case structured.LogLevel.warn:
        logger.warning(record.tag, message, error: error, stackTrace: stack);
      case structured.LogLevel.error:
        logger.error(record.tag, message, error: error, stackTrace: stack);
    }
  });
}
