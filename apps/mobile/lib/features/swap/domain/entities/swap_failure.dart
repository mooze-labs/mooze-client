/// Why a swap did not complete.
class SwapFailure {
  const SwapFailure(this.message, {this.outcomeUnknown = false});

  /// The failure as the core worded it.
  final String message;

  /// The signed swap may have reached SideSwap, so it may still complete.
  /// It is never a plain failure: the user must not swap again until the
  /// core settles it.
  final bool outcomeUnknown;

  @override
  String toString() => message;
}
