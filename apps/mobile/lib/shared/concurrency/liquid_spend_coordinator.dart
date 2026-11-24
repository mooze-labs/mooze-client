import 'dart:async';

import '../../services/app_logger_service.dart';
import '../logging/caught_error_log.dart';
import 'mutex.dart';

class LiquidSpendCoordinator {
  LiquidSpendCoordinator({Duration? acquireTimeout})
    : _acquireTimeout = acquireTimeout ?? const Duration(seconds: 90);

  static final LiquidSpendCoordinator instance = LiquidSpendCoordinator();

  final Mutex _mutex = Mutex();
  final Duration _acquireTimeout;

  String? _holder;
  String? get currentHolder => _holder;

  bool get isBusy => _mutex.isLocked;

  /// Runs [body] while holding the Liquid spend lock.
  ///
  /// If the lock is not acquired within the timeout, the caller gets a
  /// [LiquidSpendLockTimeout] and the queued section is abandoned: when the
  /// mutex reaches it, it returns before [beforeSpend] or [body]. The timeout
  /// therefore means "nothing was sent", so a retry cannot double-spend.
  Future<T> protect<T>(
    String label,
    Future<T> Function() body, {
    Future<void> Function()? beforeSpend,
    Future<void> Function()? afterSpend,
  }) {
    // The timer callback and the start of the section both run synchronously
    // on this isolate, so exactly one of them moves the waiter out of
    // `queued`. No window exists in which both the timeout and the body win.
    var state = _WaiterState.queued;
    final timedOut = Completer<T>();

    final timer = Timer(_acquireTimeout, () {
      if (state != _WaiterState.queued) return;
      state = _WaiterState.abandoned;
      timedOut.completeError(
        LiquidSpendLockTimeout(label, _holder, _acquireTimeout),
      );
    });

    final section = _mutex.protect<T>(() async {
      if (state == _WaiterState.abandoned) throw const _Abandoned();
      state = _WaiterState.running;
      timer.cancel();
      _holder = label;
      try {
        if (beforeSpend != null) await beforeSpend();
        return await body();
      } finally {
        if (afterSpend != null) {
          try {
            await afterSpend();
          } catch (e, st) {
            // The spend's own outcome stands: a failed follow-up must never
            // turn a sent payment into a failure.
            AppLoggerService().caught(
              'LiquidSpendCoordinator',
              'after-spend step of $label failed',
              e,
              stackTrace: st,
            );
          }
        }
        _holder = null;
      }
    });

    // Future.any keeps a handler on both futures, so the abandoned section's
    // `_Abandoned` error is consumed instead of escaping to the zone.
    return Future.any([section, timedOut.future]);
  }
}

enum _WaiterState { queued, running, abandoned }

class _Abandoned implements Exception {
  const _Abandoned();
}

class LiquidSpendLockTimeout implements Exception {
  LiquidSpendLockTimeout(this.waiter, this.holder, this.timeout);

  final String waiter;
  final String? holder;
  final Duration timeout;

  @override
  String toString() =>
      'Outra operação Liquid está em andamento. Nada foi enviado. '
      'Tente novamente em instantes.';

  /// Untranslated detail for logs.
  String get diagnostic =>
      'LiquidSpendLockTimeout: "$waiter" waited ${timeout.inSeconds}s for '
      '"${holder ?? 'unknown'}"';
}
