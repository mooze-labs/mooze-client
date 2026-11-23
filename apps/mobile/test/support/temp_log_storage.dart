import 'dart:io';

import 'package:mooze_mobile/services/log_storage.dart';

/// The directories of a device under one temporary root, for the logger.
///
/// [excluded] records every path the logger excludes from backups. Set
/// [refuseExclusion] to make iOS refuse it.
class TempLogDevice {
  TempLogDevice() : root = Directory.systemTemp.createTempSync('mooze_logs_') {
    for (final dir in [support, temp, documents]) {
      dir.createSync(recursive: true);
    }
  }

  final Directory root;
  final excluded = <String>[];
  bool refuseExclusion = false;

  Directory get support => Directory('${root.path}/support');
  Directory get temp => Directory('${root.path}/tmp');
  Directory get documents => Directory('${root.path}/documents');

  Directory get logsDir => Directory('${support.path}/logs');
  File get logFile => File('${logsDir.path}/app_logs.txt');
  Directory get exportsDir => Directory('${temp.path}/log_exports');

  LogStorage storage() => LogStorage(
    supportDirectory: () async => support,
    temporaryDirectory: () async => temp,
    documentsDirectory: () async => documents,
    excludeFromBackup: (path) async {
      if (refuseExclusion) throw const FileSystemException('refused');
      excluded.add(path);
    },
  );

  /// The paths of every file under [dir], relative to the root.
  List<String> filesIn(Directory dir) {
    if (!dir.existsSync()) return const [];
    return [
      for (final f in dir.listSync(recursive: true).whereType<File>())
        f.path.substring(root.path.length + 1),
    ]..sort();
  }

  void dispose() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  }
}
