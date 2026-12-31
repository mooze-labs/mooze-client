import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/shared/platform/broadcast_background_task.dart';

import 'core_dto_mapper.dart';

/// The core's journal of outgoing operations.
abstract interface class OperationsRepository {
  /// Every record, oldest first.
  Future<List<OutgoingOperation>> list();

  /// Settles the open operations of [wallet] that the evidence proves.
  Future<List<OutgoingOperation>> check(ChainId wallet);

  /// Sends the identical signed transaction of an unknown operation again.
  Future<OutgoingOperation> rebroadcast(String localId);

  /// How many records of the journal cannot be read. They block nothing,
  /// so the user is told, and led to support.
  Future<int> unreadableCount();
}

/// [OperationsRepository] over the opened core.
class CoreOperationsRepository implements OperationsRepository {
  CoreOperationsRepository(
    this._core, {
    BroadcastBackgroundTask? backgroundTask,
  }) : _backgroundTask = backgroundTask ?? BroadcastBackgroundTask.instance;

  final Future<MoozeCore> Function() _core;
  final BroadcastBackgroundTask _backgroundTask;

  @override
  Future<List<OutgoingOperation>> list() async =>
      (await (await _core()).opsList()).map(operationFromDto).toList();

  @override
  Future<List<OutgoingOperation>> check(ChainId wallet) async =>
      (await (await _core()).opsCheck(
        wallet: chainToDto(wallet),
      )).map(operationFromDto).toList();

  /// A broadcast like the first: iOS must not suspend the app before the
  /// core has answered and updated its journal.
  @override
  Future<OutgoingOperation> rebroadcast(String localId) async {
    final core = await _core();
    return operationFromDto(
      await _backgroundTask.run(
        'ops:rebroadcast',
        () => core.opsRebroadcast(localId: localId),
      ),
    );
  }

  @override
  Future<int> unreadableCount() async => (await _core()).opsUnreadableCount();
}

OutgoingOperation operationFromDto(OutgoingOperationDto d) => OutgoingOperation(
  localId: d.localId,
  kind: switch (d.kind) {
    OperationKindDto.btcSend => OperationKind.btcSend,
    OperationKindDto.liquidSend => OperationKind.liquidSend,
    OperationKindDto.assetSwap => OperationKind.assetSwap,
    OperationKindDto.pegIn => OperationKind.pegIn,
    OperationKindDto.pegOut => OperationKind.pegOut,
    OperationKindDto.btcFeeBump => OperationKind.btcFeeBump,
  },
  wallet: chainFromDto(d.wallet),
  state: switch (d.state) {
    OperationStateDto.preparing => OperationState.preparing,
    OperationStateDto.signed => OperationState.signed,
    OperationStateDto.submitting => OperationState.submitting,
    OperationStateDto.submitted => OperationState.submitted,
    OperationStateDto.succeeded => OperationState.succeeded,
    OperationStateDto.unknown => OperationState.unknown,
    OperationStateDto.notSent => OperationState.notSent,
    OperationStateDto.replaced => OperationState.replaced,
    OperationStateDto.failedBeforeSubmit => OperationState.failedBeforeSubmit,
    OperationStateDto.rejected => OperationState.rejected,
  },
  blocks: {
    for (final k in d.blocks)
      switch (k) {
        SpendKindDto.send => SpendKind.send,
        SpendKindDto.pixWithdrawal => SpendKind.pixWithdrawal,
        SpendKindDto.crossChain => SpendKind.crossChain,
        SpendKindDto.swap => SpendKind.swap,
        SpendKindDto.pegIn => SpendKind.pegIn,
        SpendKindDto.pegOut => SpendKind.pegOut,
      },
  },
  createdAt: DateTime.fromMillisecondsSinceEpoch(d.createdAtMs.toInt()),
  destination: d.destination,
  assetId: d.assetId,
  amountSat: d.amountSat.toInt(),
  feeSat: d.feeSat.toInt(),
  txid: d.txid,
  replacesTxid: d.replacesTxid,
  quoteId: d.quoteId,
  lastCheckedAt: d.lastCheckedMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(d.lastCheckedMs!.toInt()),
  detail: d.detail,
);
