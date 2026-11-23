import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/database/database.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/debug_header.dart';
import 'package:mooze_mobile/services/log_config.dart';
import 'package:mooze_mobile/shared/diagnostics/crash_capture.dart';

import '../../support/temp_log_storage.dart';
import '../database_test_helpers.dart';

const _address = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';
const _txid =
    '4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b';
const _xprv =
    'xprv9s21ZrQH143K3QTDL4LXw2F7HEK3wJUD2nW2nRk4stbPy6cq3jPPqjiChkVvvNKmPGJ'
    'xWUtg6LnF5kejMRNNU3TGtRBeJgk33yuGBxrMPHi';
const _wif = 'KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn';
const _phrase =
    'abandon ability able about above absent absorb abstract absurd abuse '
    'access accident';

/// An error that quotes everything a crash record must not keep.
StateError _leakyError() => StateError(
  'send 1500 sats to $_address failed after $_txid; '
  'key $_xprv, wif $_wif, words $_phrase',
);

/// Everything a record holds, as text.
String _textOf(LogEntry e) => '${e.message}\n${e.error}\n${e.stackTrace}';

List<LogEntry> _crashes(AppLoggerService logger) =>
    logger.logs.where((e) => e.tag == CrashCapture.tag).toList();

/// Throws [error] from a real frame, so the details carry a stack.
FlutterErrorDetails _details(Object error, {bool silent = false}) {
  try {
    throw error;
  } catch (e, st) {
    return FlutterErrorDetails(exception: e, stack: st, silent: silent);
  }
}

/// Fails on any call: a logger whose disk is gone.
class _BrokenLogger implements AppLoggerService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw const FileSystemException('disk gone');
}

/// Reports a new Flutter error from inside every critical call, as a sink
/// that fails through the framework would.
class _ReentrantLogger implements AppLoggerService {
  int criticals = 0;

  @override
  void critical(
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    criticals++;
    FlutterError.reportError(_details(StateError('inner $criticals')));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  late TempLogDevice device;
  late AppDatabase db;
  late AppLoggerService logger;

  setUp(() {
    device = TempLogDevice();
    db = buildInMemoryDatabase();
    logger = AppLoggerService.forTesting(device.storage());
  });

  tearDown(() async {
    await logger.flushForTesting();
    logger.dispose();
    await db.close();
    device.dispose();
  });

  testWidgets('an error thrown in a widget creates a critical entry', (
    tester,
  ) async {
    // The logger is wired after the error, in the real zone: a write the
    // error started inside the fake zone of the test would never finish.
    final capture = CrashCapture.install(logger);
    try {
      await tester.pumpWidget(
        Builder(builder: (_) => throw StateError('boom in build')),
      );
    } finally {
      capture.uninstall();
    }

    // The test binding, the previous handler, still saw it.
    expect(tester.takeException(), isA<StateError>());
    final crash = _crashes(logger).single;
    expect(crash.level, LogLevel.critical);
    expect(crash.message, startsWith('Uncaught Flutter error'));
    expect(crash.message, contains('StateError'));
    expect('${crash.error}', contains('boom in build'));
    expect(crash.stackTrace, isNotNull);

    // Kept on the device, not only in memory.
    final rows = await tester.runAsync(() async {
      await logger.initialize(db, config: LogConfig.production);
      await logger.flushForTesting();
      return db.getAllLogs();
    });
    expect(rows!.single.level, 'critical');
    expect(rows.single.tag, CrashCapture.tag);
    expect(device.logFile.readAsStringSync(), contains('[CRITICAL] [Crash]'));
  });

  group('installed', () {
    late FlutterExceptionHandler? savedFlutter;
    late bool Function(Object, StackTrace)? savedPlatform;
    late List<FlutterErrorDetails> presented;
    late List<Object> forwarded;
    late CrashCapture capture;

    void installWith(AppLoggerService target, {bool release = false}) {
      capture = CrashCapture.install(target, release: release);
    }

    setUp(() {
      savedFlutter = FlutterError.onError;
      savedPlatform = PlatformDispatcher.instance.onError;
      presented = [];
      forwarded = [];
      FlutterError.onError = presented.add;
      PlatformDispatcher.instance.onError = (error, _) {
        forwarded.add(error);
        return false;
      };
      installWith(logger);
    });

    tearDown(() {
      capture.uninstall();
      FlutterError.onError = savedFlutter;
      PlatformDispatcher.instance.onError = savedPlatform;
    });

    test('the previous Flutter handler still runs, after the record', () {
      final details = _details(StateError('boom'));
      FlutterError.reportError(details);

      expect(presented, [details]);
      expect(_crashes(logger), hasLength(1));
    });

    test('an error no zone caught is a critical entry; release marks it '
        'handled, so the engine does not print it', () {
      capture.uninstall();
      installWith(logger, release: true);

      final handled = PlatformDispatcher.instance.onError!(
        StateError('late failure'),
        StackTrace.current,
      );

      expect(handled, isTrue);
      expect(forwarded, hasLength(1));
      final crash = _crashes(logger).single;
      expect(crash.level, LogLevel.critical);
      expect(crash.message, 'Uncaught async error: StateError');
      expect('${crash.error}', contains('late failure'));
      expect(crash.stackTrace, isNotNull);
    });

    test('in debug the engine still prints it', () {
      final handled = PlatformDispatcher.instance.onError!(
        StateError('late failure'),
        StackTrace.current,
      );

      expect(handled, isFalse);
      expect(_crashes(logger), hasLength(1));
    });

    test('a previous handler that handles the error keeps it handled', () {
      capture.uninstall();
      PlatformDispatcher.instance.onError = (error, _) => true;
      installWith(logger);

      expect(
        PlatformDispatcher.instance.onError!(StateError('x'), StackTrace.empty),
        isTrue,
      );
    });

    test('the record keeps no amount, address, txid, key or phrase word', () {
      FlutterError.reportError(_details(_leakyError()));
      PlatformDispatcher.instance.onError!(
        _leakyError(),
        StackTrace.fromString('#0 send ($_address $_txid)'),
      );

      final crashes = _crashes(logger);
      expect(crashes, hasLength(2));
      for (final crash in crashes) {
        final text = _textOf(crash);
        for (final secret in [
          '1500',
          _address,
          _txid,
          _xprv,
          _wif,
          'abandon',
          'accident',
        ]) {
          expect(text, isNot(contains(secret)));
        }
        expect(text, contains('[amount hidden]'));
        expect(text, contains('[hex hidden]'));
        expect(text, contains('[key hidden]'));
        expect(text, contains('[words hidden]'));
      }
    });

    test('the context of a Flutter error is redacted too', () {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: StateError('x'),
          context: ErrorDescription('while showing $_address'),
        ),
      );

      final crash = _crashes(logger).single;
      expect(crash.message, contains('while showing bc1qxy…0wlh'));
      expect(crash.message, isNot(contains(_address)));
    });

    test('a long stack is cut', () {
      final stack = StackTrace.fromString(
        List.generate(200, (i) => '#$i frame$i').join('\n'),
      );
      PlatformDispatcher.instance.onError!(StateError('deep'), stack);

      final kept = '${_crashes(logger).single.stackTrace}'.split('\n');
      expect(kept.length, lessThanOrEqualTo(61));
      expect(kept.first, '#0 frame0');
    });

    test('a silent Flutter error is a warning, not a crash', () {
      FlutterError.reportError(_details(StateError('image'), silent: true));

      expect(_crashes(logger).single.level, LogLevel.warning);
    });

    test('an error repeated on every frame is kept once', () {
      for (var i = 0; i < 3; i++) {
        FlutterError.reportError(_details(StateError('same')));
      }

      expect(_crashes(logger), hasLength(1));
      expect(presented, hasLength(3));
    });

    test('a run keeps at most maxRecordsPerRun errors, then says so', () {
      for (var i = 0; i < CrashCapture.maxRecordsPerRun + 5; i++) {
        FlutterError.reportError(_details(StateError('error $i')));
      }

      final crashes = _crashes(logger);
      expect(
        crashes.where((e) => e.level == LogLevel.critical),
        hasLength(CrashCapture.maxRecordsPerRun),
      );
      expect(crashes.last.level, LogLevel.warning);
      expect(crashes.last.message, startsWith('Too many uncaught errors'));
      expect(crashes, hasLength(CrashCapture.maxRecordsPerRun + 1));
    });

    test('a logger that fails does not break the handler', () {
      capture.uninstall();
      installWith(_BrokenLogger());

      FlutterError.reportError(_details(StateError('boom')));
      final handled = PlatformDispatcher.instance.onError!(
        StateError('late'),
        StackTrace.empty,
      );

      expect(presented, hasLength(1));
      expect(forwarded, hasLength(1));
      expect(handled, isFalse);
    });

    test('an error raised while recording is not recorded in turn', () {
      capture.uninstall();
      final reentrant = _ReentrantLogger();
      installWith(reentrant);

      FlutterError.reportError(_details(StateError('outer')));

      expect(reentrant.criticals, 1);
    });

    test('uninstall puts the previous handlers back', () {
      capture.uninstall();

      FlutterError.reportError(_details(StateError('after')));
      PlatformDispatcher.instance.onError!(
        StateError('after'),
        StackTrace.empty,
      );

      expect(_crashes(logger), isEmpty);
      expect(presented, hasLength(1));
      expect(forwarded, hasLength(1));
      // tearDown uninstalls again: harmless.
    });

    test('a crash before the logger is wired reaches its database and file '
        'once it is', () async {
      FlutterError.reportError(_details(StateError('at boot')));
      await logger.flushForTesting();
      expect(device.logFile.existsSync(), isFalse);

      await logger.initialize(db, config: LogConfig.production);
      await logger.flushForTesting();

      final rows = await db.getAllLogs();
      expect(rows.single.level, 'critical');
      expect(rows.single.error, contains('at boot'));
      expect(device.logFile.readAsStringSync(), contains('[CRITICAL] [Crash]'));
    });

    test('the support export carries the record, and deleting the wallet '
        'removes it', () async {
      await logger.initialize(db, config: LogConfig.production);
      FlutterError.reportError(_details(_leakyError()));
      await logger.flushForTesting();

      final zip = await logger.exportLogs(
        walletId: 'wallet-1',
        debugHeader: DebugHeader(
          appVersion: '1.0.0',
          buildNumber: '1',
          lwkVersion: 'lwk',
          bdkVersion: 'bdk',
          bitcoinTip: null,
          totalSats: 0,
          totalLogsMemory: 0,
          totalLogsDatabase: 0,
          logRetentionDays: 7,
        ),
        includeAmounts: true,
      );
      final archive = ZipDecoder().decodeBytes(File(zip).readAsBytesSync());
      final dbLog = utf8.decode(
        archive.files.singleWhere((f) => f.name == 'logs_banco.log').content,
      );
      expect(dbLog, contains('[CRITICAL] [Crash] Uncaught Flutter error'));
      // Even with the amounts the user may opt into: a crash has none.
      expect(dbLog, isNot(contains(_txid)));
      expect(dbLog, isNot(contains('abandon')));
      File(zip).deleteSync();

      await logger.wipe();

      expect(_crashes(logger), isEmpty);
      expect(await db.getAllLogs(), isEmpty);
      expect(device.logFile.existsSync(), isFalse);
    });
  });
}
