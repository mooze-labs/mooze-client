/// Why a cross-chain operation did not finish. One code per family of the
/// core (`sideshift <code>` prefix of the core error message). Screens show
/// a translated text for each code, never [CrossChainFailure.rawMessage].
enum CrossChainErrorCode {
  /// An address is not valid on its network.
  invalidAddress,

  /// The backend does not offer this pair.
  pairNotAllowed,

  /// Any other refused input.
  invalidInput,

  /// The account may not use the feature.
  accountBlocked,

  /// SideShift refuses the user's location.
  regionBlocked,

  /// Unknown or foreign transfer.
  notFound,

  /// SideShift refused the request.
  providerRejected,

  /// Too many transfers waiting for a deposit.
  tooManyOpenShifts,

  /// Too many requests; the user must wait.
  rateLimited,

  /// The backend has no SideShift configuration: hide the feature.
  notConfigured,

  /// SideShift or the backend is unavailable; nothing was created.
  unavailable,

  /// A transfer may have been created. Nothing was paid. Do not retry on
  /// your own.
  outcomeUnknown,

  /// The session is missing or was refused.
  session,

  /// No connection.
  network,

  /// The request took too long.
  timeout,

  /// The transfer the backend returned does not match the request. Nothing
  /// was paid or shown.
  shiftMismatch,

  /// The quote or the transfer expires too soon to be funded.
  quoteExpired,

  /// The Liquid fee rose above the accepted maximum. Nothing was signed.
  feeLimitExceeded,

  /// Not enough USDT, or not enough L-BTC for the fee. Nothing was signed.
  insufficientFunds,

  /// An earlier transfer has an unknown outcome; it blocks new ones.
  operationPending,

  /// The feature is off on this network or for this destination.
  notAvailable,

  /// The Liquid wallet is not connected.
  notConnected,

  /// Anything else.
  unexpected;

  /// The code of a core error message (`sideshift <code>[: detail]`).
  /// Unknown prefixes give [unexpected].
  static CrossChainErrorCode fromCoreMessage(String message) {
    const prefix = 'sideshift ';
    if (!message.startsWith(prefix)) return unexpected;
    final rest = message.substring(prefix.length);
    final end = rest.indexOf(':');
    final code = (end < 0 ? rest : rest.substring(0, end)).trim();
    return _byCoreCode[code] ?? unexpected;
  }

  static const Map<String, CrossChainErrorCode> _byCoreCode = {
    'invalid_address': invalidAddress,
    'pair_not_allowed': pairNotAllowed,
    'invalid_input': invalidInput,
    'account_blocked': accountBlocked,
    'region_blocked': regionBlocked,
    'not_found': notFound,
    'provider_rejected': providerRejected,
    'too_many_open_shifts': tooManyOpenShifts,
    'rate_limited': rateLimited,
    'not_configured': notConfigured,
    'unavailable': unavailable,
    'outcome_unknown': outcomeUnknown,
    'session': session,
    'network': network,
    'timeout': timeout,
    'shift_mismatch': shiftMismatch,
    'quote_expired': quoteExpired,
    'fee_limit_exceeded': feeLimitExceeded,
    'insufficient_funds': insufficientFunds,
    'operation_pending': operationPending,
    'not_available': notAvailable,
    'not_connected': notConnected,
    'unexpected': unexpected,
  };
}

/// A failed cross-chain operation.
class CrossChainFailure {
  const CrossChainFailure(this.code, {this.rawMessage});

  final CrossChainErrorCode code;

  /// Original message, for logs only. It can hold addresses: redact it.
  final String? rawMessage;

  @override
  String toString() => 'CrossChainFailure(${code.name})';
}
