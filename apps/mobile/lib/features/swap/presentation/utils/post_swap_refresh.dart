import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/features/sync/domain/sync_strategy.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/refresh_wallet.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

/// Stagger times for the post-swap refresh sequence. The first tick
/// catches the swap row the chain backends have *already* observed
/// (typical case for Breez SDK, which surfaces the new payment
/// synchronously). The second tick catches BDK/LWK reconciliations
/// that need a fresh Esplora poll. The third tick catches the on-
/// chain confirmation when it lands a block or two later for fast
/// fees.
///
/// All ticks share the single-flight mutex inside `SyncOrchestrator`,
/// so an in-flight refresh swallows the next request rather than
/// piling up.
const _refreshSchedule = <Duration>[
  Duration.zero,
  Duration(seconds: 3),
  Duration(seconds: 15),
];

/// The wallet updates that follow a swap: an optimistic balance first, then
/// a staggered refresh.
///
/// They run on this provider's own ref, which lives as long as the app, so
/// they finish even when the screen that started them is gone.
final postSwapEffectsProvider = Provider<PostSwapEffects>(PostSwapEffects.new);

class PostSwapEffects {
  PostSwapEffects(this._ref);

  final Ref _ref;

  /// Apply known asset deltas to the cached service balances so the
  /// home screen reflects the swap immediately, then invalidate the
  /// balance providers so the UI re-pulls the freshly-mutated cache.
  ///
  /// Why this is separate from [refresh]: SideSwap broadcasts the tx via
  /// its own server, so LWK does not reflect the new state until its
  /// electrum endpoint indexes the mempool tx, which can take 5–30 s in
  /// practice. Until then, every `sync()` returns `changed=0` and the UI
  /// shows the pre-swap balance.
  ///
  /// The fix: directly mutate the LWK service's cached `_lastBalance`
  /// with the known swap deltas (-send, +receive). The next successful
  /// sync overwrites the cache with the real values, so the optimistic
  /// update is *transparently* corrected if the swap details we computed
  /// turn out to be off (e.g. server fee differs from what the UI showed).
  ///
  /// Best-effort: any failure here is logged and swallowed — [refresh]
  /// still runs as the fallback.
  void applyOptimisticBalance({
    required String sendAssetId,
    required int sendAmountSat,
    required String receiveAssetId,
    required int receiveAmountSat,
  }) {
    if (sendAmountSat <= 0 && receiveAmountSat <= 0) return;
    // LWK resolves every Liquid asset on the home screen (see
    // `Asset.<x>.resolutionChains == [liquid]`), so its cache is the one
    // users see.
    // Accumulate per-asset deltas so a (nonsensical but defensible)
    // same-asset swap doesn't clobber itself on the second key write.
    final deltas = <String, int>{};
    deltas.update(
      sendAssetId,
      (prev) => prev - sendAmountSat,
      ifAbsent: () => -sendAmountSat,
    );
    deltas.update(
      receiveAssetId,
      (prev) => prev + receiveAmountSat,
      ifAbsent: () => receiveAmountSat,
    );

    Future<void>.microtask(() async {
      try {
        final liquid = _ref.read(liquidWalletServiceProvider);
        await liquid.applyOptimisticBalanceDelta(deltas: deltas);
        // Nudge the home screen to re-read the freshly-mutated cache.
        // `allBalancesProvider` is the unified read used by the home
        // balance widget; invalidating it re-runs the fan-out and
        // surfaces our optimistic numbers in the same frame.
        _ref.invalidate(allBalancesProvider);
      } catch (e, st) {
        // The next sync shows the real balances.
        AppLoggerService().caught(
          'PostSwapRefresh',
          'optimistic balance update failed',
          e,
          stackTrace: st,
        );
      }
    });
  }

  /// Fire-and-forget staggered wallet refresh used by every swap
  /// completion path (peg-in, peg-out, single-tx Liquid asset swap).
  ///
  /// Strategy is always [SyncStrategy.light] — the orchestrator
  /// already does the heavy chain rescan on its own ticker; we just
  /// want to nudge it to run *now* and again shortly after.
  void refresh() {
    Future<void>.microtask(() async {
      final RefreshWalletUseCase useCase;
      try {
        useCase = await _ref.read(refreshWalletProvider.future);
      } catch (e, st) {
        // The periodic sync runs anyway.
        AppLoggerService().caught(
          'PostSwapRefresh',
          'refresh use case unavailable',
          e,
          stackTrace: st,
        );
        return;
      }

      for (final delay in _refreshSchedule) {
        if (delay > Duration.zero) await Future.delayed(delay);
        try {
          await useCase(strategy: SyncStrategy.light);
        } catch (e, st) {
          // Continue to the next tick anyway — a transient failure on
          // one refresh shouldn't cancel the whole sequence.
          AppLoggerService().caught(
            'PostSwapRefresh',
            'refresh tick +${delay.inSeconds}s failed',
            e,
            stackTrace: st,
          );
        }
      }
    });
  }
}
