import 'dart:async';

import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';

import 'package:mooze_mobile/features/wallet/domain/repositories/swap_audit_repository.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/platform/broadcast_background_task.dart';

import '../../domain/entities/peg.dart';
import '../../domain/entities/peg_error.dart';
import '../../domain/usecases/peg_orchestrator.dart';
import '../mappers/core_swap_mapper.dart';
import '../services/core_sideswap_session.dart';

/// [PegOrchestrator] backed by mooze-core.
///
/// The core creates the order, stores it under the wallet id, funds it from
/// the wallet (mnemonic from the secure store) and starts tracking it. This
/// class adds what the core does not own: the shared Liquid spend lock for
/// peg-outs and the swap audit row that the home history reads.
class CorePegOrchestrator implements PegOrchestrator {
  CorePegOrchestrator({
    required CoreSideswapSession session,
    required Future<String> walletId,
    SwapAuditRepository? audit,
    LiquidSpendCoordinator? coordinator,
    BroadcastBackgroundTask? backgroundTask,
  })  : _session = session,
        _walletId = walletId,
        _audit = audit,
        _coordinator = coordinator ?? LiquidSpendCoordinator.instance,
        _backgroundTask = backgroundTask ?? BroadcastBackgroundTask.instance;

  final CoreSideswapSession _session;
  final Future<String> _walletId;
  final SwapAuditRepository? _audit;
  final LiquidSpendCoordinator _coordinator;

  /// Keeps iOS from suspending the app while a funding is signed and sent.
  final BroadcastBackgroundTask _backgroundTask;

  @override
  TaskEither<PegError, PegServerLimits> limits() => _guard(
        (core) async => pegLimitsFromDto(await core.pegLimits()),
      );

  @override
  TaskEither<PegError, PegQuote> quote({
    required PegDirection direction,
    required BigInt amountSat,
    int? feeRateSatPerVByte,
    bool drain = false,
  }) =>
      _guard((core) async {
        final dto = await core.pegQuote(
          direction: pegDirectionToDto(direction),
          amountSat: amountSat,
          feeRateSatPerVbyte: feeRateSatPerVByte,
          drain: drain,
        );
        return pegQuoteFromDto(dto);
      });

  @override
  TaskEither<PegError, PegExecution> execute({
    required PegDirection direction,
    required BigInt amountSat,
    int? feeRateSatPerVByte,
    bool drain = false,
    String? externalPayoutAddress,
  }) {
    final external = externalPayoutAddress?.trim();
    if (external != null && external.isNotEmpty && direction.isPegIn) {
      return TaskEither.left(
        const PegWalletFailure('a peg-in pays out to the own wallet only'),
      );
    }
    return _guard((core) async {
      final walletId = await _walletId;
      // The core creates the order, then signs, journals and sends the
      // funding.
      Future<PegExecutionDto> run() => _backgroundTask.run(
            'sideswap:pegFunding',
            () => core.pegExecute(
              walletId: walletId,
              direction: pegDirectionToDto(direction),
              amountSat: amountSat,
              feeRateSatPerVbyte: feeRateSatPerVByte,
              drain: drain,
              externalPayoutAddress:
                  external == null || external.isEmpty ? null : external,
            ),
          );
      final PegExecutionDto dto;
      try {
        // A peg-out spends Liquid UTXOs: hold the lock that the other
        // Liquid spends (sends, asset swaps) use.
        dto = direction.isPegIn
            ? await run()
            : await _coordinator.protect('sideswap:pegOutFunding', run);
      } on TimeoutException catch (e) {
        // A Dart timeout says nothing of the funding: never a failure.
        throw PegUnknownOutcome(stage: 'execute', detail: '$e');
      }
      final execution = pegExecutionFromDto(dto);
      await _recordAudit(execution.order, amountSat);
      return execution;
    });
  }

  @override
  TaskEither<PegError, List<StoredPeg>> storedPegs() => TaskEither.tryCatch(
        () async {
          // Storage only: no SideSwap connection needed.
          final core = await _session.core;
          final records = await core.pegList(walletId: await _walletId);
          return records.map(storedPegFromDto).toList(growable: false);
        },
        (e, _) => pegErrorFromCore(e),
      );

  Future<void> _recordAudit(PegOrder order, BigInt amountSat) async {
    final audit = _audit;
    if (audit == null) return;
    try {
      await audit.recordPending(
        provider: 'sideswap',
        direction: order.direction.auditDirection,
        sendAsset: order.direction.isPegIn ? 'BTC' : 'LBTC',
        receiveAsset: order.direction.isPegIn ? 'LBTC' : 'BTC',
        sendAmount: amountSat,
        receiveAmount: amountSat,
        metadata: {
          'orderId': order.orderId,
          'depositAddress': order.depositAddress,
          'payoutAddress': order.payoutAddress,
        },
      );
    } catch (e, st) {
      // History annotation is never worth failing a peg over: the peg is
      // executed, and the core keeps the order.
      AppLoggerService().caught('PegOrchestrator', 'peg audit not recorded', e,
          stackTrace: st);
    }
  }

  TaskEither<PegError, T> _guard<T>(Future<T> Function(MoozeCore core) body) =>
      TaskEither.tryCatch(
        () async => body(await _session.connected()),
        (e, _) => pegErrorFromCore(e),
      );
}

/// The stable code that mooze-app puts at the start of a peg error:
/// `peg <code>` or `peg <code>: <detail for the logs>` (`peg_app_error`,
/// pinned by a test of mooze-app).
final RegExp _pegCode = RegExp(r'^peg ([a-z_]+)(?::|$)');

/// The minimum of a `below_minimum` peg error.
final RegExp _pegMinimum = RegExp(r'minimum_sat=(\d+)');

/// The amount of a `below_minimum` peg error.
final RegExp _pegActual = RegExp(r'actual_sat=(\d+)');

/// Maps a bridge error to the [PegError] the UI shows.
///
/// The variant comes from the kind and the code of the core, never from
/// its text; the text stays in the variant for the logs.
PegError pegErrorFromCore(Object error) {
  if (error is PegError) return error;
  if (error is LiquidSpendLockTimeout) return PegWalletBusy(error.toString());
  if (error is CoreError) {
    final message = error.message;
    switch (error.kind) {
      case CoreErrorKind.timeout || CoreErrorKind.submissionUnknown:
        return PegUnknownOutcome(stage: 'core', detail: message);
      case CoreErrorKind.pegAddressMismatch:
        return const PegAddressMismatch();
      default:
        break;
    }
    final code = _pegCode.firstMatch(message)?.group(1);
    return switch (code) {
      'below_minimum' => _belowMinimum(message),
      'insufficient_funds' => PegInsufficientFunds(message),
      'provider_rejected' => PegProviderRejected(message),
      'order_not_found' => PegOrderNotFound(message),
      'transport_failure' => PegTransportFailure(message),
      'wallet_failure' => PegWalletFailure(message),
      'wallet_busy' => PegWalletBusy(message),
      'unknown_outcome' => PegUnknownOutcome(stage: 'core', detail: message),
      'invalid_payout_address' => const PegInvalidPayoutAddress(),
      'address_mismatch' => const PegAddressMismatch(),
      _ => PegCoreFailure(message),
    };
  }
  return PegCoreFailure(error.toString());
}

PegError _belowMinimum(String message) {
  int? read(RegExp field) =>
      int.tryParse(field.firstMatch(message)?.group(1) ?? '');
  final minimum = read(_pegMinimum);
  if (minimum == null) return PegCoreFailure(message);
  return PegBelowMinimum(minimumSat: minimum, actualSat: read(_pegActual) ?? 0);
}
