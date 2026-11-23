import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/features/wallet/data/providers/bitgo_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/data/providers/blockstream_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/data/providers/wallet_backend_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/data/services/bitcoin_fee_service.dart';
import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';

/// The Bitcoin fee rates, from the first source that answers: Blockstream,
/// BitGo, then the wallet's own chain backend.
final bitcoinFeeServiceProvider = Provider<BitcoinFeeService>((ref) {
  return BitcoinFeeService(
    providers: [
      BlockstreamFeeProvider(),
      BitgoFeeProvider(),
      WalletBackendFeeProvider(() => ref.read(bitcoinWalletServiceProvider)),
    ],
  );
});

final bitcoinFeeEstimateProvider =
    FutureProvider.autoDispose<BitcoinFeeEstimate?>((ref) async {
      final service = ref.watch(bitcoinFeeServiceProvider);
      return await service.fetchFeeEstimate();
    });
