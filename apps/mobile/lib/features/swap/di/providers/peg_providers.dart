import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/features/wallet/di/providers/swap_audit_repository_provider.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';

import '../../data/repositories/core_peg_orchestrator.dart';
import '../../data/repositories/core_peg_tracker.dart';
import '../../domain/entities/peg.dart';
import '../../domain/usecases/peg_orchestrator.dart';
import '../../domain/usecases/peg_tracker.dart';
import 'swap_repository_provider.dart';

/// Whether pegs run on the network of the app: on mainnet only. SideSwap
/// runs no pegs on its testnet (a peg-in fails, a peg-out is "disabled on
/// testnet"), and no SideSwap at all on regtest. The swap screen says so
/// and asks SideSwap nothing.
final pegsAvailableProvider = Provider<bool>(
  (ref) => !ref.watch(appNetworkProvider).isTest,
);

/// Drives a peg from quote through funding, scoped to the active wallet.
final pegOrchestratorProvider = Provider<PegOrchestrator>((ref) {
  return CorePegOrchestrator(
    session: ref.watch(coreSideswapSessionProvider),
    walletId: ref.watch(walletIdProvider.future),
    audit: ref.read(swapAuditRepositoryProvider),
  );
});

final pegLimitsProvider = FutureProvider<PegServerLimits?>((ref) async {
  final result = await ref.watch(pegOrchestratorProvider).limits().run();
  return result.toNullable();
});

/// Long-lived status poller. Not auto-disposed, so it survives the swap
/// screen being disposed.
///
/// It starts empty: `pegFollowUpProvider` restores the stored pegs once the
/// app is ready, and again when it fails.
final pegTrackerProvider = FutureProvider<PegTracker>((ref) async {
  final tracker = CorePegTracker(
    session: ref.watch(coreSideswapSessionProvider),
    walletId: ref.watch(walletIdProvider.future),
  );
  ref.onDispose(tracker.dispose);
  return tracker;
});

/// Live view of in-flight pegs for the UI.
final activePegsProvider = StreamProvider<List<TrackedPeg>>((ref) async* {
  final tracker = await ref.watch(pegTrackerProvider.future);
  yield tracker.current;
  yield* tracker.pegs;
});

/// What the tracker last learned of the peg of [orderId], or null while it
/// does not follow it.
final trackedPegProvider = Provider.family<TrackedPeg?, String>((ref, orderId) {
  final pegs = ref.watch(activePegsProvider).valueOrNull ?? const [];
  return pegs.where((p) => p.orderId == orderId).firstOrNull;
});
