import 'package:mooze_core_bridge/mooze_core_bridge.dart' as bridge;
import 'package:mooze_mobile/infra/core/core_bridge.dart';

/// The slow, memory-hard hash of the PIN (scrypt, in the Rust core).
///
/// Its text carries the version and the parameters:
/// `v2$scrypt$ln=14,r=8,p=5$<salt>$<hash>`.
abstract interface class PinKdf {
  /// Hashes [pin] with a fresh random salt.
  Future<String> hash(String pin);

  /// Whether [pin] matches the v2 hash [stored]. Throws on a malformed
  /// [stored].
  Future<bool> verify(String pin, String stored);

  /// Whether [stored] should be rehashed with the current parameters.
  bool needsUpgrade(String stored);
}

/// The tag that opens a v2 hash.
const String pinHashV2Prefix = 'v2\$';

/// [PinKdf] of the Rust core. The hash runs on the bridge's worker pool,
/// never on the UI thread.
class CorePinKdf implements PinKdf {
  const CorePinKdf();

  @override
  Future<String> hash(String pin) async {
    await MoozeCoreBridge.ensureLibrary();
    return bridge.pinHash(pin: pin);
  }

  @override
  Future<bool> verify(String pin, String stored) async {
    await MoozeCoreBridge.ensureLibrary();
    return bridge.pinVerify(pin: pin, stored: stored);
  }

  @override
  bool needsUpgrade(String stored) =>
      bridge.pinHashNeedsUpgrade(stored: stored);
}
