import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/platform/broadcast_background_task.dart';

import '../../domain/entities/cross_chain_failure.dart';
import '../../domain/entities/sideshift_swap.dart';
import '../../domain/repositories/cross_chain_repository.dart';
import '../mappers/core_cross_chain_mapper.dart';

/// [SideshiftSwapRepository] over mooze-core.
///
/// The core asks the Mooze backend for the quote and the shift, checks the
/// shift against the quote, stores it and pays its deposit: from the
/// Bitcoin wallet, or from the Liquid wallet under the lock that every
/// other Liquid spend takes. A Liquid wallet without L-BTC pays the fee in
/// the asset through a SideSwap PayJoin, with the app's SideSwap key.
class CoreSideshiftSwapRepository implements SideshiftSwapRepository {
  CoreSideshiftSwapRepository({
    required Future<MoozeCore> core,
    required Future<String> walletId,
    String? sideswapApiKey,
    LiquidSpendCoordinator? coordinator,
    BroadcastBackgroundTask? backgroundTask,
  }) : _core = core,
       _walletId = walletId,
       _sideswapApiKey = (sideswapApiKey?.isEmpty ?? true)
           ? null
           : sideswapApiKey,
       _coordinator = coordinator ?? LiquidSpendCoordinator.instance,
       _backgroundTask = backgroundTask ?? BroadcastBackgroundTask.instance {
    _core.ignore();
    _walletId.ignore();
  }

  static const _tag = 'SideshiftSwap';

  final Future<MoozeCore> _core;
  final Future<String> _walletId;
  final String? _sideswapApiKey;
  final LiquidSpendCoordinator _coordinator;

  /// Keeps iOS from suspending the app while the deposit is signed and sent.
  final BroadcastBackgroundTask _backgroundTask;

  @override
  TaskEither<CrossChainFailure, bool> canSwap() =>
      _guard('permissions', (core) => core.sideshiftPermissions());

  @override
  TaskEither<CrossChainFailure, SideshiftSwapLimits> limits(
    SideshiftSwapPair pair,
  ) => _guard('limits', (core) async {
    final dto = await core.sideshiftSwapLimits(
      pair: sideshiftSwapPairToDto(pair),
    );
    return sideshiftSwapLimitsFromDto(dto);
  });

  @override
  TaskEither<CrossChainFailure, int> maxDeposit(SideshiftSwapPair pair) =>
      _guard('max', (core) async {
        final units = await core.sideshiftSwapMax(
          pair: sideshiftSwapPairToDto(pair),
          sideswapApiKey: _sideswapApiKey,
        );
        return units.toInt();
      });

  @override
  TaskEither<CrossChainFailure, SideshiftSwapQuote> quote(
    SideshiftSwapPair pair,
    int depositUnits,
  ) => _guard('quote', (core) async {
    final dto = await core.sideshiftSwapQuote(
      pair: sideshiftSwapPairToDto(pair),
      depositUnits: BigInt.from(depositUnits),
      sideswapApiKey: _sideswapApiKey,
    );
    return sideshiftSwapQuoteFromDto(dto);
  });

  @override
  TaskEither<CrossChainFailure, SideshiftSwapResult> execute(
    SideshiftSwapOrder order,
  ) => _guard('execute', funding: true, (core) async {
    final walletId = await _walletId;
    // The core creates the shift, checks it, and signs and sends its
    // deposit: from the broadcast to its stored outcome, in one background
    // task.
    Future<SwapExecutionDto> run() => _backgroundTask.run(
      'sideshift:swapFunding',
      () => core.sideshiftSwapExecute(
        walletId: walletId,
        order: sideshiftSwapOrderToDto(order),
        sideswapApiKey: _sideswapApiKey,
      ),
    );
    // A Liquid deposit takes the lock of the other Liquid spends.
    final dto = order.quote.pair.depositsBitcoin
        ? await run()
        : await _coordinator.protect('sideshift:swapFunding', run);
    return sideshiftSwapResultFromDto(dto);
  });

  /// Runs [body] on the core and maps its error. The log keeps the code and
  /// the redacted error, never an address in clear.
  TaskEither<CrossChainFailure, T> _guard<T>(
    String operation,
    Future<T> Function(MoozeCore core) body, {
    bool funding = false,
  }) => TaskEither.tryCatch(() async => body(await _core), (error, stack) {
    final failure = crossChainFailureFrom(error, funding: funding);
    AppLoggerService().caught(
      _tag,
      '$operation failed (${failure.code.name})',
      error,
      stackTrace: stack,
      level: failure.code == CrossChainErrorCode.outcomeUnknown
          ? LogLevel.error
          : LogLevel.warning,
    );
    return failure;
  });
}
