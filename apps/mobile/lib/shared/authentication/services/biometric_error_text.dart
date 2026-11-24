import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';

/// The copy of a failed biometric or device-credential prompt, by its code.
///
/// [AuthError.message] is the platform's own text: it can be in another
/// language than the app, or name the plugin. It stays out of the screen.
String biometricErrorText(AppLocalizations t, AuthError error) {
  return switch (error.code) {
    // local_auth on iOS, and the Android bridge (`CredentialAuthBridge`).
    auth_error.lockedOut ||
    auth_error.permanentlyLockedOut ||
    'LOCKED_OUT' => t.biometric_setup_locked,
    auth_error.notAvailable ||
    auth_error.notEnrolled ||
    auth_error.passcodeNotSet ||
    'NOT_AVAILABLE' ||
    'NO_DEVICE_CREDENTIAL' => t.pin_biometric_unavailable,
    _ => t.biometric_setup_failed,
  };
}
