import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Batch;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/app/env_guard.dart';
import 'package:mooze_mobile/database/database.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/log_config.dart';
import 'package:mooze_mobile/shared/logging/structured_logger.dart'
    as structured;

import '../infra/core/core_test_fixtures.dart' show MemoryLogger;
import '../shared/database_test_helpers.dart';
import '../support/temp_log_storage.dart';

/// Stands for a key wherever a build passes one. A test never holds a real
/// key.
const _fakeKey = 'fake-key-for-tests-0000';

/// A txid-like run of hex, which the redaction replaces.
const _hex = '4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b';

/// What the fake exit throws, so that nothing runs after it.
class _Exited implements Exception {
  _Exited(this.code);
  final int code;
}

/// Records the critical entry, then never finishes wiring: a logger whose
/// disk hangs.
class _HangingLogger implements AppLoggerService {
  final criticals = <String>[];

  @override
  void critical(
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) => criticals.add('$tag $message $error');

  @override
  Future<void> initialize(AppDatabase database, {LogConfig? config}) =>
      Completer<void>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A database whose batches land a while after they are sent: the logger's
/// wiring returns before its first write is done.
class _SlowBatchDatabase extends AppDatabase {
  _SlowBatchDatabase() : super(NativeDatabase.memory());

  @override
  Future<void> batch(FutureOr<void> Function(Batch batch) runInBatch) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return super.batch(runInBatch);
  }
}

void main() {
  // The guard wires the logger as `main` does; in a test the binding it
  // gets is the test one.
  TestWidgetsFlutterBinding.ensureInitialized();

  late TempLogDevice device;
  late AppDatabase db;
  late AppLoggerService logger;
  late MemoryLogger console;
  late List<String> warnings;
  late List<int> exits;

  /// The log file when the process would have ended; null before.
  String? fileAtExit;

  setUp(() {
    device = TempLogDevice();
    db = buildInMemoryDatabase();
    logger = AppLoggerService.forTesting(device.storage());
    console = MemoryLogger();
    warnings = [];
    exits = [];
    fileAtExit = null;
  });

  tearDown(() async {
    await logger.flushForTesting();
    logger.dispose();
    await db.close();
    device.dispose();
  });

  EnvGuard guard(
    Map<String, String> defines, {
    bool release = true,
    List<String> debug = const [],
    AppLoggerService? target,
    AppDatabase Function()? database,
    Duration persistTimeout = const Duration(seconds: 3),
  }) => EnvGuard(
    Env.fromDefines(defines, release: release, debugDefines: debug),
    target ?? logger,
    database: database ?? () => db,
    exit: (code) {
      exits.add(code);
      fileAtExit = device.logFile.existsSync()
          ? device.logFile.readAsStringSync()
          : '';
      throw _Exited(code);
    },
    console: console,
    warn: warnings.add,
    persistTimeout: persistTimeout,
  );

  final exited = throwsA(
    isA<_Exited>().having((e) => e.code, 'code', EnvGuard.exitCode),
  );

  List<LogEntry> envEntries() =>
      logger.logs.where((e) => e.tag == EnvGuard.tag).toList();

  group('a fit build starts at once', () {
    test('release, with the defines of today', () {
      final check = guard({
        'BACKEND_API_URL': 'https://api.mooze.app',
        'BLOCKCHAIN_NETWORK_TYPE': 'mainnet',
        'SIDESWAP_API_KEY': _fakeKey,
        'POSTHOG_HOST': 'https://us.i.posthog.com',
      }).check();

      // No future to await, so no delay before the boot goes on.
      expect(check, isNull);
      expect(logger.logs, isEmpty);
      expect(console.logs, isEmpty);
      expect(exits, isEmpty);
      expect(device.logFile.existsSync(), isFalse);
    });

    test('outside release, testnet and a local http backend are allowed', () {
      final check = guard({
        'BLOCKCHAIN_NETWORK_TYPE': 'testnet',
        'BACKEND_API_URL': 'http://localhost:3000',
      }, release: false).check();

      expect(check, isNull);
      expect(exits, isEmpty);
      expect(logger.logs, isEmpty);
      // The developer sees what a release would refuse.
      expect(warnings.single, contains('a release build would refuse'));
      expect(warnings.single, contains('BACKEND_API_URL: uses http'));
      expect(warnings.single, contains('BLOCKCHAIN_NETWORK_TYPE: not mainnet'));
    });

    test('outside release, a debug define is allowed', () {
      expect(
        guard(const {}, release: false, debug: ['MOOZE_BOOT_TRACE']).check(),
        isNull,
      );
      expect(exits, isEmpty);
    });
  });

  group('an unfit release build stops', () {
    test(
      'a backend over http: a critical entry is kept, then it exits',
      () async {
        await expectLater(
          guard({'BACKEND_API_URL': 'http://api.mooze.app'}).check(),
          exited,
        );

        final entry = envEntries().single;
        expect(entry.level, LogLevel.critical);
        expect(entry.message, contains('Release build refused'));
        expect('${entry.error}', 'BACKEND_API_URL: uses http, not https');
        // Written to the file before the exit, and to the database.
        expect(fileAtExit, contains('[CRITICAL] [Env]'));
        expect(fileAtExit, contains('BACKEND_API_URL: uses http, not https'));
        final rows = await db.getAllLogs();
        expect(rows.single.level, 'critical');
        expect(rows.single.tag, EnvGuard.tag);
        // The console says why, for whoever ran the build.
        final line = console.logs.single;
        expect(line.level, structured.LogLevel.error);
        expect(line.tag, 'env.release_refused');
        expect(line.fields, {
          'exit_code': EnvGuard.exitCode,
          'problems': 'BACKEND_API_URL: uses http, not https',
        });
      },
    );

    test('a slow database: it waits for the write before it exits', () async {
      final slow = _SlowBatchDatabase();
      await expectLater(
        guard({
          'BACKEND_API_URL': 'http://api.mooze.app',
        }, database: () => slow).check(),
        exited,
      );

      expect(fileAtExit, contains('[CRITICAL] [Env]'));
      expect((await slow.getAllLogs()).single.tag, EnvGuard.tag);
      logger.dispose();
      await slow.close();
    });

    test('a host off the allowlist', () async {
      await expectLater(
        guard({'BACKEND_API_URL': 'https://staging.example'}).check(),
        exited,
      );
      expect(
        '${envEntries().single.error}',
        'BACKEND_API_URL: host staging.example is not allowed',
      );
    });

    test('a network other than mainnet', () async {
      await expectLater(guard({'MOOZE_NETWORK': 'testnet'}).check(), exited);
      expect('${envEntries().single.error}', contains('MOOZE_NETWORK'));
    });

    test('a debug define', () async {
      await expectLater(
        guard(const {}, debug: ['MOCK_REQUESTS']).check(),
        exited,
      );
      expect('${envEntries().single.error}', contains('MOCK_REQUESTS'));
    });

    test('every problem is in the one entry', () async {
      await expectLater(
        guard({
          'BACKEND_API_URL': 'http://api.mooze.app',
          'BLOCKCHAIN_NETWORK_TYPE': 'testnet',
        }).check(),
        exited,
      );
      expect(exits, [EnvGuard.exitCode]);
      expect(
        '${envEntries().single.error}',
        'BACKEND_API_URL: uses http, not https; '
            'BLOCKCHAIN_NETWORK_TYPE: not mainnet; the app runs on mainnet only',
      );
    });

    test('the entry keeps no key or credentials, and is redacted', () async {
      await expectLater(
        guard({
          'SIDESWAP_API_KEY': _fakeKey,
          'BACKEND_API_URL': 'https://user:$_fakeKey@$_hex.example/x?t=1',
        }).check(),
        exited,
      );

      final text =
          '${envEntries().single.message} ${envEntries().single.error}';
      expect(text, contains('BACKEND_API_URL: host'));
      for (final secret in [_fakeKey, 'user', _hex, '/x', 't=1']) {
        expect(text, isNot(contains(secret)));
        expect(fileAtExit, isNot(contains(secret)));
        expect('${console.logs.single.fields}', isNot(contains(secret)));
      }
    });

    test('even when the logger cannot open its database', () async {
      await expectLater(
        guard(
          {'BACKEND_API_URL': 'http://api.mooze.app'},
          database: () => throw const FileSystemException('disk gone'),
        ).check(),
        exited,
      );
      expect(envEntries().single.level, LogLevel.critical);
    });

    test('even when the logger hangs', () async {
      final hanging = _HangingLogger();
      await expectLater(
        guard(
          {'BACKEND_API_URL': 'http://api.mooze.app'},
          target: hanging,
          persistTimeout: const Duration(milliseconds: 20),
        ).check(),
        exited,
      );
      expect(hanging.criticals.single, contains('BACKEND_API_URL'));
    }, timeout: const Timeout(Duration(seconds: 10)));
  });

  test('main runs the guard first, before any boot work', () {
    final source = File('lib/main.dart').readAsStringSync();
    final body = source.substring(source.indexOf('void main()'));
    final guardAt = body.indexOf('EnvGuard(Env.current, AppLoggerService())');

    expect(guardAt, greaterThan(0));
    // Its stop is what main returns.
    expect(
      body,
      matches(
        RegExp(
          r'final (\w+) = EnvGuard\(Env\.current, AppLoggerService\(\)\)'
          r'\.check\(\);\s*if \(\1 != null\) return \1;',
        ),
      ),
    );
    expect(guardAt, greaterThan(body.indexOf('CrashCapture.install(')));
    for (final later in [
      'BootTracer.start()',
      'WidgetsFlutterBinding.ensureInitialized()',
      'PaymentLinkChannel.install()',
      'MnemonicPrefetch.start()',
      'runApp(',
    ]) {
      expect(guardAt, lessThan(body.indexOf(later)), reason: later);
    }
  });
}
