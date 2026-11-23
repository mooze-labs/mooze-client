import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';

import '../../di/providers/peg_providers.dart';

/// The wait before a failed restore of the stored pegs is tried again.
/// Each failure in a row doubles it, up to [pegRestoreMaxRetryDelay].
const pegRestoreRetryDelay = Duration(seconds: 5);

/// The longest wait between two tries to restore the stored pegs.
const pegRestoreMaxRetryDelay = Duration(minutes: 5);

const _tag = 'PegTracker';

/// The wait after [failures] failed restores in a row.
Duration _retryDelayAfter(int failures) {
  final delay = pegRestoreRetryDelay * (1 << math.min(failures - 1, 10));
  return delay > pegRestoreMaxRetryDelay ? pegRestoreMaxRetryDelay : delay;
}

/// Follows the pegs of the wallet from the moment the app is ready.
///
/// The core forgets the pegs it tracks when the app stops. Once the wallet
/// is open, and again for each new tracker, this restores the stored pegs,
/// so that the tracker polls them again. A failed restore is logged and
/// tried again after a growing wait.
///
/// At each update of the tracker, the home rows of the funded pegs are
/// settled against the stored orders (`PendingSwapsNotifier.settlePegs`):
/// a completed peg leaves the list, and a peg SideSwap ended without paying
/// it out stays as a row that needs the user's attention.
final pegFollowUpProvider = Provider<void>((ref) {
  final ready = ref.watch(
    appStateProvider.select((s) => s.valueOrNull?.phase == AppPhase.ready),
  );
  if (!ready) return;
  final tracker = ref.watch(pegTrackerProvider).valueOrNull;
  if (tracker == null) return;

  final log = AppLoggerService();
  var disposed = false;
  var failures = 0;
  Timer? retry;

  Future<void> settle() async {
    if (disposed) return;
    final stored = await ref.read(pegOrchestratorProvider).storedPegs().run();
    if (disposed) return;
    stored.match((_) {}, ref.read(pendingSwapsProvider.notifier).settlePegs);
  }

  Future<void> restore() async {
    try {
      await tracker.restore();
    } catch (e) {
      if (disposed) return;
      failures++;
      final delay = _retryDelayAfter(failures);
      log.warning(
        _tag,
        'Restoring the stored pegs failed ($failures in a row); '
        'trying again in ${delay.inSeconds} s',
        error: e,
      );
      retry = Timer(delay, () => unawaited(restore()));
    }
  }

  // Before the restore, which publishes what it restored.
  final updates = tracker.pegs.listen((_) => unawaited(settle()));
  unawaited(restore());
  ref.onDispose(() {
    disposed = true;
    retry?.cancel();
    updates.cancel();
  });
});
