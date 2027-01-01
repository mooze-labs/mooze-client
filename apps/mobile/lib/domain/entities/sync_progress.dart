import 'package:flutter/foundation.dart';

/// What the first sync of a wallet is doing.
enum SyncStep {
  /// Asks the server which addresses were used.
  addresses,

  /// Downloads the transactions.
  transactions,

  /// Opens the amounts, on the device.
  opening,

  /// Stores what it found, on the device.
  saving,
}

/// How far the first sync of a wallet is. That sync reads the whole
/// history, so it takes minutes when it is long.
@immutable
class SyncProgress {
  const SyncProgress(this.step, {this.done = 0, this.total});

  final SyncStep step;

  /// Addresses asked about, or transactions downloaded, opened or stored.
  final int done;

  /// Null when the sync cannot know it yet.
  final int? total;

  @override
  bool operator ==(Object other) =>
      other is SyncProgress &&
      other.step == step &&
      other.done == done &&
      other.total == total;

  @override
  int get hashCode => Object.hash(step, done, total);

  @override
  String toString() => 'SyncProgress(${step.name}, $done of $total)';
}
