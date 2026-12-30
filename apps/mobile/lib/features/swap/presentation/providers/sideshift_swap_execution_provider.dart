import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/product_flows.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

import '../utils/post_swap_refresh.dart';

const _tag = 'SideshiftSwapExecution';

/// The `swap_type` of a swap through SideShift in the analytics.
const sideshiftSwapType = 'sideshift';

/// True when a failed swap may still have created or paid its shift.
///
/// The core reports such a swap as `outcome_unknown`. An error it did not
/// classify is treated the same way: trying again could pay twice.
bool sideshiftSwapOutcomeUnknown(CrossChainErrorCode code) =>
    code == CrossChainErrorCode.outcomeUnknown ||
    code == CrossChainErrorCode.unexpected;

/// Whether a swap through SideShift is being paid now.
///
/// The swap runs here to its end, apart from its sheet and its screen: the
/// tracker, the journal and the balances are updated whether or not a
/// screen is still there to show the outcome.
final sideshiftSwapExecutionProvider =
    NotifierProvider<SideshiftSwapExecutionNotifier, bool>(
      SideshiftSwapExecutionNotifier.new,
    );

class SideshiftSwapExecutionNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  /// Creates the shift of [order] and pays its deposit, once. A second call
  /// while one runs is refused. Never call again for an order whose outcome
  /// is unknown ([sideshiftSwapOutcomeUnknown], or
  /// [SideshiftSwapResult.outcomeUnknown]).
  Future<Either<CrossChainFailure, SideshiftSwapResult>> run(
    SideshiftSwapOrder order,
  ) async {
    if (state) {
      return const Left(
        CrossChainFailure(
          CrossChainErrorCode.operationPending,
          rawMessage: 'another swap is running',
        ),
      );
    }
    state = true;
    try {
      final result = await _execute(order);
      _noteRefusedPair(order.quote.pair, result);
      await _record(result);
      return result;
    } finally {
      state = false;
    }
  }

  Future<Either<CrossChainFailure, SideshiftSwapResult>> _execute(
    SideshiftSwapOrder order,
  ) async {
    const properties = <String, Object>{'swap_type': sideshiftSwapType};
    try {
      return await trackOperation(
        track: ref.read(analyticsProvider).track,
        started: const AnalyticsEvent('swap_started', properties),
        failed: const AnalyticsEvent('swap_failed', properties),
        // An unknown outcome is reported as `swap_failed` (see
        // docs/analytics.md).
        outcome: (value) => AnalyticsEvent(
          value.match((_) => false, (result) => !result.outcomeUnknown)
              ? 'swap_submission_succeeded'
              : 'swap_failed',
          properties,
        ),
        run: () =>
            ref.read(sideshiftSwapRepositoryProvider).execute(order).run(),
      );
    } catch (e) {
      // The repository turns failures into values: a throw may come after
      // the deposit went out.
      return Left(
        CrossChainFailure(
          CrossChainErrorCode.outcomeUnknown,
          rawMessage: 'execute threw: $e',
        ),
      );
    }
  }

  /// The backend switched the pair off after the quote: the swap screen
  /// asks for no other quote of it.
  void _noteRefusedPair(
    SideshiftSwapPair pair,
    Either<CrossChainFailure, SideshiftSwapResult> result,
  ) {
    final code = result.fold((failure) => failure.code, (_) => null);
    if (code != CrossChainErrorCode.pairNotAllowed) return;
    ref
        .read(sideshiftRefusedPairsProvider.notifier)
        .update((pairs) => {...pairs, pair});
  }

  Future<void> _record(
    Either<CrossChainFailure, SideshiftSwapResult> result,
  ) async {
    switch (result) {
      case Left(:final value) when sideshiftSwapOutcomeUnknown(value.code):
        // The core may have stored the shift: the tracker shows it if so.
        _followUnknown(restore: true);
      case Left():
        // Nothing was paid.
        break;
      case Right(:final value):
        await _track(value.transfer);
        if (value.outcomeUnknown) _followUnknown(restore: false);
        ref.read(postSwapEffectsProvider).refresh();
    }
  }

  /// Shows the swap in the home list at once. The core tracks it from its
  /// creation; the tracker restores it later if this fails.
  Future<void> _track(SideshiftSwapTransfer transfer) async {
    try {
      final tracker = await ref.read(crossChainTrackerProvider.future);
      tracker.upsertSwap(transfer);
    } catch (e, st) {
      AppLoggerService().caught(
        _tag,
        'swap not handed to the tracker',
        e,
        stackTrace: st,
      );
    }
  }

  /// The journal record of the deposit blocks a new swap from the wallet
  /// until the core settles it.
  void _followUnknown({required bool restore}) {
    unawaited(
      ref
          .read(outgoingOperationsProvider.notifier)
          .reload()
          .catchError(
            (Object e, StackTrace st) => AppLoggerService().caught(
              _tag,
              'journal not reloaded after an unknown swap',
              e,
              stackTrace: st,
            ),
          ),
    );
    if (!restore) return;
    unawaited(
      ref
          .read(crossChainTrackerProvider.future)
          .then((tracker) => tracker.restore())
          .catchError(
            (Object e, StackTrace st) => AppLoggerService().caught(
              _tag,
              'tracker not restored after an unknown swap',
              e,
              stackTrace: st,
            ),
          ),
    );
  }
}
