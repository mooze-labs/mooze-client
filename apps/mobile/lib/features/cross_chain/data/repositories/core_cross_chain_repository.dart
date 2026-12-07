import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/platform/broadcast_background_task.dart';

import '../../domain/entities/cross_chain_failure.dart';
import '../../domain/entities/cross_chain_network.dart';
import '../../domain/entities/cross_chain_quote.dart';
import '../../domain/entities/cross_chain_transfer.dart';
import '../../domain/repositories/cross_chain_repository.dart';
import '../mappers/core_cross_chain_mapper.dart';

/// [CrossChainRepository] over mooze-core.
///
/// The core talks to the Mooze backend, which talks to SideShift. It
/// checks every transfer the backend returns against the request, stores
/// it and tracks it. This class maps the DTOs and the errors, and runs the
/// funding of a send under the Liquid spend lock that every other Liquid
/// spend takes.
class CoreCrossChainRepository implements CrossChainRepository {
  CoreCrossChainRepository({
    required Future<MoozeCore> core,
    required Future<String> walletId,
    LiquidSpendCoordinator? coordinator,
    BroadcastBackgroundTask? backgroundTask,
  }) : _core = core,
       _walletId = walletId,
       _coordinator = coordinator ?? LiquidSpendCoordinator.instance,
       _backgroundTask = backgroundTask ?? BroadcastBackgroundTask.instance {
    // A core that fails to open, or a wallet id that fails to load, would
    // report an unhandled error before the first call. Each call still sees
    // the error when it awaits.
    _core.ignore();
    _walletId.ignore();
  }

  static const _tag = 'CrossChain';

  final Future<MoozeCore> _core;
  final Future<String> _walletId;
  final LiquidSpendCoordinator _coordinator;

  /// Keeps iOS from suspending the app while the deposit is signed and sent.
  final BroadcastBackgroundTask _backgroundTask;

  @override
  TaskEither<CrossChainFailure, bool> canCreateTransfers() =>
      _guard('permissions', (core) => core.sideshiftPermissions());

  @override
  TaskEither<CrossChainFailure, List<CrossChainNetworkInfo>> networks() =>
      _guard('networks', (core) async {
        final list = await core.sideshiftNetworks();
        return list.map(crossChainNetworkInfoFromDto).toList(growable: false);
      });

  @override
  TaskEither<CrossChainFailure, CrossChainPairLimits> pairLimits({
    required CrossChainDirection direction,
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? amount,
  }) => _guard('pair', (core) async {
    final dto = await core.sideshiftPair(
      direction: crossChainDirectionToDto(direction),
      coin: crossChainCoinToDto(coin),
      network: crossChainNetworkToDto(network),
      amount: amount,
    );
    return crossChainPairLimitsFromDto(dto);
  });

  @override
  TaskEither<CrossChainFailure, CrossChainQuote> sendQuote({
    required CrossChainNetwork network,
    required int amountUnits,
    CrossChainCoin coin = CrossChainCoin.usdt,
  }) => _guard('send quote', (core) async {
    final dto = await core.sideshiftSendQuote(
      coin: crossChainCoinToDto(coin),
      network: crossChainNetworkToDto(network),
      amountUnits: BigInt.from(amountUnits),
    );
    return crossChainQuoteFromDto(dto);
  });

  @override
  TaskEither<CrossChainFailure, CrossChainSendResult> executeSend(
    CrossChainSendRequest request,
  ) => _guard('send execute', funding: true, (core) async {
    final walletId = await _walletId;
    // The core creates the shift, checks it, and signs and sends its
    // deposit: from the broadcast to its stored outcome, in one background
    // task, under the lock of the other Liquid spends.
    final dto = await _coordinator.protect(
      'sideshift:sendFunding',
      () => _backgroundTask.run(
        'sideshift:sendFunding',
        () => core.sideshiftSendExecute(
          walletId: walletId,
          request: crossChainSendRequestToDto(request),
        ),
      ),
    );
    return crossChainSendResultFromDto(dto);
  });

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer> createReceive({
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? refundAddress,
  }) => _guard('receive create', (core) async {
    final dto = await core.sideshiftReceiveCreate(
      walletId: await _walletId,
      coin: crossChainCoinToDto(coin),
      network: crossChainNetworkToDto(network),
      refundAddress: refundAddress,
    );
    return crossChainTransferFromDto(dto);
  });

  @override
  TaskEither<CrossChainFailure, List<CrossChainTransfer>> list() =>
      _guard('list', (core) async {
        final list = await core.sideshiftList(walletId: await _walletId);
        return list.map(crossChainTransferFromDto).toList(growable: false);
      });

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer?> get(String id) =>
      _guard('get', (core) async {
        final dto = await core.sideshiftGet(
          walletId: await _walletId,
          transferId: id,
        );
        return dto == null ? null : crossChainTransferFromDto(dto);
      });

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer> setRefundAddress({
    required String id,
    required String address,
    String? memo,
  }) => _guard('refund address', (core) async {
    final dto = await core.sideshiftSetRefundAddress(
      walletId: await _walletId,
      transferId: id,
      address: address,
      memo: memo,
    );
    return crossChainTransferFromDto(dto);
  });

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer> cancel(String id) =>
      _guard('cancel', (core) async {
        final dto = await core.sideshiftCancel(
          walletId: await _walletId,
          transferId: id,
        );
        return crossChainTransferFromDto(dto);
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
