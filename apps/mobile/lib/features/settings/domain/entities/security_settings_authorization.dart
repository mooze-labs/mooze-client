import 'package:mooze_mobile/shared/authorization/one_time_authorization.dart';

/// Proof that the user confirmed, with the PIN or the biometric in the
/// current flow, a change that lowers the protection of the app: turning
/// off the lock or the app switcher shield, lengthening the time before the
/// lock, or letting the device passcode open the app.
///
/// The security screen issues one after a forced check and hands it to the
/// setting, which redeems it once before it writes. A change that raises
/// the protection needs none.
final class SecuritySettingsAuthorization extends OneTimeAuthorization {
  const SecuritySettingsAuthorization({
    required super.nonce,
    required super.issuedAt,
  });
}
