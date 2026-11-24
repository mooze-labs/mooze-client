import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';

import '../infra/core/core_test_fixtures.dart';

/// The device check (`safe_device`) as the app runs it, with the plugin
/// answers of a test.
///
/// [releaseMode] is true by default: a debug build counts every device as
/// clean, and tests run in debug. [error] makes both plugin calls throw.
/// [asked] records each plugin call.
DeviceIntegrityCheck fakeDeviceCheck({
  bool rooted = false,
  bool realDevice = true,
  bool releaseMode = true,
  Object? error,
  List<String>? asked,
  MemoryLogger? logger,
}) => DeviceIntegrityCheck(
  logger: logger ?? MemoryLogger(),
  releaseMode: releaseMode,
  probe: DeviceIntegrityProbe(
    isRooted: () async {
      asked?.add('rooted');
      if (error != null) throw error;
      return rooted;
    },
    isRealDevice: () async {
      asked?.add('realDevice');
      if (error != null) throw error;
      return realDevice;
    },
  ),
);

/// Overrides the device check of the app with [check].
Override deviceCheckOverride(DeviceIntegrityCheck check) =>
    deviceIntegrityCheckProvider.overrideWithValue(check);

/// A device where the check closes Pix, and the reason the user reads.
class ClosedDevice {
  const ClosedDevice(
    this.label, {
    required this.platform,
    this.rooted = false,
    this.realDevice = true,
  });

  final String label;

  /// The platform where the result comes from. The check asks the same
  /// plugin call for root and jailbreak.
  final TargetPlatform platform;
  final bool rooted;
  final bool realDevice;

  DeviceIntegrityCheck check() =>
      fakeDeviceCheck(rooted: rooted, realDevice: realDevice);

  String reason(AppLocalizations t) =>
      rooted ? t.device_integrity_rooted : t.device_integrity_emulator;

  @override
  String toString() => label;
}

/// Every result that closes Pix: root, jailbreak and emulator.
const closedDevices = [
  ClosedDevice('rooted', platform: TargetPlatform.android, rooted: true),
  ClosedDevice('jailbroken', platform: TargetPlatform.iOS, rooted: true),
  ClosedDevice('emulator', platform: TargetPlatform.android, realDevice: false),
];
