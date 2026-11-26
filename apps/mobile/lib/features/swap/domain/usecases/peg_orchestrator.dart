import 'package:fpdart/fpdart.dart';

import '../entities/peg.dart';
import '../entities/peg_error.dart';

/// What the user is shown before confirming a peg.
class PegQuote {
  const PegQuote({
    required this.direction,
    required this.amountSat,
    required this.networkFeeSat,
    required this.serviceFeeSat,
    required this.minimumSat,
  });

  final PegDirection direction;

  /// Gross amount the user is committing.
  final BigInt amountSat;

  /// On-chain fee for the funding transaction.
  final BigInt networkFeeSat;

  /// SideSwap's percentage cut.
  final BigInt serviceFeeSat;

  final BigInt minimumSat;

  BigInt get totalFeeSat => networkFeeSat + serviceFeeSat;

  BigInt get estimatedReceiveSat {
    final net = amountSat - totalFeeSat;
    return net > BigInt.zero ? net : BigInt.zero;
  }
}

/// Result of a funded peg.
class PegExecution {
  const PegExecution({
    required this.order,
    required this.fundingTxId,
    this.outcomeUnknown = false,
  });
  final PegOrder order;
  final String fundingTxId;

  /// The broadcast of the funding got no answer that settles it: it may
  /// be on the network. The order stays pending and tracked. Never fund it
  /// again.
  final bool outcomeUnknown;
}

/// Where a stored peg order stands.
enum StoredPegStatus { pending, completed, failed, insufficientAmount }

/// A peg order as the core stored it for the wallet.
class StoredPeg {
  const StoredPeg({
    required this.orderId,
    required this.direction,
    required this.amountSat,
    required this.createdAt,
    required this.status,
    this.fundingTxId,
    this.payoutTxId,
    this.errorMessage,
  });

  final String orderId;
  final PegDirection direction;
  final BigInt amountSat;
  final DateTime createdAt;
  final StoredPegStatus status;
  final String? fundingTxId;

  /// The SideSwap payout, once the order completed.
  final String? payoutTxId;
  final String? errorMessage;
}

/// Drives a peg from quote through funding.
abstract class PegOrchestrator {
  /// Minimums and fee percentages (`server_status`). No maximum exists.
  TaskEither<PegError, PegServerLimits> limits();

  /// Prices a peg without creating an order.
  TaskEither<PegError, PegQuote> quote({
    required PegDirection direction,
    required BigInt amountSat,
    int? feeRateSatPerVByte,
    bool drain = false,
  });

  /// Creates the order, records it, funds it from the wallet and starts
  /// tracking it. [externalPayoutAddress] is allowed only for peg-outs.
  TaskEither<PegError, PegExecution> execute({
    required PegDirection direction,
    required BigInt amountSat,
    int? feeRateSatPerVByte,
    bool drain = false,
    String? externalPayoutAddress,
  });

  /// The peg orders stored for the wallet, oldest first. The core records
  /// an order before any of its funding goes out.
  TaskEither<PegError, List<StoredPeg>> storedPegs();
}
