import 'dart:async';

import 'package:flutter/foundation.dart';

import 'secure_storage.dart';

/// Shared in-memory cache for the wallet mnemonic Keychain read.
///
/// Two boot-time consumers used to issue independent reads for the
/// same key (`mnemonic_mainWallet`):
///
///   1. `MnemonicProvider` / `KeyStoreImpl.getKey(...)` — used by the
///      splash screen routing decision.
///   2. `FlutterSecureCredentialStore.load()` — used by the V2 boot
///      orchestrator's `_runCredentialsPhase()`.
///
/// On a cold-start iOS Keychain (simulator or low-power device), each
/// read can take seconds. The user trace showed the first read costing
/// ~600 ms and the *second* read costing ~4 s — both reading the same
/// value. Centralising the read here:
///
///   * runs the platform-channel call exactly once;
///   * lets `main()` kick it off in parallel with `runApp`, so by the
///     time either consumer awaits it, the future may already be
///     resolved;
///   * deliberately holds the `Future` rather than the value, so
///     consumers can `await` safely whether the read is in flight or
///     done.
///
/// The cache serves the first boot only. It is invalidated by `clear()`
/// from the import-wallet flow and `DeleteWalletUseCase`, the only call
/// sites that can replace the underlying Keychain entry at runtime. Once
/// the boot is done with the phrase, [release] drops it for good: from
/// then on every reader reads the Keychain, and nothing in Dart keeps the
/// phrase for the life of the process.
class MnemonicPrefetch {
  MnemonicPrefetch._();

  static const String key = 'mnemonic_mainWallet';

  static Future<String?>? _future;
  static int? _startedAtMs;
  static int? _completedAtMs;
  static bool _released = false;

  /// Kick off the Keychain read if it hasn't already started. Safe to
  /// call multiple times — only the first call hits the platform
  /// channel; subsequent calls are no-ops. Returns the same future.
  static Future<String?> start() {
    final existing = _future;
    if (existing != null) return existing;
    final stopwatch = Stopwatch()..start();
    _startedAtMs = DateTime.now().millisecondsSinceEpoch;
    late final Future<String?> f;
    f = SecureStorageProvider.instance.read(key: key).then(
      (value) {
        stopwatch.stop();
        _completedAtMs = DateTime.now().millisecondsSinceEpoch;
        if (kDebugMode) {
          debugPrint(
            '[MnemonicPrefetch] read completed in '
            '${stopwatch.elapsedMilliseconds}ms (hasValue=${value != null})',
          );
        }
        return value;
      },
      onError: (e, st) {
        stopwatch.stop();
        _completedAtMs = DateTime.now().millisecondsSinceEpoch;
        if (kDebugMode) {
          debugPrint(
            '[MnemonicPrefetch] read failed in '
            '${stopwatch.elapsedMilliseconds}ms: $e',
          );
        }
        // A failed read is not kept: the next reader, such as a retry of
        // the boot, reads the Keychain again. Before the first unlock of
        // the device the read fails, and it works once the device is
        // unlocked.
        if (identical(_future, f)) _future = null;
        Error.throwWithStackTrace(e, st as StackTrace);
      },
    );
    _future = f;
    return f;
  }

  /// Read the cached value. Triggers [start] lazily if no one has
  /// kicked off the prefetch yet. After [release], reads the Keychain
  /// each time and keeps nothing.
  static Future<String?> get() {
    final cached = _future;
    if (cached != null) return cached;
    // The storage still waits for this launch's Keychain move.
    if (_released) return SecureStorageProvider.instance.read(key: key);
    return start();
  }

  /// The boot is done with the phrase: drops the cached read, and no later
  /// read is kept. A read in flight still completes for its readers. A
  /// boot that runs again (a retry, another wallet) reads the Keychain.
  static void release() {
    _released = true;
    clear();
  }

  /// Back to the state of a fresh launch.
  @visibleForTesting
  static void reset() {
    _released = false;
    clear();
  }

  /// Wall-clock duration from prefetch start to completion, in
  /// milliseconds. `null` until the read finishes. Used by the trace
  /// markers so we can compare boot timings before/after this change.
  static int? get durationMs {
    final s = _startedAtMs;
    final c = _completedAtMs;
    if (s == null || c == null) return null;
    return c - s;
  }

  /// Invalidate the cache. Called by import + delete-wallet flows so
  /// the next `get()` re-reads from disk.
  static void clear() {
    _future = null;
    _startedAtMs = null;
    _completedAtMs = null;
  }
}
