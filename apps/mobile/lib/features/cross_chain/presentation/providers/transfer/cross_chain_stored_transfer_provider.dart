import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_transfer.dart';

/// A transfer the tracker does not know yet, read from the store, for a
/// details screen opened before the tracker restored it. Null when the
/// wallet has no such transfer.
final crossChainStoredTransferProvider = FutureProvider.autoDispose
    .family<CrossChainTransfer?, String>((ref, id) async {
      final result = await ref
          .watch(crossChainRepositoryProvider)
          .get(id)
          .run();
      return result.getOrElse((failure) => throw failure);
    });
