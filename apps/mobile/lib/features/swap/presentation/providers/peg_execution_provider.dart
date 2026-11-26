import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/product_flows.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

import '../../di/providers/peg_providers.dart';
import '../../domain/entities/peg.dart';
import '../../domain/entities/peg_error.dart';
import '../../domain/usecases/peg_orchestrator.dart';
import '../../domain/usecases/peg_tracker.dart';
import '../utils/post_swap_refresh.dart';

/// The peg the user confirmed, as its quote priced it.
class PegTerms {
  const PegTerms({
    required this.direction,
    required this.amountSat,
    required this.estimatedReceiveSat,
    this.feeRateSatPerVByte,
    this.drain = false,
    this.externalPayoutAddress,
  });

  final PegDirection direction;
  final BigInt amountSat;
  final BigInt estimatedReceiveSat;
  final int? feeRateSatPerVByte;
  final bool drain;
  final String? externalPayoutAddress;

  Asset get fromAsset => direction.isPegIn ? Asset.btc : Asset.lbtc;
  Asset get toAsset => direction.isPegIn ? Asset.lbtc : Asset.btc;
}

/// How often the unknown peg rows are checked against the core.
const unknownPegCheckInterval = Duration(seconds: 30);

const _pegTag = 'PegExecution';

/// Whether a peg is being funded now.
///
/// The peg runs here to its end, apart from its sheet and its screen: the
/// row in the home list, the tracker and the balances are updated whether
/// or not a screen is still there to show the outcome.
final pegExecutionProvider = NotifierProvider<PegExecutionNotifier, bool>(
  PegExecutionNotifier.new,
);

class PegExecutionNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  /// Funds the peg of [terms] once. A second call while one runs is
  /// refused.
  Future<Either<PegError, PegExecution>> run(
    PegOrchestrator orchestrator,
    PegTerms terms,
  ) async {
    if (state) {
      return const Left(PegWalletBusy('another peg is running'));
    }
    state = true;
    try {
      final pendingSwaps = ref.read(pendingSwapsProvider.notifier);
      // Optimistic row so the home list answers "where did my money go"
      // the instant the user confirms.
      final localId = pendingSwaps.start(
        fromAsset: terms.fromAsset,
        toAsset: terms.toAsset,
        sentAmount: terms.amountSat,
        estimatedReceivedAmount: terms.estimatedReceiveSat,
        destination: terms.externalPayoutAddress,
      );
      pendingSwaps.markBroadcasting(localId);
      final result = await _execute(orchestrator, terms);
      await _record(localId, terms, result);
      return result;
    } finally {
      state = false;
    }
  }

  Future<Either<PegError, PegExecution>> _execute(
    PegOrchestrator orchestrator,
    PegTerms terms,
  ) async {
    final analytics = ref.read(analyticsProvider);
    final properties = <String, Object>{
      'swap_type': terms.direction.isPegIn ? 'peg_in' : 'peg_out',
    };
    try {
      return await trackOperation(
        track: analytics.track,
        started: AnalyticsEvent('swap_started', properties),
        failed: AnalyticsEvent('swap_failed', properties),
        // An unknown outcome is reported as `swap_failed` (see
        // docs/analytics.md).
        outcome: (value) => AnalyticsEvent(
          value.match((_) => false, (e) => !e.outcomeUnknown)
              ? 'swap_submission_succeeded'
              : 'swap_failed',
          properties,
        ),
        run: () => orchestrator
            .execute(
              direction: terms.direction,
              amountSat: terms.amountSat,
              feeRateSatPerVByte: terms.feeRateSatPerVByte,
              drain: terms.drain,
              externalPayoutAddress: terms.externalPayoutAddress,
            )
            .run(),
      );
    } catch (e) {
      // The orchestrator turns failures into values: a throw may come
      // after the funding went out.
      return Left(PegUnknownOutcome(stage: 'execute', detail: '$e'));
    }
  }

  Future<void> _record(
    String localId,
    PegTerms terms,
    Either<PegError, PegExecution> result,
  ) async {
    final pendingSwaps = ref.read(pendingSwapsProvider.notifier);
    switch (result) {
      case Left(value: final PegUnknownOutcome error):
        pendingSwaps.markUnknown(localId, pegOrderId: error.orderId);
        _followUnknown();
      case Left(value: final error):
        // For support and the logs: the row shows its own copy.
        pendingSwaps.markFailed(localId, error: error.toString());
      case Right(value: final execution):
        if (execution.outcomeUnknown) {
          pendingSwaps.markUnknown(
            localId,
            pegOrderId: execution.order.orderId,
            fundingTxId: execution.fundingTxId,
          );
          _followUnknown();
        } else {
          pendingSwaps.markBroadcasted(
            localId,
            breezTxId: execution.fundingTxId,
            pegOrderId: execution.order.orderId,
          );
        }
        await _track(terms, execution);
        ref.read(postSwapEffectsProvider).refresh();
    }
  }

  Future<void> _track(PegTerms terms, PegExecution execution) async {
    try {
      final tracker = await ref.read(pegTrackerProvider.future);
      tracker.track(
        TrackedPeg(
          orderId: execution.order.orderId,
          direction: terms.direction,
          phase: PegPhase.awaitingDeposit,
          amountSat: terms.amountSat,
          depositAddress: execution.order.depositAddress,
          fundingTxId: execution.fundingTxId,
        ),
      );
    } catch (e, st) {
      // The core tracks the order already; the poller resumes it.
      AppLoggerService().caught(
        _pegTag,
        'peg not handed to the tracker',
        e,
        stackTrace: st,
      );
    }
  }

  /// Keeps checking the row until its outcome is proven. The journal
  /// record of the funding blocks a new peg from the wallet meanwhile.
  void _followUnknown() {
    ref.read(unknownPegReconcilerProvider);
    unawaited(
      ref
          .read(outgoingOperationsProvider.notifier)
          .reload()
          .catchError(
            (Object e, StackTrace st) => AppLoggerService().caught(
              _pegTag,
              'journal not reloaded after an unknown peg',
              e,
              stackTrace: st,
            ),
          ),
    );
  }
}

/// Settles the unknown peg rows while any is there.
///
/// Every [unknownPegCheckInterval] it resumes the core's peg tracking,
/// which fails an order whose funding the journal proved never went out,
/// and settles the rows against the stored orders. The wallet history
/// settles the rest (`PendingSwapsNotifier.reconcileWith`).
final unknownPegReconcilerProvider = Provider<void>((ref) {
  Timer? timer;
  var checking = false;

  Future<void> check() async {
    if (checking) return;
    checking = true;
    try {
      try {
        final tracker = await ref.read(pegTrackerProvider.future);
        await tracker.restore();
      } catch (e, st) {
        // Settling the stored orders still works without it.
        AppLoggerService().caught(
          _pegTag,
          'peg tracking not resumed',
          e,
          stackTrace: st,
        );
      }
      final stored = await ref.read(pegOrchestratorProvider).storedPegs().run();
      stored.match(
        // The rows stay unknown; the next check reads the orders again.
        (error) =>
            AppLoggerService().caught(_pegTag, 'stored pegs unreadable', error),
        ref.read(pendingSwapsProvider.notifier).settleUnknownPegs,
      );
    } finally {
      checking = false;
    }
  }

  void follow(List<PendingSwap> swaps) {
    if (!swaps.any((s) => s.phase == PendingSwapPhase.unknown)) {
      timer?.cancel();
      timer = null;
      return;
    }
    if (timer != null) return;
    unawaited(check());
    timer = Timer.periodic(unknownPegCheckInterval, (_) => unawaited(check()));
  }

  ref.listen(pendingSwapsProvider, (_, next) => follow(next));
  follow(ref.read(pendingSwapsProvider));
  ref.onDispose(() => timer?.cancel());
});
