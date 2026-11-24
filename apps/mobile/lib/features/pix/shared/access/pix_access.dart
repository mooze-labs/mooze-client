import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
  const PixAccess._(this.blockedBy);

  /// The access that the device check [integrity] gives.
  factory PixAccess.of(DeviceIntegrity integrity) =>
      PixAccess._(integrity.issues.intersection(pixBlockingIssues));

  static const PixAccess open = PixAccess._({});

  /// The results of the check that close Pix. Empty when Pix is open.
  final Set<DeviceIntegrityIssue> blockedBy;

  bool get allowed => blockedBy.isEmpty;
}

/// Pix access on this device, from the device check of this launch.
///
/// Debug and profile builds are open: the check counts them as clean. A
/// check that fails opens Pix: it flags nothing. Putting the home notice
/// away changes nothing here.
final pixAccessProvider = FutureProvider<PixAccess>((ref) async {
  try {
    return PixAccess.of(await ref.watch(deviceIntegrityProvider.future));
  } catch (_) {
    return PixAccess.open;
  }
});
