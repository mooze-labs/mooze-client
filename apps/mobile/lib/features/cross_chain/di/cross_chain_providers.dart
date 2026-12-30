import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart' show moozeCoreProvider;
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';

import '../data/core_cross_chain_address_rules.dart';
import '../data/core_cross_chain_tracker.dart';
import '../data/repositories/core_cross_chain_repository.dart';
import '../data/repositories/core_sideshift_swap_repository.dart';
import '../domain/entities/cross_chain_failure.dart';
import '../domain/entities/cross_chain_network.dart';
import '../domain/entities/cross_chain_transfer.dart';
import '../domain/entities/sideshift_swap.dart';
import '../domain/repositories/cross_chain_repository.dart';
import 'cross_chain_dev_samples.dart';
import 'cross_chain_preview_data.dart';

// The three providers below run over mooze-core. Tests override them with
// the fakes in test/features/cross_chain/support/fake_cross_chain.dart.

/// Cross-chain operations of the current wallet. The fake ones of the
/// preview while the demo of the developer screen runs.
final crossChainRepositoryProvider = Provider<CrossChainRepository>((ref) {
  if (crossChainDemoOn(ref)) {
    return PreviewCrossChainRepository(ref.watch(crossChainDemoStoreProvider));
  }
  return CoreCrossChainRepository(
    core: ref.watch(moozeCoreProvider.future),
    walletId: ref.watch(walletIdProvider.future),
  );
});

/// Pure address and amount rules of the core.
final crossChainAddressRulesProvider = Provider<CrossChainAddressRules>(
  (ref) => const CoreCrossChainAddressRules(),
);

/// Long-lived tracker of unfinished transfers. Not auto-disposed: it
/// outlives the screens, like the peg tracker.
///
/// It starts empty and idle: the follow-up of the app restores the stored
/// transfers once the app is ready. The preview's tracker of the demo
/// transfers while the demo of the developer screen runs.
final crossChainTrackerProvider = FutureProvider<CrossChainTracker>((ref) {
  if (crossChainDemoOn(ref)) {
    final demo = PreviewCrossChainTracker(
      ref.watch(crossChainDemoStoreProvider),
    );
    ref.onDispose(demo.dispose);
    return demo;
  }
  final tracker = CoreCrossChainTracker(
    core: ref.watch(moozeCoreProvider.future),
    walletId: ref.watch(walletIdProvider.future),
  );
  ref.onDispose(tracker.dispose);
  return tracker;
});

/// Whether cross-chain transfers run on the network of the app: mainnet
/// only, because SideShift has no test network. Any network while the demo
/// of the developer screen runs: it never reaches SideShift.
final crossChainOnNetworkProvider = Provider<bool>(
  (ref) => crossChainDemoOn(ref) || !ref.watch(appNetworkProvider).isTest,
);

/// Wait before asking again after a failure that can pass (network,
/// timeout, an unavailable backend, a wallet that is still connecting).
const crossChainNetworksRetryDelay = Duration(minutes: 1);

/// True for a failure that can pass on its own. A refused location or
/// account, or a backend without SideShift, stays as it is for the session.
bool crossChainFailureIsTransient(CrossChainErrorCode code) => switch (code) {
  CrossChainErrorCode.network ||
  CrossChainErrorCode.timeout ||
  CrossChainErrorCode.unavailable ||
  CrossChainErrorCode.temporarilyUnavailable ||
  CrossChainErrorCode.pairUnavailable ||
  CrossChainErrorCode.creationInProgress ||
  CrossChainErrorCode.rateLimited ||
  CrossChainErrorCode.session ||
  CrossChainErrorCode.notConnected ||
  CrossChainErrorCode.unexpected => true,
  _ => false,
};

/// The routes the backend refused since the app opened
/// ([CrossChainErrorCode.pairNotAllowed]). Each route has a switch there and
/// no call lists them, so a refusal is how the app learns that one is off.
/// Kept in memory only: a route may be on again the next time.
final crossChainRefusedRoutesProvider =
    StateProvider<Set<CrossChainNetworkInfo>>((ref) => const {});

/// The swaps the backend refused since the app opened, as
/// [crossChainRefusedRoutesProvider].
final sideshiftRefusedPairsProvider = StateProvider<Set<SideshiftSwapPair>>(
  (ref) => const {},
);

/// Networks to offer, or an empty list where the feature is off: a test
/// network, a backend without SideShift, or a refused location. Screens and
/// entry points show the cross-chain options only when this is not empty.
///
/// A route the backend refused leaves the list, and nothing is asked
/// again for that.
final crossChainNetworksProvider = FutureProvider<List<CrossChainNetworkInfo>>((
  ref,
) async {
  final refused = ref.watch(crossChainRefusedRoutesProvider);
  final routes = await ref.watch(_supportedNetworksProvider.future);
  return [
    for (final route in routes)
      if (!refused.contains(route)) route,
  ];
});

/// The routes of the core where SideShift serves the user, else none.
///
/// A failure that can pass also gives an empty list, and asks again after
/// [crossChainNetworksRetryDelay]: a bad connection at start must not hide
/// the feature until the app restarts.
final _supportedNetworksProvider = FutureProvider<List<CrossChainNetworkInfo>>((
  ref,
) async {
  if (!ref.watch(crossChainOnNetworkProvider)) return const [];
  final repository = ref.watch(crossChainRepositoryProvider);
  List<CrossChainNetworkInfo> none(CrossChainFailure failure) {
    if (crossChainFailureIsTransient(failure.code)) {
      final retry = Timer(crossChainNetworksRetryDelay, ref.invalidateSelf);
      ref.onDispose(retry.cancel);
    }
    return const [];
  }

  final allowed = await repository.canCreateTransfers().run();
  final canCreate = allowed.match((failure) {
    none(failure);
    return false;
  }, (allowed) => allowed);
  if (!canCreate) return const [];
  final networks = await repository.networks().run();
  return networks.match(none, (networks) => networks);
});

/// Swaps between the wallet's chains through SideShift (BTC against USDt
/// or DePix).
final sideshiftSwapRepositoryProvider = Provider<SideshiftSwapRepository>(
  (ref) => CoreSideshiftSwapRepository(
    core: ref.watch(moozeCoreProvider.future),
    walletId: ref.watch(walletIdProvider.future),
    sideswapApiKey: Env.current.sideswapApiKey,
  ),
);

/// Live view of the wallet's swaps through SideShift, most recent first.
final sideshiftSwapsProvider = StreamProvider<List<SideshiftSwapTransfer>>((
  ref,
) async* {
  final tracker = await ref.watch(crossChainTrackerProvider.future);
  yield tracker.currentSwaps;
  yield* tracker.swaps;
});

/// The last known state of the swap [id], or null when unknown.
final sideshiftSwapProvider = Provider.family<SideshiftSwapTransfer?, String>(
  (ref, id) {
    final swaps = ref.watch(sideshiftSwapsProvider).valueOrNull ?? const [];
    return swaps.where((s) => s.id == id).firstOrNull;
  },
);

/// Live view of the wallet's transfers, most recent first.
final crossChainTransfersProvider = StreamProvider<List<CrossChainTransfer>>((
  ref,
) async* {
  final tracker = await ref.watch(crossChainTrackerProvider.future);
  yield tracker.current;
  yield* tracker.transfers;
});

/// The last known state of the transfer [id], or null when unknown. An
/// example of the developer screen comes from its list, without the tracker.
final crossChainTransferProvider = Provider.family<CrossChainTransfer?, String>(
  (ref, id) {
    if (isCrossChainDevSample(id)) {
      return ref
          .watch(crossChainDevSamplesProvider)
          .where((t) => t.id == id)
          .firstOrNull;
    }
    final transfers =
        ref.watch(crossChainTransfersProvider).valueOrNull ?? const [];
    return transfers.where((t) => t.id == id).firstOrNull;
  },
);
