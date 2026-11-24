import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/security/device_integrity.dart';

/// The results of the device check that close Pix on this device.
///
/// A Mooze rule: a rooted or jailbroken device, or an emulator, does not use
/// Pix. The rest of the wallet works on every device. The rule lives here
/// alone, so it can change in one place.
///
/// It is not a security control. The check runs on the device, which can
/// hide from it, and the server does not know its result. Only a
/// server-side attestation (Play Integrity, App Attest) could enforce it.
const Set<DeviceIntegrityIssue> pixBlockingIssues = {
  DeviceIntegrityIssue.rooted,
  DeviceIntegrityIssue.emulator,
};

/// Whether this device may use Pix, and why not.
@immutable
class PixAccess {
  const PixAccess._(this.blockedBy, {this.testNetwork = false});

  /// The access that the device check [integrity] gives.
  factory PixAccess.of(DeviceIntegrity integrity) =>
      PixAccess._(integrity.issues.intersection(pixBlockingIssues));

  static const PixAccess open = PixAccess._({});

  /// Pix in a test-network build: closed. Pix moves real reais through the
  /// production backend, and no staging backend exists yet.
  static const PixAccess onTestNetwork = PixAccess._({}, testNetwork: true);

  /// The results of the check that close Pix. Empty when Pix is open.
  final Set<DeviceIntegrityIssue> blockedBy;

  /// True when the app runs on a test network, which closes Pix whatever
  /// the device.
  final bool testNetwork;

  bool get allowed => blockedBy.isEmpty && !testNetwork;
}

/// Pix access on this device, from the device check of this launch.
///
/// A test-network build is closed, without the check. Debug and profile
/// builds are otherwise open: the check counts them as clean. A check that
/// fails opens Pix: it flags nothing. Putting the home notice away changes
/// nothing here.
final pixAccessProvider = FutureProvider<PixAccess>((ref) async {
  if (ref.watch(appNetworkProvider).isTest) return PixAccess.onTestNetwork;
  try {
    return PixAccess.of(await ref.watch(deviceIntegrityProvider.future));
  } catch (e, st) {
    // A check that cannot run flags nothing (see above).
    AppLoggerService().caught(
      'PixAccess',
      'device check failed, Pix stays open',
      e,
      stackTrace: st,
    );
    return PixAccess.open;
  }
});
