import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:safe_device/safe_device.dart';

import '../../app/di/v2_providers.dart' show loggerProvider;
import '../logging/structured_logger.dart';

/// Why the device check flagged this device.
enum DeviceIntegrityIssue {
  /// Rooted (Android) or jailbroken (iOS).
  rooted,

  /// An emulator or a simulator.
  emulator,

  /// The app is installed on external storage (Android).
  externalStorage,

  /// The check itself failed.
  checkFailed,
}

/// The result of the root, jailbreak and emulator check (`safe_device`).
///
/// It is advisory, NOT a security control: a rooted device can hide from
/// the check, and a false positive must not lock users out of their own
/// funds. The app shows it as a warning and lets the user go on. Nothing is
/// gated on it, and it is not sent to the core or to the Mooze server.
@immutable
class DeviceIntegrity {
  const DeviceIntegrity(this.issues);

  static const DeviceIntegrity clean = DeviceIntegrity({});

  final Set<DeviceIntegrityIssue> issues;

  bool get flagged => issues.isNotEmpty;
}

/// The plugin calls of the check, so tests can replace them.
class DeviceIntegrityProbe {
  const DeviceIntegrityProbe({
    required this.isRooted,
    required this.isRealDevice,
    required this.isOnExternalStorage,
  });

  /// The `safe_device` calls. Its mock-location check is left out: on
  /// Android it needs the location permissions that the manifest removes,
  /// and on iOS it only repeats the two checks below.
  static final DeviceIntegrityProbe plugin = DeviceIntegrityProbe(
    isRooted: () => SafeDevice.isJailBroken,
    isRealDevice: () => SafeDevice.isRealDevice,
    isOnExternalStorage: () => SafeDevice.isOnExternalStorage,
  );

  final Future<bool> Function() isRooted;
  final Future<bool> Function() isRealDevice;
  final Future<bool> Function() isOnExternalStorage;
}

/// Runs the device check.
class DeviceIntegrityCheck {
  DeviceIntegrityCheck({
    required this.logger,
    DeviceIntegrityProbe? probe,
    this.releaseMode = kReleaseMode,
  }) : _probe = probe ?? DeviceIntegrityProbe.plugin;

  final StructuredLogger logger;
  final DeviceIntegrityProbe _probe;

  /// Debug and profile builds count as clean: they run on emulators.
  final bool releaseMode;

  Future<DeviceIntegrity> run() async {
    if (!releaseMode) return DeviceIntegrity.clean;
    final DeviceIntegrity result;
    try {
      final rooted = await _probe.isRooted();
      final realDevice = await _probe.isRealDevice();
      final externalStorage = await _probe.isOnExternalStorage();
      result = DeviceIntegrity({
        if (rooted) DeviceIntegrityIssue.rooted,
        if (!realDevice) DeviceIntegrityIssue.emulator,
        if (externalStorage) DeviceIntegrityIssue.externalStorage,
      });
    } catch (e) {
      logger.warn('device.integrity.check_failed', {'error': '$e'});
      return const DeviceIntegrity({DeviceIntegrityIssue.checkFailed});
    }
    logger.info('device.integrity', {
      'issues': result.issues.map((i) => i.name).join(','),
    });
    return result;
  }
}

final deviceIntegrityCheckProvider = Provider<DeviceIntegrityCheck>(
  (ref) => DeviceIntegrityCheck(logger: ref.read(loggerProvider)),
);

/// The device check, run once per launch, when the home first asks.
final deviceIntegrityProvider = FutureProvider<DeviceIntegrity>(
  (ref) => ref.read(deviceIntegrityCheckProvider).run(),
);

/// The user put the warning away for this launch.
final deviceIntegrityWarningDismissedProvider = StateProvider<bool>(
  (ref) => false,
);

/// What to warn the user about now: nothing while the check runs, on a
/// clean device, or once the user put the warning away.
final deviceIntegrityWarningProvider = Provider<Set<DeviceIntegrityIssue>>((
  ref,
) {
  if (ref.watch(deviceIntegrityWarningDismissedProvider)) return const {};
  return ref.watch(deviceIntegrityProvider).valueOrNull?.issues ?? const {};
});
