import 'dart:async';

import 'package:mooze_core_bridge/mooze_core_bridge.dart';

import '../../domain/entities/sync_progress.dart';
import '../../shared/platform/keep_awake.dart';
import 'core_dto_mapper.dart';

/// A call gave up waiting: the first sync holds the wallet.
class FirstSyncRunning implements Exception {
  const FirstSyncRunning();

  @override
  String toString() => 'the first sync is still running';
}

/// The first sync of the wallet of one chain.
///
/// It reads the whole history, which takes minutes when it is long, and
/// the core holds the wallet until it ends. So the sync itself gets all the
/// time it needs, and the other calls do not wait for it that long.
class FirstSyncGate {
  FirstSyncGate(this.chain, {KeepAwake? keepAwake})
    : _keepAwake = keepAwake ?? KeepAwake.instance;

  /// Longest wait of a call for the first sync. That of most wallets ends
  /// sooner.
  static const Duration patience = Duration(seconds: 5);

  final ChainDto chain;
  final KeepAwake _keepAwake;

  /// The core, once it is open.
  MoozeCore? core;

  /// How far the first sync is, or null while none runs.
  SyncProgress? get progress {
    final dto = core?.syncProgress(chain: chain);
    return dto == null ? null : syncProgressFromDto(dto);
  }

  /// Waits for [sync] up to [limit], and as long as it takes when it is the
  /// first one: the core ends that one once the server stops answering. The
  /// screen stays on for a first sync that outlasts [patience].
  Future<T> waitFor<T>(Future<T> sync, Duration limit) async {
    var running = false;
    var awake = false;
    final long = Timer(patience, () {
      if (progress == null) return;
      awake = true;
      unawaited(_keepAwake.hold());
    });
    try {
      while (true) {
        try {
          return await sync.timeout(limit);
        } on TimeoutException {
          // Seen at the last look, it may be ending as we look: once more.
          final seen = running;
          running = progress != null;
          if (!running && !seen) rethrow;
        }
      }
    } finally {
      long.cancel();
      if (awake) unawaited(_keepAwake.release());
    }
  }

  /// Runs a [call] of the wallet. Fails with [FirstSyncRunning] when the
  /// first sync keeps the wallet for longer than [patience].
  Future<T> run<T>(Future<T> Function() call) async {
    if (progress == null) return call();
    final result = call();
    try {
      return await result.timeout(patience);
    } on TimeoutException {
      if (progress == null) return result;
      throw const FirstSyncRunning();
    }
  }
}
