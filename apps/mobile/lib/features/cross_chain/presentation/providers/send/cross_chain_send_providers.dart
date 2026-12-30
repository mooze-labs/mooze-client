import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart'
    show clockProvider, refreshWalletProvider;
import 'package:mooze_mobile/features/sync/domain/sync_strategy.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

import '../../../di/cross_chain_dev_samples.dart';
import '../../../di/cross_chain_preview_data.dart';
import '../../../di/cross_chain_providers.dart';
import '../../controllers/send/cross_chain_send_controller.dart';

const _tag = 'CrossChainSend';

/// USDT the wallet holds on Liquid, in base units, or null while unknown.
/// The preview's 1,000 USDT while the demo of the developer screen runs.
final crossChainUsdtBalanceProvider = FutureProvider.autoDispose<int?>((
  ref,
) async {
  if (crossChainDemoOn(ref)) return previewUsdtBalanceUnits;
  final balance = await ref.watch(balanceProvider(Asset.usdt).future);
  return balance.toNullable()?.toInt();
});

/// Runs after a deposit left the wallet: the same light sync as the wallet
/// send flow, so the balance and the history show it. A failure here is
/// never a failure of the send.
final crossChainAfterFundingProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    try {
      final refresh = await ref.read(refreshWalletProvider.future);
      await refresh(strategy: SyncStrategy.light);
    } catch (e, st) {
      // The periodic sync shows the deposit anyway.
      AppLoggerService().caught(
        _tag,
        'wallet sync after the deposit failed',
        e,
        stackTrace: st,
      );
    }
  },
);

/// State of one send flow.
///
/// Auto-disposed: the form, the review and the result watch it while the
/// flow is open, and a new flow starts clean. The review keeps the screen
/// from closing while a send runs, so the flow outlives its answer.
///
/// The networks come from [crossChainNetworksProvider], which the form
/// waits for before it reads this provider.
final crossChainSendControllerProvider =
    StateNotifierProvider.autoDispose<
      CrossChainSendController,
      CrossChainSendState
    >((ref) {
      // Read once: a rebuild of a dependency must not drop a flow in
      // progress. The tracker is long-lived; its future is taken now, so
      // the transfer reaches it even if the flow is gone by then.
      final tracker = ref.read(crossChainTrackerProvider.future)
        // A tracker that fails to start reports through `onTransfer`, not
        // as an unhandled error.
        ..ignore();
      final analytics = ref.read(analyticsProvider);
      final refusedRoutes = ref.read(crossChainRefusedRoutesProvider.notifier);
      final controller = CrossChainSendController(
        repository: ref.read(crossChainRepositoryProvider),
        rules: ref.read(crossChainAddressRulesProvider),
        networks: ref.read(crossChainNetworksProvider).valueOrNull ?? const [],
        now: ref.read(clockProvider).now,
        track: analytics.track,
        onTransfer: (transfer) {
          tracker.then((t) => t.upsert(transfer)).catchError((
            Object e,
            StackTrace st,
          ) {
            // The tracker restores the transfer from the core later.
            AppLoggerService().caught(
              _tag,
              'transfer not added to the tracker',
              e,
              stackTrace: st,
            );
          });
        },
        onFunded: ref.read(crossChainAfterFundingProvider),
        onRouteRefused: (route) =>
            refusedRoutes.update((routes) => {...routes, route}),
      );
      // The form checks the amount against the balance as the wallet
      // syncs.
      ref.listen<AsyncValue<int?>>(
        crossChainUsdtBalanceProvider,
        (_, next) => controller.setBalance(next.valueOrNull),
        fireImmediately: true,
      );
      return controller;
    });
