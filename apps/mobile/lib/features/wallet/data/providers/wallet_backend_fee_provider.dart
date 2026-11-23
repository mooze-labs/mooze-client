import 'dart:async';

import 'package:mooze_mobile/domain/services/bitcoin_wallet_service.dart';

import '../../domain/interfaces/fee_provider.dart';
import '../../domain/models/bitcoin_fee_estimate.dart';

/// The fee rates of the wallet's own chain backend, through mooze-core: the
/// Electrum servers the wallet syncs with, or the user's own node.
///
/// The last source of the fee rates. It answers when the public fee APIs are
/// down or blocked, as long as the wallet still reaches its backend. It never
/// makes up a rate: with no answer it returns null.
class WalletBackendFeeProvider implements FeeProvider {
  /// [wallet] is called only when this source is asked, so the wallet
  /// service is not built while the public APIs answer.
  WalletBackendFeeProvider(this._wallet, {this.timeout = defaultTimeout});

  final BitcoinWalletService Function() _wallet;

  /// How long the backend may take. Electrum answers one target at a time.
  final Duration timeout;

  static const Duration defaultTimeout = Duration(seconds: 10);

  @override
  String get providerName => 'WalletBackend';

  @override
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() async {
    try {
      final rates = await _wallet().feeRates().timeout(timeout);
      return rates.fold(
        (_) => null,
        (r) => BitcoinFeeEstimate(
          lowFeeSatPerVByte: r.lowSatPerVByte,
          mediumFeeSatPerVByte: r.mediumSatPerVByte,
          fastFeeSatPerVByte: r.fastSatPerVByte,
          feeByBlockTarget: const {},
        ),
      );
    } on TimeoutException {
      return null;
    }
  }
}
