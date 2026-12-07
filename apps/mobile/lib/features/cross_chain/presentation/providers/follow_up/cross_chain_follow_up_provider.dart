import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_failure.dart';

/// The wait before a failed restore of the stored transfers is tried
/// again. Each failure in a row doubles it, up to
/// [crossChainRestoreMaxRetryDelay].
const crossChainRestoreRetryDelay = Duration(seconds: 5);

/// The longest wait between two tries to restore the stored transfers.
const crossChainRestoreMaxRetryDelay = Duration(minutes: 5);

const _tag = 'CrossChainTracker';

/// The wait after [failures] failed restores in a row.
Duration _retryDelayAfter(int failures) {
  final delay = crossChainRestoreRetryDelay * (1 << math.min(failures - 1, 10));
  return delay > crossChainRestoreMaxRetryDelay
      ? crossChainRestoreMaxRetryDelay
      : delay;
}

/// Follows the cross-chain transfers of the wallet from the moment the app
/// is ready, as `pegFollowUpProvider` follows the pegs.
///
/// The core forgets the transfers it tracks when the app stops, and its
/// timers do not run in the background. Once the wallet is open, for each
/// new tracker, and again each time the app comes back from the
/// background, this restores the stored transfers, so the tracker polls the
/// unfinished ones again. A failed restore is logged with its code only and
/// tried again after a growing wait. The app keeps it alive from its root.
final crossChainFollowUpProvider = Provider<void>((ref) {
  final ready = ref.watch(
    appStateProvider.select((s) => s.valueOrNull?.phase == AppPhase.ready),
  );
  if (!ready) return;
  // No tracker where the feature is off: SideShift runs on mainnet only.
  if (!ref.watch(crossChainOnNetworkProvider)) return;
  final tracker = ref.watch(crossChainTrackerProvider).valueOrNull;
  if (tracker == null) return;

  final log = AppLoggerService();
  var disposed = false;
  var failures = 0;
  var restoring = false;
  Timer? retry;

  Future<void> restore() async {
    if (disposed || restoring) return;
    retry?.cancel();
    retry = null;
    restoring = true;
    try {
      await tracker.restore();
      failures = 0;
    } catch (e) {
      if (disposed) return;
      failures++;
      final delay = _retryDelayAfter(failures);
      // The code of the failure only: the core's text can hold an address.
      final reason = e is CrossChainFailure ? e.code.name : '${e.runtimeType}';
      log.warning(
        _tag,
        'Restoring the stored transfers failed ($reason, $failures in a '
        'row); trying again in ${delay.inSeconds} s',
      );
      retry = Timer(delay, () => unawaited(restore()));
    } finally {
      restoring = false;
    }
  }

  // Back from the background, the tracker's timers may have been held for
  // a long time: restore at once. A system prompt that leaves the app only
  // inactive for a moment (Face ID) is no trip to the background.
  var inBackground = false;
  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      switch (state) {
        case AppLifecycleState.hidden || AppLifecycleState.paused:
          inBackground = true;
        case AppLifecycleState.resumed when inBackground:
          inBackground = false;
          failures = 0;
          unawaited(restore());
        case _:
          break;
      }
    },
  );

  unawaited(restore());
  ref.onDispose(() {
    disposed = true;
    retry?.cancel();
    lifecycle.dispose();
  });
});
