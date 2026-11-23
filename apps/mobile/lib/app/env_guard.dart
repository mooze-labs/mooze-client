import 'dart:async';
import 'dart:io' as io;

import 'package:flutter/widgets.dart';

import '../database/database.dart';
import '../services/app_logger_service.dart';
import '../services/log_config.dart';
import '../services/log_redaction.dart';
import '../shared/logging/structured_logger.dart';
import 'env.dart';

/// Stops a release build whose [Env] has a problem, before it reaches any
/// server. It runs first in `main`.
///
/// A fit build pays only for the check: no await, no I/O. An unfit release
/// build leaves a critical entry in the app logger, gives the logger a short
/// while to write it to its database and file, and exits: it fails its
/// smoke test instead of reaching a user with the wrong servers. Outside
/// release the problems are only printed, so a debug run against a local
/// backend still starts.
class EnvGuard {
  EnvGuard(
    this.env,
    this.logger, {
    AppDatabase Function()? database,
    Never Function(int code)? exit,
    StructuredLogger? console,
    void Function(String line)? warn,
    this.persistTimeout = const Duration(seconds: 3),
  }) : _database = database ?? AppDatabase.new,
       _exit = exit ?? io.exit,
       _console = console,
       _warn = warn ?? _debugPrint;

  final Env env;
  final AppLoggerService logger;

  /// How long the entry may take to reach the logger's storage.
  final Duration persistTimeout;

  final AppDatabase Function() _database;
  final Never Function(int code) _exit;

  /// Where the refusal is printed; the app's console sink when null.
  final StructuredLogger? _console;
  final void Function(String line) _warn;

  /// The tag of the entry.
  static const tag = 'Env';

  /// Exit status of a refused build: `EX_CONFIG`, a configuration error.
  static const exitCode = 78;

  /// Null when the app may start. Otherwise the stop, which ends the
  /// process.
  Future<void>? check() {
    final problems = env.releaseProblems;
    if (problems.isEmpty) return null;
    final text = redactUntrustedText(problems.join('; '));
    if (!env.release) {
      _warn('Env: a release build would refuse to start: $text');
      return null;
    }
    return _stop(text);
  }

  Future<void> _stop(String problems) async {
    logger.critical(
      tag,
      'Release build refused: its configuration is unfit',
      error: problems,
    );
    // Build settings only, no wallet data: the console of a release build
    // may show it, as it shows errors.
    (_console ?? ConsoleStructuredLogger.forBuild()).error(
      'env.release_refused',
      {'exit_code': exitCode, 'problems': problems},
    );
    try {
      await _keepEntry().timeout(persistTimeout);
    } catch (_) {
      // Stopping matters more than keeping the entry.
    }
    _exit(exitCode);
  }

  /// Wires the logger to its storage, as the app does after its first
  /// frame, and writes what it holds.
  Future<void> _keepEntry() async {
    WidgetsFlutterBinding.ensureInitialized();
    await logger.initialize(_database(), config: LogConfig.production);
    await logger.flush();
  }

  static void _debugPrint(String line) => debugPrint(line);
}
