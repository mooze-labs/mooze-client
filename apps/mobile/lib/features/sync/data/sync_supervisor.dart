import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../app/lifecycle/app_lifecycle_controller.dart';
import '../../../app/lifecycle/app_state.dart';
import '../../../domain/entities/chain.dart';
import '../../../domain/repositories/secure_credential_store.dart';
import '../../../shared/clock/clock.dart';
import '../../../shared/logging/structured_logger.dart';
import '../domain/sync_freshness.dart';
import '../domain/sync_orchestrator.dart';
import '../domain/sync_strategy.dart';

/// What made the supervisor look at the wallet.
enum SupervisorTrigger {
  /// The check of every [SyncSupervisor.interval], or longer after
  /// failures.
  periodic,

  /// The app came back to the foreground.
  resume,

  /// The device came back online.
  connectivity,

  /// The user asked to try again.
  manual,
}

/// Brings the wallet back after a failure, while the app is in the
/// foreground.
///
/// At each trigger it:
/// - runs the boot again when it failed;
/// - reconnects the chain services that are not connected;
/// - on a trigger other than the periodic one, refreshes the data when it
///   is stale or failed (the sync's own ticker refreshes it every minute).
///
/// Only sync and connection: it never retries a send, a swap or a peg.
///
/// No retry storm: one supervisor per app, one attempt at a time (a trigger
/// during an attempt joins it), and the reconnect skips a chain whose
/// connect is still running. The periodic check waits [interval], doubled
/// after each failed attempt up to [maxInterval]; a success brings it back
/// to [interval]. In the background it stops: no timer, no attempt.
class SyncSupervisor {
  SyncSupervisor({
    required this.app,
    required this.sync,
    required this.credentials,
    required this.logger,
    required this.clock,
    this.interval = defaultInterval,
    this.maxInterval = defaultMaxInterval,
    bool foreground = true,
    Timer Function(Duration delay, void Function() callback)? startTimer,
  }) : _foreground = foreground,
       _startTimer = startTimer ?? Timer.new;

  /// The wait between two checks while nothing fails.
  static const Duration defaultInterval = Duration(seconds: 60);

  /// The longest wait between two checks, after failures.
  static const Duration defaultMaxInterval = Duration(minutes: 5);

  final AppLifecycleController app;
  final SyncOrchestrator sync;
  final SecureCredentialStore credentials;
  final StructuredLogger logger;
  final Clock clock;
  final Duration interval;
  final Duration maxInterval;

  /// Starts the timer of the next check. Tests move it by hand.
  final Timer Function(Duration delay, void Function() callback) _startTimer;

  bool _foreground;
  bool _started = false;
  bool _disposed = false;
  AppPhase _phase = AppPhase.uninitialized;
  StreamSubscription<AppState>? _appStates;
  Timer? _timer;
  Future<void>? _inFlight;
  int _failures = 0;

  /// Failed attempts in a row.
  @visibleForTesting
  int get failures => _failures;

  /// Whether a periodic check is scheduled.
  @visibleForTesting
  bool get isScheduled => _timer?.isActive ?? false;

  /// The wait before the next periodic check.
  Duration get nextDelay {
    final delay = interval * (1 << math.min(_failures, 16));
    return delay > maxInterval ? maxInterval : delay;
  }

  /// The boot to retry, or a wallet to keep connected, in the foreground.
  bool get _active =>
      _started &&
      !_disposed &&
      _foreground &&
      (_phase == AppPhase.ready || _phase == AppPhase.error);

  /// Follows the phases of the app. The first check comes after
  /// [interval]: nothing runs on the way to the first frame.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _phase = app.currentState.phase;
    _appStates = app.state.listen(_onAppState);
    _schedule();
  }

  void _onAppState(AppState state) {
    if (state.phase == _phase) return;
    _phase = state.phase;
    _schedule();
  }

  /// The app moved to the foreground or left it. Back in the foreground,
  /// the supervisor checks at once.
  void setForeground(bool foreground) {
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _cancelTimer();
      return;
    }
    unawaited(_run(SupervisorTrigger.resume));
  }

  /// The device is online again.
  void onConnectivityRegained() =>
      unawaited(_run(SupervisorTrigger.connectivity));

  /// The user asked to try again. Completes when the attempt ends.
  Future<void> retryNow() => _run(SupervisorTrigger.manual);

  Future<void> _run(SupervisorTrigger trigger) {
    final running = _inFlight;
    if (running != null) return running;
    if (!_active) return Future<void>.value();
    _cancelTimer();
    final attempt = _guarded(trigger);
    _inFlight = attempt;
    return attempt;
  }

  Future<void> _guarded(SupervisorTrigger trigger) async {
    try {
      final healthy = await _attempt(trigger);
      if (healthy == true) {
        if (_failures > 0) {
          logger.info('sync.supervisor.recovered', {'after': _failures});
        }
        _failures = 0;
      } else if (healthy == false) {
        _failures++;
      }
    } catch (e, st) {
      _failures++;
      logger.error(
        'sync.supervisor.threw',
        {'trigger': trigger.name},
        error: e,
        stackTrace: st,
      );
    } finally {
      _inFlight = null;
      _schedule();
    }
  }

  /// One attempt. True when the wallet is up, false when something is still
  /// down, null when there was nothing to do.
  Future<bool?> _attempt(SupervisorTrigger trigger) async {
    switch (_phase) {
      case AppPhase.error:
        logger.info('sync.supervisor.boot_retry', {
          'trigger': trigger.name,
          'failures': _failures,
        });
        final result = await app.start();
        final opened =
            result.isRight() && app.currentState.phase != AppPhase.error;
        logger.info('sync.supervisor.boot_retry.end', {'opened': opened});
        return opened;
      case AppPhase.ready:
        // A stopped sync is a wallet being deleted or replaced.
        if (!sync.isRunning) return null;
        final down = sync.disconnectedChains;
        if (down.isNotEmpty) return _reconnect(trigger, down);
        if (trigger != SupervisorTrigger.periodic &&
            SyncFreshness.of(sync.currentState, clock.now()).isBehind) {
          logger.info('sync.supervisor.refresh', {'trigger': trigger.name});
          await sync.refresh(strategy: SyncStrategy.light);
        }
        return true;
      // Waiting for the user's choice is not a failed boot.
      case AppPhase.awaitingWalletChoice:
      case AppPhase.uninitialized:
      case AppPhase.booting:
      case AppPhase.needsSetup:
      case AppPhase.shuttingDown:
      case AppPhase.terminated:
        return null;
    }
  }

  Future<bool> _reconnect(SupervisorTrigger trigger, Set<ChainId> down) async {
    logger.info('sync.supervisor.reconnect', {
      'trigger': trigger.name,
      'chains': down.map((c) => c.name).join(','),
      'failures': _failures,
    });
    final loaded = await credentials.load();
    final creds = loaded.toNullable();
    if (creds == null || creds.isAbsent) {
      logger.warn('sync.supervisor.reconnect.no_credentials', {});
      return false;
    }
    await sync.reconnect(credentials: creds);
    final still = sync.disconnectedChains;
    logger.info('sync.supervisor.reconnect.end', {
      'down': still.map((c) => c.name).join(','),
    });
    return still.isEmpty;
  }

  void _schedule() {
    _cancelTimer();
    if (!_active || _inFlight != null) return;
    _timer = _startTimer(nextDelay, () {
      _timer = null;
      unawaited(_run(SupervisorTrigger.periodic));
    });
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  /// Stops the checks. An attempt in flight ends on its own.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _cancelTimer();
    await _appStates?.cancel();
    _appStates = null;
  }
}
