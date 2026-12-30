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

  /// The amount is below what SideShift takes, with the minimum in
  /// [CrossChainFailure.limit] when it is known.
  belowMinimum,

  /// The amount is above what SideShift takes, as [belowMinimum].
  aboveMaximum,

  /// The quote already made a transfer, here or in a request whose answer
  /// never came. Nothing was paid now; a new try needs a new quote.
  quoteUsed,

  /// Another creation of the same user is running: wait a few seconds.
  creationInProgress,

  /// SideShift has no price for the pair now.
  pairUnavailable,

  /// SideShift refuses for some minutes. Nothing was created.
  temporarilyUnavailable,

  /// SideShift refused the request.
  providerRejected,

  /// Too many transfers waiting for a deposit, with
  /// [CrossChainFailure.maxOpen] and [CrossChainFailure.retryAfter] when
  /// they are known.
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
    'below_min': belowMinimum,
    'above_max': aboveMaximum,
    'quote_used': quoteUsed,
    'creation_in_progress': creationInProgress,
    'pair_unavailable': pairUnavailable,
    'temporarily_unavailable': temporarilyUnavailable,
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
  const CrossChainFailure(
    this.code, {
    this.rawMessage,
    this.limit,
    this.maxOpen,
    this.retryAfter,
  });

  /// The failure of a core error message: its code, and the numbers the
  /// core writes as `name=value; ` before the text of the backend.
  factory CrossChainFailure.fromCoreMessage(String message) {
    String? number(String name) =>
        RegExp('[ :]$name=([0-9.]+);').firstMatch(message)?.group(1);
    final code = CrossChainErrorCode.fromCoreMessage(message);
    switch (code) {
      case CrossChainErrorCode.belowMinimum || CrossChainErrorCode.aboveMaximum:
        return CrossChainFailure(
          code,
          rawMessage: message,
          limit: number('limit'),
        );
      case CrossChainErrorCode.tooManyOpenShifts:
        final wait = int.tryParse(number('retry_after_s') ?? '');
        return CrossChainFailure(
          code,
          rawMessage: message,
          maxOpen: int.tryParse(number('max_open') ?? ''),
          retryAfter: wait == null ? null : Duration(seconds: wait),
        );
      default:
        return CrossChainFailure(code, rawMessage: message);
    }
  }

  final CrossChainErrorCode code;

  /// The minimum or the maximum SideShift takes, as a plain decimal in the
  /// coin of the deposit (`24.12`).
  final String? limit;

  /// Most transfers one user can have without a deposit.
  final int? maxOpen;

  /// Wait until the first of those transfers may give its place.
  final Duration? retryAfter;

  /// [limit] in base units of 8 decimals, the ones of every asset the
  /// wallet deposits, or null when there is none to read. A minimum rounds
  /// up and a maximum down, so an amount at it is always accepted.
  int? get limitUnits {
    final match = RegExp(r'^(\d+)(?:\.(\d+))?$').firstMatch(limit ?? '');
    if (match == null) return null;
    final fraction = match.group(2) ?? '';
    final units = int.tryParse(
      '${match.group(1)}${fraction.padRight(8, '0').substring(0, 8)}',
    );
    if (units == null) return null;
    final cut =
        fraction.length > 8 && fraction.substring(8).contains(RegExp('[1-9]'));
    return cut && code == CrossChainErrorCode.belowMinimum ? units + 1 : units;
  }

  /// Original message, for logs only. It can hold addresses: redact it.
  final String? rawMessage;

  @override
  String toString() => 'CrossChainFailure(${code.name})';
}
