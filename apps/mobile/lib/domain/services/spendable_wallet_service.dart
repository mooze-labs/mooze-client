import 'package:fpdart/fpdart.dart';

import '../entities/broadcast_result.dart';
import '../entities/fee_estimate.dart';
import '../entities/receive_address.dart';
import '../entities/send_draft.dart';
import '../entities/send_request.dart';
import '../failures/failure.dart';

/// On-chain "send + receive" capability mixed onto a [WalletService] when the
/// underlying SDK supports building, signing, and broadcasting transactions.
///
/// Both `BitcoinWalletService` and `LiquidWalletService` extend this. The
/// `LightningWalletService` does NOT — Lightning has different semantics
/// (no fee-rate, prepared payment token), captured by
/// [SpendableLightningService] below.
///
/// Single-write rule: every successful `broadcast()` MUST hand the resulting
/// transaction to the orchestrator's tx pipeline via the same path the
/// per-service `transactions` stream uses. Implementations achieve this by
/// emitting a `TransactionEvent` synthetically right after the broadcast
/// succeeds, which the orchestrator then upserts into the store before
/// republishing. Bypassing the orchestrator is a migration violation.
abstract interface class SpendableWalletService {
  /// Estimate the fee for a hypothetical transaction. Pure: does not build,
  /// does not sign, does not broadcast.
  Future<Either<ServiceFailure, FeeEstimate>> estimateFee(SendRequest request);

  /// Derive the next unused receive address (on-chain) — the service is
  /// responsible for advancing its receive-index pointer.
  Future<Either<ServiceFailure, ReceiveAddress>> nextReceiveAddress({
    String? assetId,
    String? label,
  });

  /// Builds [request] for review. The core keeps the unsigned transaction,
  /// for ten minutes, until [sendDraft] signs it. The draft's amount and
  /// fee are those of that transaction.
  Future<Either<ServiceFailure, SendDraft>> prepareSendDraft(
    SendRequest request,
  );

  /// Signs and broadcasts the draft [draftId] exactly as it was built: same
  /// coins, same amount, same fee. Returns once the tx has been accepted by
  /// the network mempool.
  ///
  /// Fails with [ServiceFailureKind.draftStale], before signing, when the
  /// draft can no longer be signed as reviewed, and with
  /// [ServiceFailureKind.submissionUnknown] when the broadcast's outcome is
  /// unknown.
  Future<Either<ServiceFailure, BroadcastResult>> sendDraft(String draftId);

  /// Builds, signs and broadcasts [request], and refuses, before signing,
  /// a fee above [maxFeeSat] ([ServiceFailureKind.feeLimitExceeded]). A
  /// broadcast whose outcome is unknown fails with
  /// [ServiceFailureKind.submissionUnknown].
  Future<Either<ServiceFailure, BroadcastResult>> sendOnchainBounded(
    SendRequest request, {
    required int maxFeeSat,
  });
}

/// Min/max payment range exposed by the LSP for off-chain payments.
class LightningPaymentLimits {
  const LightningPaymentLimits({
    required this.minSendSat,
    required this.maxSendSat,
    required this.minReceiveSat,
    required this.maxReceiveSat,
  });
  final int minSendSat;
  final int maxSendSat;
  final int minReceiveSat;
  final int maxReceiveSat;
}

/// Min/max range for swap-based onchain payments under the Lightning service
/// (e.g. Breez Liquid's "send onchain via swap" path).
class OnchainPaymentLimits {
  const OnchainPaymentLimits({
    required this.minSendSat,
    required this.maxSendSat,
    required this.minReceiveSat,
    required this.maxReceiveSat,
  });
  final int minSendSat;
  final int maxSendSat;
  final int minReceiveSat;
  final int maxReceiveSat;
}
