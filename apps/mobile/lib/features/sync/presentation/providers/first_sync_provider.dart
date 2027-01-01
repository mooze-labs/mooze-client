import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/di/v2_providers.dart';
import '../../../../domain/entities/chain.dart';
import '../../../../domain/entities/sync_progress.dart';
import '../../domain/sync_state.dart';

/// Time between two looks at the progress of a first sync.
const Duration firstSyncLook = Duration(milliseconds: 500);

/// How far the first sync of the Liquid wallet is, or null while none runs.
/// It looks at it only while a screen watches.
final liquidFirstSyncProvider = StreamProvider.autoDispose<SyncProgress?>((
  ref,
) async* {
  final liquid = ref.watch(liquidWalletServiceProvider);
  yield liquid.firstSync;
  yield* Stream.periodic(firstSyncLook, (_) => liquid.firstSync).distinct();
});

/// [liquidFirstSyncProvider] for the home: it looks only while that sync may
/// run, which is not for most of the time the home is on screen.
final liquidImportProvider = Provider.autoDispose<SyncProgress?>((ref) {
  final mayRun = ref.watch(
    syncStateProvider.select((s) {
      final state = s.valueOrNull;
      if (state == null) return false;
      return state.importingChains.contains(ChainId.liquid) ||
          state.phase == SyncPhase.running &&
              !state.firstSyncedChains.contains(ChainId.liquid);
    }),
  );
  if (!mayRun) return null;
  return ref.watch(liquidFirstSyncProvider).valueOrNull;
});
