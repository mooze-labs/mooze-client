import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show moozeCoreProvider;
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

final operationsRepositoryProvider = Provider<OperationsRepository>(
  (ref) => CoreOperationsRepository(() => ref.read(moozeCoreProvider.future)),
);

/// The core's journal of outgoing operations.
///
/// Kept alive: the outcome of a send outlives the screens that started it.
/// While an operation is open it asks the network every minute; "Check
/// status" asks at once.
final outgoingOperationsProvider =
    AsyncNotifierProvider<OutgoingOperationsNotifier, List<OutgoingOperation>>(
      OutgoingOperationsNotifier.new,
    );

class OutgoingOperationsNotifier
    extends AsyncNotifier<List<OutgoingOperation>> {
  /// How often an open operation is checked while the app runs.
  static const pollInterval = Duration(minutes: 1);

  static const _tag = 'OutgoingOperations';

  Timer? _poll;
  bool _checking = false;

  OperationsRepository get _repo => ref.read(operationsRepositoryProvider);

  @override
  Future<List<OutgoingOperation>> build() async {
    ref.onDispose(() => _poll?.cancel());
    final ops = await _repo.list();
    _schedule(ops);
    return ops;
  }

  /// Reads the journal again.
  Future<void> reload() async {
    final ops = await _repo.list();
    state = AsyncData(ops);
    _schedule(ops);
  }

  /// Asks the network about every wallet with an open operation, then
  /// reads the journal again. A failed check leaves the records as they
  /// are: an unknown outcome stays unknown.
  Future<void> checkStatus() async {
    if (_checking) return;
    _checking = true;
    try {
      final open = (state.valueOrNull ?? await _repo.list()).where(
        (o) => o.needsCheck,
      );
      for (final wallet in {for (final o in open) o.wallet}) {
        try {
          await _repo.check(wallet);
        } catch (e, st) {
          // The records stay as they are, an unknown outcome stays unknown,
          // and the next poll checks again. The other wallets still go.
          AppLoggerService().caught(
            _tag,
            'status check of ${wallet.name} failed',
            e,
            stackTrace: st,
          );
        }
      }
      await reload();
    } finally {
      _checking = false;
    }
  }

  /// Sends the identical signed transaction of an unknown operation again.
  Future<void> rebroadcast(String localId) async {
    try {
      await _repo.rebroadcast(localId);
    } finally {
      await reload();
    }
  }

  void _schedule(List<OutgoingOperation> ops) {
    _poll?.cancel();
    _poll = null;
    if (ops.any((o) => o.needsCheck)) {
      _poll = Timer(pollInterval, () => unawaited(checkStatus()));
    }
  }
}

/// The operation that blocks a new spend of a kind from a wallet, if any.
/// While one exists, the actions of that kind stay off for that wallet;
/// the other kinds go on.
final blockingOperationProvider =
    Provider.family<OutgoingOperation?, (ChainId, SpendKind)>((ref, key) {
      final (wallet, kind) = key;
      final ops = ref.watch(outgoingOperationsProvider).valueOrNull ?? const [];
      for (final op in ops) {
        if (op.wallet == wallet && op.blocks.contains(kind)) return op;
      }
      return null;
    });

/// Whether the journal holds a record the app cannot read. It blocks no
/// spend, so the home tells the user and leads to support. Read again
/// with the journal.
final unreadableOperationRecordProvider = FutureProvider<bool>((ref) async {
  ref.watch(outgoingOperationsProvider);
  return await ref.read(operationsRepositoryProvider).unreadableCount() > 0;
});
