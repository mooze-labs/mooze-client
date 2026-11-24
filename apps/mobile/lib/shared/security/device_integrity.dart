import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:safe_device/safe_device.dart';

import '../../app/di/v2_providers.dart' show loggerProvider;
import '../logging/structured_logger.dart';
import '../user/providers/user_service_provider.dart';

/// Why the device check flagged this device.
enum DeviceIntegrityIssue {
  /// Rooted (Android) or jailbroken (iOS).
  rooted,

  /// An emulator or a simulator.
  emulator,
}

/// The result of the root, jailbreak and emulator check (`safe_device`).
///
/// It is NOT a security control: the check runs on the device, a rooted
/// device can hide from it, and it is not sent to the core or to the Mooze
/// server. Two things read it: the home shows a notice until the user puts
/// it away, and Pix stays closed, by a Mooze rule (`pixAccessProvider`).
/// The rest of the wallet works on a flagged device.
///
/// The app on external storage and a check that fails count as clean: they
/// neither warn nor close Pix.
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
  });

  /// The `safe_device` calls. Its mock-location check is left out: on
  /// Android it needs the location permissions that the manifest removes,
  /// and on iOS it only repeats the two checks below. Its external-storage
  /// check is left out too: the app acts on neither.
  static final DeviceIntegrityProbe plugin = DeviceIntegrityProbe(
    isRooted: () => SafeDevice.isJailBroken,
    isRealDevice: () => SafeDevice.isRealDevice,
  );

  final Future<bool> Function() isRooted;
  final Future<bool> Function() isRealDevice;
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
    // Each call stands alone: one that fails flags nothing, and does not
    // hide what the other found.
    final rooted = await _ask('rooted', _probe.isRooted);
    final realDevice = await _ask('real_device', _probe.isRealDevice);
    final result = DeviceIntegrity({
      if (rooted == true) DeviceIntegrityIssue.rooted,
      if (realDevice == false) DeviceIntegrityIssue.emulator,
    });
    logger.info('device.integrity', {
      'issues': result.issues.map((i) => i.name).join(','),
    });
    return result;
  }

  /// The answer of [call], or null when it fails.
  Future<bool?> _ask(String name, Future<bool> Function() call) async {
    try {
      return await call();
    } catch (e) {
      logger.warn('device.integrity.check_failed', {
        'check': name,
        'error': '$e',
      });
      return null;
    }
  }
}

final deviceIntegrityCheckProvider = Provider<DeviceIntegrityCheck>(
  (ref) => DeviceIntegrityCheck(logger: ref.read(loggerProvider)),
);

/// The device check, run once per launch, when the home or Pix first asks.
final deviceIntegrityProvider = FutureProvider<DeviceIntegrity>(
  (ref) => ref.read(deviceIntegrityCheckProvider).run(),
);

/// Whether the user put the home notice away. The answer is kept on the
/// device: the notice shows until the first time the user puts it away,
/// and never again on this install. Pix stays closed all the same.
class DeviceIntegrityNoticeDismissed extends Notifier<bool> {
  /// The preference that keeps the answer.
  static const preferenceKey = 'device_integrity_notice_dismissed';

  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(preferenceKey) ?? false;

  /// Puts the notice away for good.
  Future<void> dismiss() async {
    state = true;
    await ref.read(sharedPreferencesProvider).setBool(preferenceKey, true);
  }
}

final deviceIntegrityWarningDismissedProvider =
    NotifierProvider<DeviceIntegrityNoticeDismissed, bool>(
      DeviceIntegrityNoticeDismissed.new,
    );

/// What the home notice names now: nothing while the check runs, on a
/// clean device, or once the user put the notice away.
final deviceIntegrityWarningProvider = Provider<Set<DeviceIntegrityIssue>>((
  ref,
) {
  final issues =
      ref.watch(deviceIntegrityProvider).valueOrNull?.issues ?? const {};
  // A clean device never reads the preference.
  if (issues.isEmpty) return const {};
  if (ref.watch(deviceIntegrityWarningDismissedProvider)) return const {};
  return issues;
});
