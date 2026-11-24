import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

import '../../domain/repositories/swap_repository.dart';
import '../utils/post_swap_refresh.dart';
import 'swap_controller.dart';

/// The quote the user confirmed, with what it sends and receives. The
/// amounts are `null` when the quote did not give them.
class SwapTerms {
  const SwapTerms({
    required this.quoteId,
    this.sendAssetId,
    this.sendAmount,
    this.receiveAssetId,
    this.receiveAmount,
  });

  final int quoteId;
  final String? sendAssetId;
  final int? sendAmount;
  final String? receiveAssetId;
  final int? receiveAmount;
}

enum SwapExecutionPhase {
  /// SideSwap has not answered yet.
  running,

  /// Still no answer after [swapSlowAfter]. The swap may still complete,
  /// so nothing fails: the sheet says it is taking longer.
  slow,
  succeeded,

  /// Nothing went out.
  failed,

  /// The signed swap may have gone out. The core journal holds it until it
  /// settles, and blocks new Liquid spends meanwhile.
  unknown,
}

/// After this long without an answer, the sheet says the swap is taking
/// longer than expected, and keeps waiting for it.
const swapSlowAfter = Duration(seconds: 60);

/// A swap that was confirmed, and its outcome once known.
class SwapExecution {
  const SwapExecution({
    required this.terms,
    required this.phase,
    this.txid,
    this.error,
    this.handled = false,
  });

  final SwapTerms terms;
  final SwapExecutionPhase phase;
  final String? txid;
  final SwapError? error;

  /// A screen showed the outcome.
  final bool handled;

  bool get running =>
      phase == SwapExecutionPhase.running || phase == SwapExecutionPhase.slow;

  SwapExecution _with({SwapExecutionPhase? phase, bool? handled}) =>
      SwapExecution(
        terms: terms,
        phase: phase ?? this.phase,
        txid: txid,
        error: error,
        handled: handled ?? this.handled,
      );
}

/// Runs quote [quoteId] on [repository], as an outcome the app can act on.
/// A failure after the swap may have gone out is
/// [SwapErrorCode.outcomeUnknown], never a plain failure.
Future<Either<SwapError, String>> executeSwapOutcome(
  SwapRepository repository,
  int quoteId,
) async {
  try {
    final result = await repository.executeSwap(quoteId).run();
    return result.mapLeft(
      (failure) => failure.outcomeUnknown
          ? SwapError(
              code: SwapErrorCode.outcomeUnknown,
              rawMessage: failure.message,
            )
          : swapExecutionError(failure.message),
    );
  } catch (e) {
    // The repository turns failures into values; a throw may come after
    // the swap went out.
    return Left(
      SwapError(code: SwapErrorCode.outcomeUnknown, rawMessage: e.toString()),
    );
  }
}

/// The confirmed swap, kept alive apart from its sheet and its controller.
///
/// The swap runs here to its end. A success updates the balances here, so
/// it applies even when the sheet or the swap screen is gone; the root
/// `SwapOutcomeListener` then shows the outcome no screen showed.
final swapExecutionProvider =
    NotifierProvider<SwapExecutionNotifier, SwapExecution?>(
      SwapExecutionNotifier.new,
    );

class SwapExecutionNotifier extends Notifier<SwapExecution?> {
  Timer? _slow;

  @override
  SwapExecution? build() {
    ref.onDispose(() => _slow?.cancel());
    return null;
  }

  /// Runs the swap of [terms] once. A second call while one runs does
  /// nothing.
  Future<Either<SwapError, String>> run(
    SwapRepository repository,
    SwapTerms terms,
  ) async {
    if (state?.running ?? false) {
      return const Left(SwapError(code: SwapErrorCode.utxoBusy));
    }
    final started = SwapExecution(
      terms: terms,
      phase: SwapExecutionPhase.running,
    );
    state = started;
    _slow?.cancel();
    _slow = Timer(swapSlowAfter, () {
      if (identical(state, started)) {
        state = started._with(phase: SwapExecutionPhase.slow);
      }
    });

    final result = await executeSwapOutcome(repository, terms.quoteId);
    _slow?.cancel();
    state = result.match(
      (error) => SwapExecution(
        terms: terms,
        phase: error.code == SwapErrorCode.outcomeUnknown
            ? SwapExecutionPhase.unknown
            : SwapExecutionPhase.failed,
        error: error,
      ),
      (txid) => SwapExecution(
        terms: terms,
        phase: SwapExecutionPhase.succeeded,
        txid: txid,
      ),
    );
    switch (state!.phase) {
      case SwapExecutionPhase.succeeded:
        _applySuccess(terms);
      case SwapExecutionPhase.unknown:
        // The journal record the core just wrote gates new swaps.
        unawaited(
          ref
              .read(outgoingOperationsProvider.notifier)
              .reload()
              .catchError(
                (Object e, StackTrace st) => AppLoggerService().caught(
                  'SwapExecution',
                  'journal not reloaded after an unknown swap',
                  e,
                  stackTrace: st,
                ),
              ),
        );
      default:
        break;
    }
    return result;
  }

  /// A screen showed the outcome; the root listener leaves it.
  void markHandled() {
    final current = state;
    if (current == null || current.running || current.handled) return;
    state = current._with(handled: true);
  }

  void _applySuccess(SwapTerms terms) {
    final effects = ref.read(postSwapEffectsProvider);
    final send = terms.sendAssetId;
    final sent = terms.sendAmount;
    final receive = terms.receiveAssetId;
    final received = terms.receiveAmount;
    if (send != null && sent != null && receive != null && received != null) {
      effects.applyOptimisticBalance(
        sendAssetId: send,
        sendAmountSat: sent,
        receiveAssetId: receive,
        receiveAmountSat: received,
      );
    }
    effects.refresh();
  }
}
