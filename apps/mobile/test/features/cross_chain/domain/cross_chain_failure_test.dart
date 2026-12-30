import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';

void main() {
  test('reads every code the core gives to a refusal of the backend', () {
    const codes = {
      'invalid_address': CrossChainErrorCode.invalidAddress,
      'pair_not_allowed': CrossChainErrorCode.pairNotAllowed,
      'invalid_input': CrossChainErrorCode.invalidInput,
      'below_min': CrossChainErrorCode.belowMinimum,
      'above_max': CrossChainErrorCode.aboveMaximum,
      'account_blocked': CrossChainErrorCode.accountBlocked,
      'region_blocked': CrossChainErrorCode.regionBlocked,
      'not_found': CrossChainErrorCode.notFound,
      'quote_expired': CrossChainErrorCode.quoteExpired,
      'quote_used': CrossChainErrorCode.quoteUsed,
      'provider_rejected': CrossChainErrorCode.providerRejected,
      'too_many_open_shifts': CrossChainErrorCode.tooManyOpenShifts,
      'creation_in_progress': CrossChainErrorCode.creationInProgress,
      'rate_limited': CrossChainErrorCode.rateLimited,
      'outcome_unknown': CrossChainErrorCode.outcomeUnknown,
      'pair_unavailable': CrossChainErrorCode.pairUnavailable,
      'unavailable': CrossChainErrorCode.unavailable,
      'temporarily_unavailable': CrossChainErrorCode.temporarilyUnavailable,
      'not_configured': CrossChainErrorCode.notConfigured,
    };
    for (final MapEntry(key: code, value: expected) in codes.entries) {
      final message = 'sideshift $code: http 400 some_code: some text';
      final failure = CrossChainFailure.fromCoreMessage(message);
      expect(failure.code, expected, reason: code);
      expect(failure.rawMessage, message);
      expect(
        (failure.limit, failure.maxOpen, failure.retryAfter),
        (null, null, null),
        reason: code,
      );
    }
  });

  test('reads the numbers the core writes before the text', () {
    final low = CrossChainFailure.fromCoreMessage(
      'sideshift below_min: limit=24.12105892; http 400 below_min: Amount '
      'below the minimum deposit',
    );
    expect(low.limit, '24.12105892');
    expect(low.limitUnits, 2412105892);

    final full = CrossChainFailure.fromCoreMessage(
      'sideshift too_many_open_shifts: max_open=5; retry_after_s=540; http '
      '429 too_many_open_orders: Too many requests',
    );
    expect(full.maxOpen, 5);
    expect(full.retryAfter, const Duration(minutes: 9));
  });

  test('a limit in base units never passes the limit itself', () {
    int? units(CrossChainErrorCode code, String? limit) =>
        CrossChainFailure(code, limit: limit).limitUnits;
    const min = CrossChainErrorCode.belowMinimum;
    const max = CrossChainErrorCode.aboveMaximum;

    expect(units(min, '5'), 500000000);
    expect(units(min, '0.00006206'), 6206);
    // Past 8 decimals: a minimum up, a maximum down.
    expect(units(min, '0.000062061'), 6207);
    expect(units(max, '0.000062069'), 6206);
    expect(units(min, '0.000062060'), 6206);
    for (final unreadable in [null, '', '1e3', '-1', '.5', '9' * 30]) {
      expect(units(min, unreadable), isNull, reason: '$unreadable');
    }
  });
}
