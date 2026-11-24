import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/features/sync/domain/sync_freshness.dart';
import 'package:mooze_mobile/features/sync/domain/sync_state.dart';

/// How current the balances on screen are.
///
/// The balances themselves stay on screen whatever this says: the cached
/// snapshot is shown until a sync replaces it. This only tells the user
/// how old it is. A failed boot is [SyncFreshness.bootFailed]; while the
/// wallet opens, [SyncFreshness.pending].
///
/// It moves on by itself as the data ages, at each whole minute of the
/// oldest sync, while a screen watches it.
final balanceFreshnessProvider = Provider.autoDispose<SyncFreshness>((ref) {
  final phase = ref.watch(appStateProvider.select((s) => s.valueOrNull?.phase));
  if (phase == AppPhase.error) return SyncFreshness.bootFailed;
  if (phase != AppPhase.ready) return SyncFreshness.pending;
  final sync = ref.watch(syncStateProvider).valueOrNull;
  if (sync == null) return SyncFreshness.pending;

  final now = ref.watch(clockProvider).now();
  final wait = SyncFreshness.untilNextChange(sync, now);
  if (wait != null) {
    final timer = Timer(wait, ref.invalidateSelf);
    ref.onDispose(timer.cancel);
  }
  return SyncFreshness.of(sync, now);
});

/// Whether the wallet screens show the loading part of their status island,
/// the "Sync" pill: while the wallet opens for the first time, and while a
/// sync runs. A failed boot ends it. A retry of the boot, by the supervisor
/// or by "Tentar de novo", shows it again until it ends: the pill is the
/// only progress of a retry, as of the first boot. The app has no other
/// loading bar.
final walletLoadingProvider = Provider.autoDispose<bool>((ref) {
  final app = ref.watch(appStateProvider).valueOrNull;
  final syncing = ref.watch(
    syncStateProvider.select((s) => s.valueOrNull?.phase == SyncPhase.running),
  );
  return syncing || isOpeningWallet(app);
});

/// Whether [app] is a wallet on its way to its first open. A failed boot
/// is not: nothing is loading until it is tried again.
bool isOpeningWallet(AppState? app) {
  if (app == null) return true;
  if (app.readyAt != null) return false;
  return app.phase != AppPhase.error;
}
