/// Why a PIN screen asks for the PIN. It decides where the biometric and
/// the device passcode may stand in for the PIN.
enum PinCheckPurpose {
  /// Opening the app: the PIN of a cold start and the lock of the session
  /// on resume. The device passcode opens it while the user allows it
  /// (`devicePasscodeUnlockProvider`). Under the hard lock, the biometric
  /// and the device passcode still open it.
  unlockApp,

  /// An action that asks again who the user is: the recovery phrase, the
  /// deletion of the wallet, a PIN change, a change of the security
  /// settings, the exit of merchant mode. The device passcode stands in
  /// for the PIN here too while the user allows it: an owner whose passcode
  /// others know (a family, a shop) turns it off, and then the app PIN or
  /// the biometric alone go through. Under the hard lock, the recovery
  /// phrase alone.
  sensitiveAction,

  /// Using or removing the wallet that an earlier installation left in the
  /// Keychain. Deleting the app erased its preferences, and with them the
  /// user's choice on the device passcode, which is back at its default.
  /// Offering it here would let whoever knows the passcode undo an owner
  /// who turned it off, by deleting the app. So the PIN of that wallet or
  /// the biometric; under the hard lock, the recovery phrase alone.
  earlierInstallation,
}
