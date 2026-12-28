import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_transfer.dart';
import '../../../domain/entities/sideshift_swap.dart';
import 'cross_chain_history_provider.dart';

/// The swaps through SideShift the transaction lists show above their rows,
/// most recent first: every unfinished one, and the ones that finished in
/// the last [crossChainFinishedRowWindow], as the sends.
///
/// None off mainnet, so no tracker starts there, and none while the tracker
/// cannot be read.
final sideshiftSwapHistoryProvider = Provider<List<SideshiftSwapTransfer>>((
  ref,
) {
  if (!ref.watch(crossChainOnNetworkProvider)) return const [];
  final swaps = ref.watch(sideshiftSwapsProvider).valueOrNull ?? const [];
  if (swaps.isEmpty) return const [];
  final since = ref
      .read(clockProvider)
      .now()
      .subtract(crossChainFinishedRowWindow);
  return [
    for (final swap in swaps)
      if (!swap.phase.isTerminal || swap.updatedAt.isAfter(since)) swap,
  ];
});

/// The rows of a short preview, such as the home list, with the sends and
/// the swaps together: every unfinished one, then the finished ones, most
/// recent first, while the preview has room for them within [limit]. The
/// order of each list stays.
///
/// Without swaps, the sends are the ones of [crossChainPreviewRows].
({List<CrossChainTransfer> transfers, List<SideshiftSwapTransfer> swaps})
crossChainPreviewWithSwaps({
  required List<CrossChainTransfer> transfers,
  required List<SideshiftSwapTransfer> swaps,
  required int limit,
}) {
  final finishedTransfers = [
    for (final transfer in transfers)
      if (transfer.phase.isTerminal) transfer,
  ];
  final finishedSwaps = [
    for (final swap in swaps)
      if (swap.phase.isTerminal) swap,
  ];
  var room =
      limit -
      (transfers.length - finishedTransfers.length) -
      (swaps.length - finishedSwaps.length);
  // Both lists are most recent first: the finished rows that fit are the
  // newest of the two, merged.
  final keptTransfers = Set<CrossChainTransfer>.identity();
  final keptSwaps = Set<SideshiftSwapTransfer>.identity();
  var t = 0;
  var s = 0;
  while (room > 0 &&
      (t < finishedTransfers.length || s < finishedSwaps.length)) {
    final takeTransfer =
        s >= finishedSwaps.length ||
        (t < finishedTransfers.length &&
            !finishedSwaps[s].createdAt.isAfter(
              finishedTransfers[t].createdAt,
            ));
    if (takeTransfer) {
      keptTransfers.add(finishedTransfers[t++]);
    } else {
      keptSwaps.add(finishedSwaps[s++]);
    }
    room--;
  }
  return (
    transfers: [
      for (final transfer in transfers)
        if (!transfer.phase.isTerminal || keptTransfers.contains(transfer))
          transfer,
    ],
    swaps: [
      for (final swap in swaps)
        if (!swap.phase.isTerminal || keptSwaps.contains(swap)) swap,
    ],
  );
}
