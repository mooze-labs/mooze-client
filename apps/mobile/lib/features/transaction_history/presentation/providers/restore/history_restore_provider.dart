import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart'
    show CoreError, HistoryRestoreDto;
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/follow_up/cross_chain_follow_up_provider.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_receive_providers.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/providers/pix_history_state_notifier.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';

/// The wait before a restore that failed in the storage is tried again.
/// Each failure in a row doubles it, up to [historyRestoreMaxRetryDelay].
const historyRestoreRetryDelay = Duration(seconds: 30);

/// The longest wait between two tries after a storage failure.
const historyRestoreMaxRetryDelay = Duration(hours: 1);

const _tag = 'HistoryRestore';

/// Brings back the Pix deposits and the cross-chain transfers of the wallet
/// after a reinstall, or on a new device with the same seed.
///
/// The core decides everything: it asks the backend only for a device that
/// had no record, page by page, and says when to call again. This calls it
/// once the wallet is open, at the time it says, and when the app comes
/// back from the background, until it is done. What came back shows at
/// once, and what still moves is followed. The app keeps it alive from its
/// root.
final historyRestoreProvider = Provider<void>((ref) {
  final ready = ref.watch(
    appStateProvider.select((s) => s.valueOrNull?.phase == AppPhase.ready),
  );
  if (!ready) return;
  final core = ref.watch(moozeCoreProvider).valueOrNull;
  final walletId = ref.watch(walletIdProvider).valueOrNull;
  if (core == null || walletId == null) return;

  final log = AppLoggerService();
  var disposed = false;
  var running = false;
  var done = false;
  var failures = 0;
  Timer? next;

  void show(HistoryRestoreDto restored) {
    if (restored.deposits > 0) {
      ref.invalidate(pixHistoryNotifierProvider);
      ref.invalidate(pixDepositHistoryProvider);
      unawaited(ref.read(pixRepositoryProvider).resumePolling());
    }
    // It reads the stored transfers again, with its own retries.
    if (restored.transfers > 0) ref.invalidate(crossChainFollowUpProvider);
  }

  Future<void> restore() async {
    if (disposed || running || done) return;
    next?.cancel();
    next = null;
    running = true;
    Duration? wait;
    try {
      final restored = await core.historyRestore(walletId: walletId);
      if (disposed) return;
      failures = 0;
      done = restored.done;
      if (restored.retryAtMs case final at?) {
        final now = ref.read(clockProvider).now().millisecondsSinceEpoch;
        wait = Duration(milliseconds: math.max(at.toInt() - now, 1000));
      }
      // Counts and a code only: an id would point to a payment.
      if (restored.deposits > 0 || restored.transfers > 0) {
        log.info(
          _tag,
          'Restored ${restored.deposits} deposits and '
          '${restored.transfers} transfers',
        );
      }
      if (restored.stopped case final code?) {
        log.info(
          _tag,
          'The restore stopped ($code)'
          '${wait == null ? '' : '; going on in ${wait.inSeconds} s'}',
        );
      }
      show(restored);
    } catch (e) {
      if (disposed) return;
      failures++;
      final delay = historyRestoreRetryDelay * (1 << math.min(failures - 1, 7));
      wait = delay > historyRestoreMaxRetryDelay
          ? historyRestoreMaxRetryDelay
          : delay;
      final reason = e is CoreError ? e.kind.name : '${e.runtimeType}';
      log.warning(
        _tag,
        'The restore failed ($reason, $failures in a row); trying again in '
        '${wait.inSeconds} s',
      );
    } finally {
      running = false;
    }
    if (wait != null) next = Timer(wait, () => unawaited(restore()));
  }

  // The timers do not run in the background. The core asks nothing when it
  // is too soon.
  var inBackground = false;
  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      switch (state) {
        case AppLifecycleState.hidden || AppLifecycleState.paused:
          inBackground = true;
        case AppLifecycleState.resumed when inBackground:
          inBackground = false;
          unawaited(restore());
        case _:
          break;
      }
    },
  );

  unawaited(restore());
  ref.onDispose(() {
    disposed = true;
    next?.cancel();
    lifecycle.dispose();
  });
});
