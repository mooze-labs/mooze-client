import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/database/database.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/transaction.dart' as v2;
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/debug_header.dart';
import 'package:mooze_mobile/services/log_config.dart';

import '../shared/database_test_helpers.dart';
import '../support/temp_log_storage.dart';

const _btcAddress = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';
const _lqAddress =
    'lq1qqf8er278e6nyvuwtgf39e6ewvdcnjupn9a86rzpx655y5lyhwjaqlnye2ejqfm0g4ylrhwn5w0wy2j8tdq4hxvdq2ka2j8a6g';
const _payoutAddress = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';

DebugHeader _header({int totalSats = 123456}) => DebugHeader(
  appVersion: '1.0.0',
  buildNumber: '1',
  lwkVersion: 'lwk',
  bdkVersion: 'bdk',
  bitcoinTip: 800000,
  totalSats: totalSats,
  totalLogsMemory: 0,
  totalLogsDatabase: 0,
  logRetentionDays: 7,
  walletId: 'wallet-1',
);

/// The files of the ZIP at [path], by name.
Map<String, String> _unzip(String path) {
  final archive = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
  return {for (final f in archive.files) f.name: utf8.decode(f.content)};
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
    // Lands what is pending before the database and the files go.
    await logger.flushForTesting();
    logger.dispose();
    await db.close();
    device.dispose();
  });

  group('the log file', () {
    test(
      'with LogConfig.production, the file holds no debug or info lines',
      () async {
        await logger.initialize(db, config: LogConfig.production);

        logger.debug('T', 'a debug line');
        logger.info('T', 'an info line');
        logger.warning('T', 'a warning line');
        logger.error('T', 'an error line');
        await logger.flushForTesting();

        final text = device.logFile.readAsStringSync();
        expect(text, contains('[WARNING] [T] a warning line'));
        expect(text, contains('[ERROR] [T] an error line'));
        expect(text, isNot(contains('[DEBUG]')));
        expect(text, isNot(contains('[INFO]')));
        // The database keeps the same levels.
        final rows = await db.getAllLogs();
        expect(rows.map((r) => r.level), unorderedEquals(['warning', 'error']));
      },
    );

    test(
      'a config that saves every level puts every level in the file',
      () async {
        await logger.initialize(db, config: LogConfig.development);

        logger.debug('T', 'a debug line');
        logger.info('T', 'an info line');
        await logger.flushForTesting();

        final text = device.logFile.readAsStringSync();
        expect(text, contains('[DEBUG] [T] a debug line'));
        expect(text, contains('[INFO] [T] an info line'));
      },
    );

    test('lives in Application Support, excluded from backups, never in '
        'Documents', () async {
      await logger.initialize(db, config: LogConfig.production);

      logger.warning('T', 'a line');
      await logger.flushForTesting();

      expect(device.logFile.existsSync(), isTrue);
      expect(device.excluded, [device.logsDir.path]);
      expect(device.filesIn(device.documents), isEmpty);
    });

    test('lines logged before initialize reach the file and the database '
        'once it runs, a critical one too', () async {
      logger.warning('T', 'at boot');
      logger.critical('T', 'crashed at boot');
      await logger.flushForTesting();
      expect(device.logFile.existsSync(), isFalse);

      await logger.initialize(db, config: LogConfig.production);
      await logger.flushForTesting();

      final text = device.logFile.readAsStringSync();
      expect(text, contains('[WARNING] [T] at boot'));
      expect(text, contains('[CRITICAL] [T] crashed at boot'));
      final rows = await db.getAllLogs();
      expect(
        rows.map((r) => r.level),
        unorderedEquals(['warning', 'critical']),
      );
    });

    test('a logger never initialized keeps at most maxLogsInMemory lines '
        'waiting', () async {
      for (var i = 0; i < AppLoggerService.maxLogsInMemory + 10; i++) {
        logger.warning('T', 'line $i');
      }

      await logger.initialize(db, config: LogConfig.production);
      await logger.flushForTesting();

      final rows = await db.getAllLogs();
      expect(rows, hasLength(AppLoggerService.maxLogsInMemory));
      // The oldest went first.
      expect(rows.map((r) => r.message), isNot(contains('line 0')));
      expect(rows.map((r) => r.message), contains('line 1009'));
    });

    test('is not written when iOS refuses the backup exclusion', () async {
      device.refuseExclusion = true;
      await logger.initialize(db, config: LogConfig.production);

      logger.warning('T', 'a line');
      await logger.flushForTesting();

      expect(device.filesIn(device.support), isEmpty);
      // The database still keeps it.
      expect(await db.getAllLogs(), hasLength(1));
    });

    test('rotation keeps one previous file at most', () async {
      await logger.initialize(db, config: LogConfig.production);
      final big = 'x' * (AppLoggerService.maxLogFileSize + 1);

      device.logFile.writeAsStringSync(big);
      logger.warning('T', 'after the first rotation');
      await logger.flushForTesting();
      device.logFile.writeAsStringSync(big, mode: FileMode.append);
      logger.warning('T', 'after the second rotation');
      await logger.flushForTesting();

      expect(device.filesIn(device.logsDir), [
        'support/logs/app_logs.1.txt',
        'support/logs/app_logs.txt',
      ]);
      expect(
        device.logFile.readAsStringSync(),
        contains('after the second rotation'),
      );
    });

    test('start removes the logs and exports earlier versions left in '
        'Documents, and nothing else', () async {
      final docs = device.documents.path;
      File('$docs/app_logs.txt').writeAsStringSync('old');
      File('$docs/app_logs_20240101_120000.txt').writeAsStringSync('old');
      File('$docs/mooze_logs_20240101_120000.zip').writeAsStringSync('zip');
      File(
        '$docs/logs_export_20240101_120000/logs_memoria.log',
      ).createSync(recursive: true);
      File('$docs/keep.txt').writeAsStringSync('mine');
      File('${device.exportsDir.path}/mooze_logs_crash.zip')
        ..createSync(recursive: true)
        ..writeAsStringSync('left by a crash');
      // The copy the share sheet of Android keeps until the next share.
      final shareCache = '${device.temp.path}/share_plus';
      File('$shareCache/mooze_logs_20240101_120000.zip')
        ..createSync(recursive: true)
        ..writeAsStringSync('zip');
      File('$shareCache/photo.png').writeAsStringSync('not ours');

      await logger.initialize(db, config: LogConfig.production);

      expect(device.filesIn(device.documents), ['documents/keep.txt']);
      expect(device.filesIn(device.temp), ['tmp/share_plus/photo.png']);
    });
  });

  group('the export', () {
    test('is written to the temporary directory and deleted after the share '
        'callback', () async {
      await logger.initialize(db, config: LogConfig.production);
      String? shared;

      await logger.shareExport(
        walletId: 'wallet-1',
        debugHeader: _header(),
        share: (zipPath) async {
          shared = zipPath;
          expect(File(zipPath).existsSync(), isTrue);
        },
      );

      expect(shared, startsWith(device.exportsDir.path));
      expect(File(shared!).existsSync(), isFalse);
      expect(device.filesIn(device.temp), isEmpty);
      expect(device.filesIn(device.documents), isEmpty);
    });

    test('is deleted when sharing fails', () async {
      await logger.initialize(db, config: LogConfig.production);
      String? shared;

      await expectLater(
        logger.shareExport(
          walletId: 'wallet-1',
          debugHeader: _header(),
          share: (zipPath) async {
            shared = zipPath;
            throw StateError('share sheet failed');
          },
        ),
        throwsStateError,
      );

      expect(File(shared!).existsSync(), isFalse);
      expect(device.filesIn(device.temp), isEmpty);
    });

    Future<Map<String, String>> exportWithFinancialData({
      required bool includeAmounts,
    }) async {
      await logger.initialize(db, config: LogConfig.production);
      await db.insertSwap(
        SwapsCompanion.insert(
          sendAsset: 'BTC',
          receiveAsset: 'LBTC',
          sendAmount: BigInt.from(250000),
          receiveAmount: BigInt.from(249000),
          provider: const Value('sideswap'),
          walletId: const Value('wallet-1'),
          metadata: Value(
            jsonEncode({
              'orderId': 'order-7',
              'depositAddress': _btcAddress,
              'payoutAddress': _payoutAddress,
            }),
          ),
        ),
      );
      // A line an earlier version wrote, before log calls dropped amounts.
      await db.insertLog(
        AppLogsCompanion.insert(
          timestamp: DateTime(2024),
          level: 'warning',
          tag: 'SendValidation',
          message: 'Insufficient balance: requested 5000 sats',
        ),
      );
      logger.warning(
        'Send',
        'Broadcast refused',
        error: 'invalid destination $_lqAddress',
      );

      String? zip;
      Map<String, String>? files;
      await logger.shareExport(
        walletId: 'wallet-1',
        debugHeader: _header(),
        includeAmounts: includeAmounts,
        v2Transactions: [
          v2.Transaction(
            id: 'a' * 64,
            chain: ChainId.bitcoin,
            direction: v2.TransactionDirection.outgoing,
            status: v2.TransactionStatus.confirmed,
            amountSat: 98765,
            feeSat: 432,
            timestamp: DateTime(2024),
            address: _btcAddress,
          ),
        ],
        share: (zipPath) async {
          zip = zipPath;
          files = _unzip(zipPath);
        },
      );
      expect(File(zip!).existsSync(), isFalse);
      return files!;
    }

    test('shortens every address and leaves amounts out', () async {
      final files = await exportWithFinancialData(includeAmounts: false);
      final everything = files.values.join('\n');

      for (final address in [_btcAddress, _lqAddress, _payoutAddress]) {
        expect(everything, isNot(contains(address)));
      }
      final json = jsonDecode(files['mooze_export.json']!) as Map;
      final tx = (json['transactions'] as List).single as Map;
      expect(tx['address'], 'bc1qxy…0wlh');
      expect(tx['id'], 'a' * 64);
      expect(tx.keys, isNot(contains('amount')));
      expect(tx.keys, isNot(contains('feeSat')));
      final swap = (json['swaps'] as List).single as Map;
      expect(swap.keys, isNot(contains('sendAmount')));
      expect(swap.keys, isNot(contains('receiveAmount')));
      final metadata = jsonDecode(swap['metadata'] as String) as Map;
      expect(metadata, {
        'orderId': 'order-7',
        'depositAddress': 'bc1qxy…0wlh',
        'payoutAddress': 'bc1qar…5mdq',
      });
      expect(files['logs_memoria.log'], contains('lq1qqf…8a6g'));
      expect(everything, isNot(contains('5000 sats')));
      expect(everything, isNot(contains('123456')));
      expect(
        files['info.txt'],
        contains('Total Sats (sum across chains): hidden'),
      );
    });

    test(
      'keeps amounts when the user opts in, and still shortens addresses',
      () async {
        final files = await exportWithFinancialData(includeAmounts: true);
        final everything = files.values.join('\n');

        expect(everything, isNot(contains(_btcAddress)));
        final json = jsonDecode(files['mooze_export.json']!) as Map;
        final tx = (json['transactions'] as List).single as Map;
        expect(tx['amount'], '98765');
        expect(tx['feeSat'], '432');
        final swap = (json['swaps'] as List).single as Map;
        expect(swap['sendAmount'], '250000');
        expect(files['logs_banco.log'], contains('requested 5000 sats'));
        expect(
          files['info.txt'],
          contains('Total Sats (sum across chains): 123456'),
        );
      },
    );
  });

  group('wipe', () {
    test('removes the log files, the exports, the legacy files and the '
        'database rows', () async {
      await logger.initialize(db, config: LogConfig.production);
      logger.warning('T', 'about the removed wallet');
      await logger.flushForTesting();
      File('${device.exportsDir.path}/mooze_logs_x.zip')
        ..createSync(recursive: true)
        ..writeAsStringSync('zip');
      File('${device.documents.path}/app_logs.txt').writeAsStringSync('old');
      expect(device.logFile.existsSync(), isTrue);
      expect(await db.getAllLogs(), isNotEmpty);

      await logger.wipe();

      expect(device.filesIn(device.root), isEmpty);
      expect(await db.getAllLogs(), isEmpty);
      expect(logger.logs, isEmpty);
      // The directory stays, with its backup exclusion, for the next lines.
      expect(device.logsDir.existsSync(), isTrue);
    });

    test('drops the lines still waiting for a flush', () async {
      await logger.initialize(db, config: LogConfig.production);
      logger.warning('T', 'not yet flushed');

      await logger.wipe();
      await logger.flushForTesting();

      expect(device.logFile.existsSync(), isFalse);
      expect(await db.getAllLogs(), isEmpty);
    });
  });
}
