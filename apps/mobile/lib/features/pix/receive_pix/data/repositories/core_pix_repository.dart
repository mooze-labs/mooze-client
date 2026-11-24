import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';

import 'package:mooze_mobile/features/pix/data/mappers/core_pix_mapper.dart';
import 'package:mooze_mobile/features/pix/receive_pix/data/models/pix_status_event.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit_failure.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/infra/core/core_sync_helpers.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

/// [PixRepository] backed by mooze-core.
///
/// The core stores the deposits, calls the backend with the session token
/// and tracks the deposit statuses. This class owns the poll timer: while
/// the core polls at least one deposit, a `Timer.periodic` calls
/// `pixPollTick` and forwards the changes to [statusUpdates]. The core
/// keeps its polls in memory: [resumePolling] brings back the stored
/// deposits that still wait for the server.
class CorePixRepository implements PixRepository {
  /// Creates the repository before the core is open. Every call awaits
  /// [core]. [pollInterval] defaults to the core `pixPollIntervalMs`.
  CorePixRepository({required Future<MoozeCore> core, Duration? pollInterval})
      : _core = core,
        _pollInterval = pollInterval {
    // Stops an unhandled-error report when the core fails before the first
    // call. Each call still sees the error when it awaits.
    _core.ignore();
  }

  static const _tag = 'CorePixRepository';

  final Future<MoozeCore> _core;
  final Duration? _pollInterval;
  final _statusUpdates = StreamController<PixStatusEvent>.broadcast();

  Timer? _pollTimer;
  bool _tickRunning = false;
  bool _disposed = false;

  @override
  Stream<PixStatusEvent> get statusUpdates => _statusUpdates.stream;

  /// True while the poll timer runs.
  @visibleForTesting
  bool get isPolling => _pollTimer?.isActive ?? false;

  @override
  TaskEither<PixDepositFailure, PixDeposit> newDeposit(
    int amountInCents, {
    String? address,
    Asset asset = Asset.depix,
    String? taxIdNumber,
  }) {
    return TaskEither.tryCatch(() async {
      final core = await _core;
      final dto = await core.pixCreateDeposit(
        amountInCents: BigInt.from(amountInCents),
        assetId: asset.id,
        taxIdNumber: taxIdNumber,
        address: address,
      );
      final deposit = pixDepositFromDto(dto);
      if (deposit == null) {
        throw StateError('unsupported deposit asset ${dto.assetId}');
      }
      _emit(
        PixStatusEvent(
          depositId: deposit.depositId,
          status: DepositStatus.pending,
        ),
      );
      _startPolling();
      return deposit;
    }, (e, _) => _depositFailure(e));
  }

  /// The core tags a deposit request that timed out after it left as
  /// `submissionUnknown`: the deposit may exist on the server.
  static PixDepositFailure _depositFailure(Object e) {
    if (e is CoreError) {
      switch (e.kind) {
        case CoreErrorKind.submissionUnknown:
          return PixDepositFailure(
            PixDepositErrorCode.outcomeUnknown,
            message: e.message,
          );
        case CoreErrorKind.timeout:
          return PixDepositFailure(
            PixDepositErrorCode.timeout,
            message: e.message,
          );
        default:
          break;
      }
    }
    return PixDepositFailure.failed(coreErrorMessage(e));
  }

  @override
  Future<void> resumePolling() async {
    if (_disposed) return;
    try {
      final core = await _core;
      final polled = await core.pixResumePolls();
      if (_disposed || polled == 0) return;
      _startPolling();
      // A deposit paid while the app was away shows up now, not one
      // interval later.
      await _tick();
    } catch (e, st) {
      // The next resume tries again.
      AppLoggerService().caught(_tag, 'deposit polls not resumed', e,
          stackTrace: st);
    }
  }

  @override
  TaskEither<String, Option<PixDeposit>> getDeposit(String depositId) =>
      _guard((core) async {
        final dto = await core.pixGetDeposit(depositId: depositId);
        return Option.fromNullable(dto).flatMap(
          (d) => Option.fromNullable(pixDepositFromDto(d)),
        );
      });

  @override
  TaskEither<String, List<PixDeposit>> getDeposits({int? limit, int? offset}) =>
      _guard((core) async {
        final list = await core.pixListDeposits(limit: limit, offset: offset);
        return list.map(pixDepositFromDto).whereType<PixDeposit>().toList(growable: false);
      });

  @override
  TaskEither<String, List<PixDeposit>> updateDepositDetails(
    List<String> depositIds,
  ) =>
      _guard((core) async {
        final list = await core.pixUpdateDepositDetails(depositIds: depositIds);
        return list.map(pixDepositFromDto).whereType<PixDeposit>().toList(growable: false);
      });

  @override
  TaskEither<String, List<PixDeposit>> getHistory({int? limit, int? offset}) =>
      _guard((core) async {
        final list = await core.pixHistory(limit: limit, offset: offset);
        return list.map(pixDepositFromDto).whereType<PixDeposit>().toList(growable: false);
      });

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    unawaited(
      _core.then((core) => core.pixCancelPolls()).catchError(
        (Object e, StackTrace st) {
          // Disposed: the core stops its polls with the session anyway.
          AppLoggerService().caught(_tag, 'deposit polls not cancelled', e,
              stackTrace: st, level: LogLevel.debug);
        },
      ),
    );
    _statusUpdates.close();
  }

  void _startPolling() {
    if (_disposed || isPolling) return;
    final interval = _pollInterval ??
        Duration(milliseconds: CoreSyncHelpers.instance.pixPollIntervalMs());
    _pollTimer = Timer.periodic(interval, (_) => unawaited(_tick()));
  }

  /// Runs one core poll tick. Stops the timer when the core polls nothing.
  Future<void> _tick() async {
    if (_disposed || _tickRunning) return;
    _tickRunning = true;
    try {
      final core = await _core;
      final events = await core.pixPollTick();
      if (_disposed) return;
      events.map(pixStatusEventFromDto).forEach(_emit);
      if (await core.pixActivePolls() == 0) {
        _pollTimer?.cancel();
        _pollTimer = null;
      }
    } catch (e, st) {
      // A failed tick keeps the timer. The next tick tries again.
      AppLoggerService().caught(_tag, 'deposit poll tick failed', e,
          stackTrace: st);
    } finally {
      _tickRunning = false;
    }
  }

  void _emit(PixStatusEvent event) {
    if (_disposed || _statusUpdates.isClosed) return;
    _statusUpdates.add(event);
  }

  TaskEither<String, T> _guard<T>(Future<T> Function(MoozeCore core) body) =>
      TaskEither.tryCatch(
        () async => body(await _core),
        (e, _) => coreErrorMessage(e),
      );
}
