import 'dart:async';

import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'package:mooze_mobile/database/database.dart';

import '../../domain/entities/chain.dart';
import '../../shared/logging/structured_logger.dart';
import '../migration/flutter_data_exporter.dart';
import 'core_dto_mapper.dart';

/// Opens mooze-core for the app and runs the one-time data import.
///
/// Steps of [open]:
/// 1. Initialize `MoozeCoreLib` once per process.
/// 2. Open the core in `<application support>/mooze_core` with the
///    Electrum backend and the custom node URLs from SharedPreferences.
/// 3. Run [configure] (secure storage, API base URL, device checks).
///    Nothing else uses the core before this step.
/// 4. If the core is not migrated, export the Flutter data and import it.
///
/// A failed import does not block the wallet. The core keeps its migration
/// marker unset, so the import runs again on the next launch.
class MoozeCoreBridge {
  MoozeCoreBridge({
    required this.logger,
    Future<void> Function()? initLib,
    Future<MoozeCore> Function(CoreConfig config)? opener,
    Future<String> Function()? dataDirResolver,
    Future<void> Function(MoozeCore core)? configure,
  })  : _initLib = initLib ?? _initOnce,
        _configure = configure,
        _opener = opener ?? ((config) => MoozeCore.open(config: config)),
        _dataDirResolver = dataDirResolver ?? _defaultDataDir;

  final StructuredLogger logger;
  final Future<void> Function() _initLib;
  final Future<MoozeCore> Function(CoreConfig config) _opener;
  final Future<String> Function() _dataDirResolver;
  final Future<void> Function(MoozeCore core)? _configure;

  /// SharedPreferences key of the custom Bitcoin node.
  static const String bitcoinNodeUrlKey = 'bitcoin_node_url';

  /// SharedPreferences key of the custom Liquid node.
  static const String liquidNodeUrlKey = 'liquid_node_url';

  /// Subdirectory of the application support directory that the core owns.
  static const String dataDirName = 'mooze_core';

  static Future<void>? _libInit;

  /// Loads the native library without opening the core, for the pure
  /// functions of the bridge (the PIN hash). Safe to call many times.
  static Future<void> ensureLibrary() => _initOnce();

  /// Initializes `MoozeCoreLib` once. A failed init clears the cache, so
  /// the next call tries again.
  static Future<void> _initOnce() {
    return _libInit ??= MoozeCoreLib.init().catchError((Object e) {
      _libInit = null;
      throw e;
    });
  }

  static Future<String> _defaultDataDir() async {
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}/$dataDirName';
  }

  /// Builds the [CoreConfig] for [network] from the stored node URLs.
  Future<CoreConfig> buildConfig({
    required AppNetwork network,
    required SharedPreferences preferences,
  }) async {
    return CoreConfig(
      dataDir: await _dataDirResolver(),
      network: networkToDto(network),
      // The app uses Electrum today, through the lwk/bdk services.
      backend: BackendDto.electrum,
      bitcoinNodeUrl: preferences.getString(bitcoinNodeUrlKey) ?? '',
      liquidNodeUrl: preferences.getString(liquidNodeUrlKey) ?? '',
    );
  }

  /// Opens the core and runs the one-time import.
  ///
  /// [snapshotJson] builds the import snapshot. It runs only when the core
  /// is not migrated yet. [dropLegacyPayers] deletes the payers of the
  /// legacy app database once the core holds them (see [securePayers]).
  Future<MoozeCore> open({
    required AppNetwork network,
    required SharedPreferences preferences,
    required Future<String> Function() snapshotJson,
    Future<int> Function()? dropLegacyPayers,
  }) async {
    final t0 = DateTime.now();
    await _initLib();
    final config = await buildConfig(network: network, preferences: preferences);
    final core = await _opener(config);
    logger.info('core.opened', {
      'network': network.name,
      'custom_bitcoin_node': config.bitcoinNodeUrl.isNotEmpty,
      'custom_liquid_node': config.liquidNodeUrl.isNotEmpty,
      'dur_ms': DateTime.now().difference(t0).inMilliseconds,
    });
    await runConfigure(core);
    if (await runImport(core, snapshotJson)) {
      await securePayers(core, dropLegacyPayers);
    }
    return core;
  }

  /// Runs [configure] on [core]. Never throws: a failure is logged, and
  /// the wallet works without the API session.
  Future<void> runConfigure(MoozeCore core) async {
    final configure = _configure;
    if (configure == null) return;
    try {
      await configure(core);
    } catch (e, st) {
      final detail = e is CoreError ? coreErrorMessage(e) : '$e';
      logger.error('core.configure.failed', {'error': detail},
          error: e, stackTrace: st);
    }
  }

  /// Runs the one-time Flutter data import if the core needs it. Never
  /// throws: every failure is logged, and the next launch tries again.
  /// Returns whether the core holds the Flutter data.
  Future<bool> runImport(
    MoozeCore core,
    Future<String> Function() snapshotJson,
  ) async {
    try {
      if (await core.isMigrated()) {
        logger.debug('core.import.skip', {'reason': 'already_migrated'});
        return true;
      }
      final t0 = DateTime.now();
      final json = await snapshotJson();
      final report = await core.importFlutterSnapshot(snapshotJson: json);
      logger.info('core.import.done', {
        'already_done': report.alreadyDone,
        'copied': {for (final c in report.copied) c.table: c.count},
        'skipped_count': report.skipped.length,
        'dur_ms': DateTime.now().difference(t0).inMilliseconds,
      });
      for (final s in report.skipped) {
        logger.warn('core.import.skipped_row',
            {'table': s.table, 'key': s.key, 'reason': s.reason});
      }
      return true;
    } catch (e, st) {
      final detail = e is CoreError ? coreErrorMessage(e) : '$e';
      logger.error('core.import.failed', {'error': detail, 'will_retry': true},
          error: e, stackTrace: st);
      return false;
    }
  }

  /// Keeps the documents of the favorite payers in the secure store only.
  /// Call it once the core holds the Flutter data.
  ///
  /// It deletes the payers of the legacy app database, which kept their
  /// CPF and CNPJ in plain SQLite. Then it reads the payers once: the core
  /// moves the ones it kept in its key-value store to the secure store on
  /// the first read, so they move at launch, not when the user next opens
  /// them. Never throws: a failure is logged, and the next launch tries
  /// again.
  Future<void> securePayers(
    MoozeCore core,
    Future<int> Function()? dropLegacyPayers,
  ) async {
    try {
      final dropped = await dropLegacyPayers?.call() ?? 0;
      await core.favoritePayersList();
      if (dropped > 0) {
        logger.info('core.payers.legacy_dropped', {'count': dropped});
      }
    } catch (e, st) {
      final detail = e is CoreError ? coreErrorMessage(e) : '$e';
      logger.error(
          'core.payers.secure_failed', {'error': detail, 'will_retry': true},
          error: e, stackTrace: st);
    }
  }

  /// Opens the core for the app, with the snapshot built by
  /// [FlutterDataExporter] from the app databases.
  Future<MoozeCore> openForApp({
    required AppNetwork network,
    required AppDatabase appDatabase,
    required sqlite.Database transactionDatabase,
    SharedPreferences? preferences,
  }) async {
    final prefs = preferences ?? await SharedPreferences.getInstance();
    return open(
      network: network,
      preferences: prefs,
      snapshotJson: () => FlutterDataExporter(
        appDatabase: appDatabase,
        transactionDatabase: transactionDatabase,
        preferences: prefs,
      ).exportJson(),
      dropLegacyPayers: appDatabase.deleteAllFavoritePayers,
    );
  }
}
