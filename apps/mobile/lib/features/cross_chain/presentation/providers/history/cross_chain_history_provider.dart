import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;

import '../../../di/cross_chain_dev_samples.dart';
import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_transfer.dart';

/// How long a finished transfer stays in the lists.
const crossChainFinishedRowWindow = Duration(days: 7);

/// The cross-chain transfers the transaction lists show above their rows,
/// most recent first: every unfinished one, and the ones that finished in
/// the last [crossChainFinishedRowWindow].
///
/// No tracked transfer where the feature is off, so no tracker starts there,
/// and none while the tracker cannot be read. The examples of the developer
/// screen show on any network: they never reach the core.
final crossChainHistoryProvider = Provider<List<CrossChainTransfer>>((ref) {
  final samples = crossChainDevSamplesEnabled
      ? ref.watch(crossChainDevSamplesProvider)
      : const <CrossChainTransfer>[];
  final tracked = ref.watch(crossChainOnNetworkProvider)
      ? ref.watch(crossChainTransfersProvider).valueOrNull
      : null;
  final transfers = withCrossChainDevSamples(samples, tracked ?? const []);
  if (transfers.isEmpty) return const [];
  final since = ref
      .read(clockProvider)
      .now()
      .subtract(crossChainFinishedRowWindow);
  return [
    for (final transfer in transfers)
      if (!transfer.phase.isTerminal || transfer.updatedAt.isAfter(since))
        transfer,
  ];
});

/// The rows of a short preview, such as the home list: every unfinished
/// transfer, then the finished ones while the preview has room for them
/// within [limit]. The order of [rows] stays.
List<CrossChainTransfer> crossChainPreviewRows(
  List<CrossChainTransfer> rows,
  int limit,
) {
  var room = limit - rows.where((t) => !t.phase.isTerminal).length;
  return [
    for (final transfer in rows)
      if (!transfer.phase.isTerminal || room-- > 0) transfer,
  ];
}
