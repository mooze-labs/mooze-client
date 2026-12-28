import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

import '../domain/entities/cross_chain_transfer.dart';
import '../domain/entities/sideshift_swap.dart';
import '../domain/repositories/cross_chain_repository.dart';
import 'mappers/core_cross_chain_mapper.dart';

/// [CrossChainTracker] backed by mooze-core, like the peg tracker.
///
/// The core stores the transfers and knows when each one is due. This class
/// owns the timer: it calls `sideshiftRefreshDue` and arms a one-shot
/// [Timer] at the returned `nextWakeupMs`. No wakeup means nothing to poll;
/// the timer stays off until [restore] or [upsert] brings an unfinished
/// transfer. A failed call is retried after [retryDelay] while a transfer
/// is unfinished.
class CoreCrossChainTracker implements CrossChainTracker {
  CoreCrossChainTracker({
    required Future<MoozeCore> core,
    required Future<String> walletId,
    DateTime Function()? now,
    this.retryDelay = const Duration(seconds: 30),
  }) : _core = core,
       _walletId = walletId,
       _now = now ?? DateTime.now {
    _core.ignore();
    _walletId.ignore();
  }

  static const _tag = 'CrossChainTracker';

  final Future<MoozeCore> _core;
  final Future<String> _walletId;
  final DateTime Function() _now;

  /// Delay before the next call after a failed one.
  final Duration retryDelay;

  final _controller = StreamController<List<CrossChainTransfer>>.broadcast();
  List<CrossChainTransfer> _current = const [];
  final _swapController =
      StreamController<List<SideshiftSwapTransfer>>.broadcast();
  List<SideshiftSwapTransfer> _currentSwaps = const [];
  Timer? _timer;
  Future<void>? _refreshing;
  bool _restored = false;

  /// [restore] was asked for since the last call to the core.
  bool _restoreWanted = false;
  bool _disposed = false;

  @override
  Stream<List<CrossChainTransfer>> get transfers => _controller.stream;

  @override
  List<CrossChainTransfer> get current => List.unmodifiable(_current);

  @override
  Stream<List<SideshiftSwapTransfer>> get swaps => _swapController.stream;

  @override
  List<SideshiftSwapTransfer> get currentSwaps =>
      List.unmodifiable(_currentSwaps);

  /// True while a call is scheduled.
  @visibleForTesting
  bool get hasScheduledRefresh => _timer?.isActive ?? false;

  @override
  Future<void> restore() async {
    if (_disposed) return;
    _restoreWanted = true;
    // A call in flight may have started before this request: the restore
    // runs in the next one.
    final running = _refreshing;
    if (running != null) await running;
    await _refresh();
  }

  @override
  Future<void> refreshNow() => _refresh();

  @override
  void upsert(CrossChainTransfer transfer) {
    if (_disposed) return;
    _publish([transfer, ..._current.where((t) => t.id != transfer.id)]);
    // The core tracks a transfer from its creation. A call now arms the
    // timer for it, which may be off when nothing else was open.
    if (!transfer.isTerminal) unawaited(_refresh());
  }

  @override
  void upsertSwap(SideshiftSwapTransfer swap) {
    if (_disposed) return;
    _publishSwaps([swap, ..._currentSwaps.where((s) => s.id != swap.id)]);
    if (!swap.isTerminal) unawaited(_refresh());
  }

  /// Polls the due transfers once and schedules the next call. Concurrent
  /// calls share one.
  Future<void> _refresh() {
    if (_disposed) return Future.value();
    return _refreshing ??= _run().whenComplete(() => _refreshing = null);
  }

  Future<void> _run() async {
    _timer?.cancel();
    _timer = null;
    // Before the first restore the core follows nothing, so a call restores
    // first.
    if (_restoreWanted || !_restored) {
      _restoreWanted = false;
      if (!await _restoreOnce()) return;
    }
    try {
      final core = await _core;
      final result = await core.sideshiftRefreshDue(walletId: await _walletId);
      if (_disposed) return;
      _publishAll(result.transfers);
      final next = result.nextWakeupMs;
      if (next != null) {
        final delayMs = next.toInt() - _now().millisecondsSinceEpoch;
        _schedule(Duration(milliseconds: delayMs < 0 ? 0 : delayMs));
      }
    } catch (e, st) {
      // The transfers keep their last phase; an open one is polled again.
      _log.caught(_tag, 'refresh failed', e, stackTrace: st);
      final open =
          _current.any((t) => !t.isTerminal) ||
          _currentSwaps.any((s) => !s.isTerminal);
      if (open) _schedule(retryDelay);
    }
  }

  /// Asks the core to resume tracking and publishes the stored transfers.
  /// False when it failed; a retry is then scheduled.
  Future<bool> _restoreOnce() async {
    try {
      final core = await _core;
      final restored = await core.sideshiftRestore(walletId: await _walletId);
      if (_disposed) return false;
      _restored = true;
      _publishAll(restored);
      return true;
    } catch (e, st) {
      // The list keeps what it had; the retry restores again.
      _log.caught(_tag, 'restore failed', e, stackTrace: st);
      _schedule(retryDelay);
      return false;
    }
  }

  void _schedule(Duration delay) {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(_refresh()));
  }

  /// Publishes the sends and the swaps of [dtos].
  void _publishAll(List<CrossChainTransferDto> dtos) {
    _publish([
      for (final dto in dtos)
        if (!isSideshiftSwapDto(dto)) crossChainTransferFromDto(dto),
    ]);
    _publishSwaps([
      for (final dto in dtos)
        if (isSideshiftSwapDto(dto)) sideshiftSwapTransferFromDto(dto),
    ]);
  }

  /// Publishes [swaps], most recent first.
  void _publishSwaps(List<SideshiftSwapTransfer> swaps) {
    final sorted = [...swaps]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _currentSwaps = List.unmodifiable(sorted);
    if (_disposed || _swapController.isClosed) return;
    _swapController.add(_currentSwaps);
  }

  /// Publishes [transfers], most recent first.
  void _publish(List<CrossChainTransfer> transfers) {
    final sorted = [...transfers]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _current = List.unmodifiable(sorted);
    if (_disposed || _controller.isClosed) return;
    _controller.add(_current);
  }

  AppLoggerService get _log => AppLoggerService();

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _controller.close();
    _swapController.close();
  }
}
