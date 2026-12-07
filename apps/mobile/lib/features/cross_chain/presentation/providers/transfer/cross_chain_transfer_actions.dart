import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';

import '../../../di/cross_chain_dev_samples.dart';
import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_address_issue.dart';
import '../../../domain/entities/cross_chain_failure.dart';
import '../../../domain/entities/cross_chain_network.dart';
import '../../../domain/entities/cross_chain_transfer.dart';

const _tag = 'CrossChain';

/// What the actions of one transfer are doing.
class CrossChainTransferActionsState {
  const CrossChainTransferActionsState({
    this.sendingRefundAddress = false,
    this.cancelling = false,
    this.refundIssue,
  });

  final bool sendingRefundAddress;
  final bool cancelling;

  /// Why the refund address typed last cannot be used, until it changes.
  final CrossChainAddressIssue? refundIssue;

  bool get busy => sendingRefundAddress || cancelling;
}

/// The end of an action on a transfer.
sealed class CrossChainActionResult {
  const CrossChainActionResult();
}

/// SideShift took it; [transfer] is the transfer as it is now.
final class CrossChainActionDone extends CrossChainActionResult {
  const CrossChainActionDone(this.transfer);

  final CrossChainTransfer transfer;
}

/// The address has a problem; nothing was sent. The state holds the issue.
final class CrossChainActionInvalid extends CrossChainActionResult {
  const CrossChainActionInvalid(this.issue);

  final CrossChainAddressIssue issue;
}

/// The backend or SideShift refused it. The transfer stays as it was.
final class CrossChainActionRefused extends CrossChainActionResult {
  const CrossChainActionRefused(this.failure);

  final CrossChainFailure failure;
}

/// The actions of the details screen on the transfer of its id: a refund
/// address for a refund that waits for one, and the cancel of a receive
/// still waiting for its deposit.
class CrossChainTransferActions
    extends AutoDisposeFamilyNotifier<CrossChainTransferActionsState, String> {
  @override
  CrossChainTransferActionsState build(String id) =>
      const CrossChainTransferActionsState();

  /// Forgets the issue of the refund address once the user edits it.
  void refundAddressChanged() {
    if (state.refundIssue == null) return;
    state = CrossChainTransferActionsState(
      sendingRefundAddress: state.sendingRefundAddress,
      cancelling: state.cancelling,
    );
  }

  /// Checks [address] on the deposit [network], then tells SideShift to
  /// refund the deposit there. [memo] goes with it on the networks that use
  /// one (TON, Stellar), when the user gave one: an exchange needs it to
  /// credit the refund.
  Future<CrossChainActionResult?> sendRefundAddress({
    required CrossChainNetwork network,
    required String address,
    String? memo,
  }) async {
    if (state.busy) return null;
    final issue = ref
        .read(crossChainAddressRulesProvider)
        .check(network, address);
    if (issue != null) {
      state = CrossChainTransferActionsState(refundIssue: issue);
      return CrossChainActionInvalid(issue);
    }
    if (isCrossChainDevSample(arg)) {
      state = const CrossChainTransferActionsState();
      return _sampleResult(
        ref
            .read(crossChainDevSamplesProvider.notifier)
            .setRefundAddress(arg, address),
      );
    }
    state = const CrossChainTransferActionsState(sendingRefundAddress: true);
    // The answer still reaches the tracker when the screen goes first.
    final link = ref.keepAlive();
    try {
      final result = await ref
          .read(crossChainRepositoryProvider)
          .setRefundAddress(
            id: arg,
            address: address,
            memo: memo == null || memo.isEmpty ? null : memo,
          )
          .run();
      return await _finish(result, action: 'refund address');
    } finally {
      link.close();
    }
  }

  /// Expires the transfer, which never got a deposit. SideShift refuses it
  /// in the first 5 minutes; the transfer then stays as it was.
  Future<CrossChainActionResult?> cancel() async {
    if (state.busy) return null;
    if (isCrossChainDevSample(arg)) {
      return _sampleResult(
        ref.read(crossChainDevSamplesProvider.notifier).cancel(arg),
      );
    }
    state = const CrossChainTransferActionsState(cancelling: true);
    final link = ref.keepAlive();
    try {
      final result = await ref
          .read(crossChainRepositoryProvider)
          .cancel(arg)
          .run();
      return await _finish(result, action: 'cancel');
    } finally {
      link.close();
    }
  }

  Future<CrossChainActionResult> _finish(
    Either<CrossChainFailure, CrossChainTransfer> result, {
    required String action,
  }) async {
    state = const CrossChainTransferActionsState();
    switch (result) {
      case Left(value: final failure):
        // The code only: the core's text can hold an address.
        AppLoggerService().warning(
          _tag,
          'The $action of a transfer was refused (${failure.code.name})',
        );
        return CrossChainActionRefused(failure);
      case Right(value: final transfer):
        await _publish(transfer);
        return CrossChainActionDone(transfer);
    }
  }

  /// The end of an action on an example of the developer screen, which
  /// changes in its list and never reaches the repository.
  CrossChainActionResult _sampleResult(CrossChainTransfer? changed) =>
      changed == null
      ? const CrossChainActionRefused(
          CrossChainFailure(CrossChainErrorCode.notFound),
        )
      : CrossChainActionDone(changed);

  /// Shows [transfer] at once on every screen that follows it.
  Future<void> _publish(CrossChainTransfer transfer) async {
    try {
      final tracker = await ref.read(crossChainTrackerProvider.future);
      tracker.upsert(transfer);
    } catch (e) {
      // The next refresh of the tracker brings it.
      AppLoggerService().warning(
        _tag,
        'The tracker could not show an updated transfer (${e.runtimeType})',
      );
    }
  }
}

final crossChainTransferActionsProvider = NotifierProvider.autoDispose
    .family<CrossChainTransferActions, CrossChainTransferActionsState, String>(
      CrossChainTransferActions.new,
    );

/// A transfer the tracker does not know yet, read from the store, for a
/// details screen opened before the tracker restored it. Null when the
/// wallet has no such transfer.
final crossChainStoredTransferProvider = FutureProvider.autoDispose
    .family<CrossChainTransfer?, String>((ref, id) async {
      final result = await ref
          .watch(crossChainRepositoryProvider)
          .get(id)
          .run();
      return result.getOrElse((failure) => throw failure);
    });
