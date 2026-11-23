import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../shared/platform/backup_exclusion.dart';

/// Where the logs and their exports live on the device.
///
/// The log file sits in Application Support, out of the device backups: the
/// logs describe a wallet and must not leave the device inside an iCloud or
/// computer backup. An export goes to the temporary directory and is deleted
/// once shared. Versions before this one wrote both to Documents, which is
/// backed up; [removeLegacyFiles] deletes what they left there.
class LogStorage {
  LogStorage({
    Future<Directory> Function()? supportDirectory,
    Future<Directory> Function()? temporaryDirectory,
    Future<Directory> Function()? documentsDirectory,
    Future<void> Function(String path)? excludeFromBackup,
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory,
       _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory,
       _excludeFromBackup = excludeFromBackup ?? BackupExclusion.exclude;

  final Future<Directory> Function() _supportDirectory;
  final Future<Directory> Function() _temporaryDirectory;
  final Future<Directory> Function() _documentsDirectory;
  final Future<void> Function(String path) _excludeFromBackup;

  static const logFileName = 'app_logs.txt';

  /// The rotated log file. Only one is kept.
  static const previousLogFileName = 'app_logs.1.txt';

  /// The directory of the log files, created and excluded from backups.
  /// Throws when it cannot be excluded.
  Future<Directory> logsDirectory() async {
    final support = await _supportDirectory();
    final dir = Directory('${support.path}/logs');
    await dir.create(recursive: true);
    await _excludeFromBackup(dir.path);
    return dir;
  }

  Future<File> logFile() async =>
      File('${(await logsDirectory()).path}/$logFileName');

  /// The directory of the exports, under the temporary directory.
  Future<Directory> exportsDirectory() async {
    final temp = await _temporaryDirectory();
    final dir = Directory('${temp.path}/log_exports');
    await dir.create(recursive: true);
    return dir;
  }

  /// Deletes the log files, the current one and the rotated one.
  Future<void> deleteLogFiles() async {
    final support = await _supportDirectory();
    await _deleteChildren(Directory('${support.path}/logs'));
  }

  /// Deletes every export, finished or left behind by a crash, and the copy
  /// that the share sheet of Android keeps in its own cache folder until the
  /// next share.
  Future<void> deleteExports() async {
    final temp = await _temporaryDirectory();
    await _deleteChildren(Directory('${temp.path}/log_exports'));
    final shareCache = Directory('${temp.path}/share_plus');
    if (!await shareCache.exists()) return;
    await for (final entity in shareCache.list()) {
      if (entity.path.split('/').last.startsWith('mooze_logs_')) {
        await entity.delete(recursive: true);
      }
    }
  }

  /// Deletes the log files and exports that earlier versions wrote to
  /// Documents. Leaves everything else there alone.
  Future<void> removeLegacyFiles() async {
    final documents = await _documentsDirectory();
    if (!await documents.exists()) return;
    await for (final entity in documents.list()) {
      final name = entity.path.split('/').last;
      if (name.startsWith('app_logs') ||
          name.startsWith('logs_export_') ||
          name.startsWith('mooze_logs_')) {
        await entity.delete(recursive: true);
      }
    }
  }

  /// Deletes the log files, the exports and what earlier versions left in
  /// Documents. Tries every part; throws the first failure.
  Future<void> wipe() async {
    Object? failure;
    StackTrace? failureStack;
    for (final step in [deleteLogFiles, deleteExports, removeLegacyFiles]) {
      try {
        await step();
      } catch (e, st) {
        failure ??= e;
        failureStack ??= st;
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
  }

  /// Deletes what [dir] holds and keeps [dir], so the backup exclusion set on
  /// it stays.
  static Future<void> _deleteChildren(Directory dir) async {
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      await entity.delete(recursive: true);
    }
  }
}
