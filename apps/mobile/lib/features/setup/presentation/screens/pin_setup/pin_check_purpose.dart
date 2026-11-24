/// Why a PIN screen asks for the PIN. It decides whether the device
/// passcode may stand in for the PIN.
enum PinCheckPurpose {
  /// Opening the app: the PIN of a cold start and the lock of the session
  /// on resume. The device passcode opens it too, while the user allows it
  /// (`devicePasscodeUnlockProvider`).
  unlockApp,

  /// An action that must prove the user knows the app PIN: the recovery
  /// phrase, the deletion of the wallet, a PIN change, a change of the
  /// security settings, the exit of merchant mode, the wallet of an earlier
  /// installation. The device passcode is often known to people around the
  /// user, so it never stands in here.
  sensitiveAction,
}
