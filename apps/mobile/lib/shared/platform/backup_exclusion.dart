import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps a file or a directory out of the device backups.
///
/// iOS backs up Application Support to iCloud and to the computer unless a
/// path says otherwise; `BackupExclusion` in `AppDelegate.swift` sets that
/// flag. A flag on a directory covers everything inside it. Android needs
/// nothing: the manifest turns backups off for the whole app.
abstract final class BackupExclusion {
  static const channel = MethodChannel('com.mooze/backup_exclusion');

  /// Excludes [path] from backups. Throws when iOS refuses: the caller must
  /// not write data that may leave the device.
  static Future<void> exclude(String path) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    await channel.invokeMethod<void>('exclude', path);
  }
}
