/// Failure taxonomy for peg operations.
///
/// No variant carries copy for the user: the screens show the text of the
/// variant in the user's language (`pegErrorText`). [toString] and the
/// details are for the logs.
sealed class PegError {
  const PegError();
}

/// Amount is below SideSwap's published minimum for this direction.
class PegBelowMinimum extends PegError {
  const PegBelowMinimum({required this.minimumSat, required this.actualSat});
  final int minimumSat;
  final int actualSat;

  @override
  String toString() => 'PegBelowMinimum(min=$minimumSat, actual=$actualSat)';
}

/// Wallet cannot cover the amount plus fees.
class PegInsufficientFunds extends PegError {
  const PegInsufficientFunds(this.detail);
  final String detail;

  @override
  String toString() => 'PegInsufficientFunds($detail)';
}

/// SideSwap rejected the request or returned an unusable payload.
class PegProviderRejected extends PegError {
  const PegProviderRejected(this.detail);
  final String detail;

  @override
  String toString() => 'PegProviderRejected($detail)';
}

/// The peg order does not exist (bad order id, or SideSwap forgot it).
class PegOrderNotFound extends PegError {
  const PegOrderNotFound(this.orderId);
  final String orderId;

  @override
  String toString() => 'PegOrderNotFound($orderId)';
}

/// Transport-level problem — socket down, no response in time. Retryable
/// *for reads*; see [PegUnknownOutcome] for writes.
class PegTransportFailure extends PegError {
  const PegTransportFailure(this.detail);
  final String detail;

  @override
  String toString() => 'PegTransportFailure($detail)';
}

/// The wallet could not build, sign, or broadcast the funding transaction.
class PegWalletFailure extends PegError {
  const PegWalletFailure(this.detail);
  final String detail;

  @override
  String toString() => 'PegWalletFailure($detail)';
}

/// No Bitcoin fee rate to fund a peg-in: no fee source answered. Nothing
/// was quoted or built; the wallet never picks a rate on its own.
class PegFeeUnavailable extends PegError {
  const PegFeeUnavailable();

  @override
  String toString() => 'PegFeeUnavailable()';
}

/// Another Liquid spend is holding the shared UTXO lock.
class PegWalletBusy extends PegError {
  const PegWalletBusy(this.detail);
  final String detail;

  @override
  String toString() => 'PegWalletBusy($detail)';
}

class PegUnknownOutcome extends PegError {
  const PegUnknownOutcome({
    required this.stage,
    required this.detail,
    this.orderId,
  });

  /// Where the ambiguity arose: `createOrder`, `broadcast`, …
  final String stage;
  final String detail;

  /// Present when the order was created before the ambiguity — makes
  /// reconciliation possible.
  final String? orderId;

  @override
  String toString() => 'PegUnknownOutcome($stage, $detail, order=$orderId)';
}

/// The external payout address is not an address of the payout chain on
/// the app's network. No order was created.
class PegInvalidPayoutAddress extends PegError {
  const PegInvalidPayoutAddress();

  @override
  String toString() => 'PegInvalidPayoutAddress()';
}

/// SideSwap reported the order with a payout or deposit address other than
/// the one asked for or given. Nothing was signed or sent, and the order is
/// failed.
class PegAddressMismatch extends PegError {
  const PegAddressMismatch();

  @override
  String toString() => 'PegAddressMismatch()';
}

/// A failure of mooze-core with no peg code of its own. [detail] is the
/// core's text, for the logs.
class PegCoreFailure extends PegError {
  const PegCoreFailure(this.detail);
  final String detail;

  @override
  String toString() => 'PegCoreFailure($detail)';
}
