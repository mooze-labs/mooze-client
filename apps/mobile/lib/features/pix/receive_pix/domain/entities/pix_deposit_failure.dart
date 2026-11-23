/// Why a Pix deposit was not created.
enum PixDepositErrorCode {
  /// The request failed. [PixDepositFailure.message] says why.
  failed,

  /// The server took too long before the deposit request left the app,
  /// for example while the session was renewed. Nothing was created, so
  /// trying again is safe.
  timeout,

  /// The deposit request timed out after it left the app. The server may
  /// have created the deposit, and the app cannot find it: the request
  /// takes no idempotency key yet and no lookup exists. Never send it
  /// again on the user's behalf.
  outcomeUnknown,
}

/// A failed Pix deposit creation.
class PixDepositFailure {
  const PixDepositFailure(this.code, {this.message});

  /// A failure with the text to show.
  const PixDepositFailure.failed(String this.message)
    : code = PixDepositErrorCode.failed;

  final PixDepositErrorCode code;

  /// The text to show for [PixDepositErrorCode.failed]. For the other codes
  /// it is the core text, kept for the logs: screens show their own copy.
  final String? message;

  @override
  String toString() => 'PixDepositFailure(${code.name}, $message)';
}
