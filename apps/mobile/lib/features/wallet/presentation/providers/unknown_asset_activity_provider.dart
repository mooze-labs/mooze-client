import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/features/wallet/data/mappers/v2_transaction_mapper.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/unknown_asset_activity.dart';

/// Transfers of Liquid assets Mooze does not know, newest first.
///
/// They come from the same transactions as the history, which keeps them
/// out of its money rows (see `legacyTransactionFromV2`).
final unknownAssetActivityProvider = StreamProvider<List<UnknownAssetActivity>>(
  (ref) async* {
    final repo = await ref.watch(walletRepositoryProvider.future);
    yield* repo.watchTransactions().map(
      (txs) =>
          txs.map(unknownAssetActivityFromV2).nonNulls.toList()
            ..sort((a, b) => b.timestamp.compareTo(a.timestamp)),
    );
  },
);
