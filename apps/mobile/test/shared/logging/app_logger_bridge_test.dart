import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/database/database.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/log_config.dart';
import 'package:mooze_mobile/shared/logging/app_logger_bridge.dart';

import '../../infra/core/core_test_fixtures.dart' show MemoryLogger;
import '../../support/temp_log_storage.dart';
import '../database_test_helpers.dart';

const _address = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';
const _txid =
    '4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b';

void main() {
  late TempLogDevice device;
  late AppDatabase db;
  late AppLoggerService logger;
  late MemoryLogger source;

  setUp(() {
    device = TempLogDevice();
    db = buildInMemoryDatabase();
    logger = AppLoggerService.forTesting(device.storage());
    source = MemoryLogger();
  });

  tearDown(() async {
    await logger.flushForTesting();
    logger.dispose();
    await db.close();
    device.dispose();
  });

  /// Lets the broadcast stream deliver.
  Future<void> delivered() => Future<void>.delayed(Duration.zero);

  test(
    'StructuredLogger.warn reaches AppLoggerService and its database',
    () async {
      await logger.initialize(db, config: LogConfig.production);
      final bridge = bridgeToAppLogger(source, logger, release: true);
      addTearDown(bridge.cancel);

      source.warn('sync.liquid.failed', {'chain': 'liquid', 'attempt': 2});
      await delivered();
      await logger.flushForTesting();

      final entry = logger.logs.single;
      expect(entry.level, LogLevel.warning);
      expect(entry.tag, 'sync.liquid.failed');
      expect(entry.message, '{"chain":"liquid","attempt":2}');
      final row = (await db.getAllLogs()).single;
      expect(row.level, 'warning');
      expect(row.tag, 'sync.liquid.failed');
      expect(
        device.logFile.readAsStringSync(),
        contains('[WARNING] [sync.liquid.failed]'),
      );
    },
  );

  test('every level keeps its rank', () async {
    final bridge = bridgeToAppLogger(source, logger, release: false);
    addTearDown(bridge.cancel);

    source
      ..debug('a', {})
      ..info('b', {})
      ..warn('c', {})
      ..error('d', {});
    await delivered();

    expect(logger.logs.map((e) => (e.tag, e.level)), [
      ('a', LogLevel.debug),
      ('b', LogLevel.info),
      ('c', LogLevel.warning),
      ('d', LogLevel.error),
    ]);
  });

  test('in release, debug and info records stay out', () async {
    final bridge = bridgeToAppLogger(source, logger, release: true);
    addTearDown(bridge.cancel);

    source
      ..debug('a', {})
      ..info('b', {})
      ..warn('c', {})
      ..error('d', {});
    await delivered();

    expect(logger.logs.map((e) => e.tag), ['c', 'd']);
  });

  test('the error, its stack and the field values are redacted', () async {
    final bridge = bridgeToAppLogger(source, logger, release: true);
    addTearDown(bridge.cancel);

    source.error(
      'boot.connect.failed',
      {'reason': 'refused $_address'},
      error: StateError('broadcast $_txid of 1500 sats to $_address'),
      stackTrace: StackTrace.fromString('#0 send ($_txid)'),
    );
    await delivered();

    final entry = logger.logs.single;
    final text = '${entry.message}\n${entry.error}\n${entry.stackTrace}';
    expect(text, isNot(contains(_address)));
    expect(text, isNot(contains(_txid)));
    expect(text, isNot(contains('1500')));
    expect(entry.message, contains('bc1qxy…0wlh'));
    expect('${entry.error}', contains('[hex hidden]'));
    expect('${entry.stackTrace}', contains('[hex hidden]'));
  });

  test('a record with no error keeps none', () async {
    final bridge = bridgeToAppLogger(source, logger, release: true);
    addTearDown(bridge.cancel);

    source.warn('wallet.delete.screen_partial', {
      'failed_steps': ['logs'],
    });
    await delivered();

    final entry = logger.logs.single;
    expect(entry.error, isNull);
    expect(entry.stackTrace, isNull);
    expect(entry.message, '{"failed_steps":["logs"]}');
  });

  test('a field value JSON cannot encode is written as text', () async {
    final bridge = bridgeToAppLogger(source, logger, release: true);
    addTearDown(bridge.cancel);

    source.warn('x', {'when': DateTime.utc(2026, 11, 23)});
    await delivered();

    expect(logger.logs.single.message, '{"when":"2026-11-23 00:00:00.000Z"}');
  });

  test('cancelling the bridge stops it', () async {
    final bridge = bridgeToAppLogger(source, logger, release: true);
    await bridge.cancel();

    source.warn('late', {});
    await delivered();

    expect(logger.logs, isEmpty);
  });

  test('the app structured logger reaches the app logger', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final appLogger = AppLoggerService();
    final before = appLogger.logs.length;

    container.read(loggerProvider).warn('wallet.delete.screen_partial', {
      'failed_steps': <String>[],
    });
    await delivered();

    final added = appLogger.logs.skip(before).toList();
    expect(added.map((e) => e.tag), ['wallet.delete.screen_partial']);
    expect(added.single.level, LogLevel.warning);
  });

  test('disposing the provider stops the bridge', () async {
    final container = ProviderContainer();
    final structuredLogger = container.read(loggerProvider);
    container.dispose();
    final appLogger = AppLoggerService();
    final before = appLogger.logs.length;

    structuredLogger.warn('after.dispose', {});
    await delivered();

    expect(appLogger.logs.skip(before).map((e) => e.tag), isEmpty);
  });
}
