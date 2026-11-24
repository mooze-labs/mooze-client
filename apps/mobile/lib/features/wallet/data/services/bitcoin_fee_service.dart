import 'package:flutter/foundation.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import '../../domain/interfaces/fee_provider.dart';
import '../../domain/models/bitcoin_fee_estimate.dart';
import '../providers/blockstream_fee_provider.dart';
import '../providers/bitgo_fee_provider.dart';

/// The Bitcoin fee rates of the first of its sources that answers.
///
/// There is no default rate: when every source fails, the answer is null,
/// and a Bitcoin send waits for a rate rather than go out at one the
/// network never quoted.
class BitcoinFeeService {
  final List<FeeProvider> _providers;

  BitcoinFeeService({List<FeeProvider>? providers})
    : _providers = providers ?? [BlockstreamFeeProvider(), BitgoFeeProvider()];

  /// The rates of the first source that answers, or null when all fail.
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() async {
    for (int i = 0; i < _providers.length; i++) {
      final provider = _providers[i];

      try {
        final estimate = await provider.fetchFeeEstimate();

        if (estimate != null) {
          return estimate;
        }

        if (i < _providers.length - 1 && kDebugMode) {
          debugPrint('[BitcoinFeeService] Trying next provider...');
        }
      } catch (e, st) {
        // The next source is asked; with none, the answer is null.
        AppLoggerService().caught(
          'BitcoinFeeService',
          'fee source ${provider.providerName} failed',
          e,
          stackTrace: st,
        );
      }
    }

    if (kDebugMode) {
      debugPrint('[BitcoinFeeService] All providers failed, returning null');
    }

    return null;
  }
}
