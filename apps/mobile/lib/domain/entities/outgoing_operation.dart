import 'chain.dart';

/// What an outgoing operation does.
enum OperationKind { btcSend, liquidSend, assetSwap, pegIn, pegOut }

/// Where an outgoing operation stands, as the core's journal records it.
enum OperationState {
  preparing,
  signed,
  submitting,
  submitted,
  succeeded,

  /// The broadcast may or may not have reached the network. Never "failed".
  unknown,

  /// Proven not sent: a new send of it is safe.
  notSent,
  replaced,
  failedBeforeSubmit,
  rejected,
}

/// A send, swap or peg as the core's write-ahead journal records it.
class OutgoingOperation {
  const OutgoingOperation({
    required this.localId,
    required this.kind,
    required this.wallet,
    required this.state,
    required this.blocksWallet,
    required this.createdAt,
    required this.destination,
    required this.amountSat,
    required this.feeSat,
    this.assetId,
    this.txid,
    this.lastCheckedAt,
    this.detail,
  });

  final String localId;
  final OperationKind kind;

  /// The wallet whose coins it spends.
  final ChainId wallet;
  final OperationState state;

  /// While true, no new send, swap or peg may spend from [wallet]: it
  /// could spend the same coins twice.
  final bool blocksWallet;
  final DateTime createdAt;
  final String destination;
  final String? assetId;
  final int amountSat;
  final int feeSat;
  final String? txid;
  final DateTime? lastCheckedAt;
  final String? detail;

  /// The core still has to settle it.
  bool get needsCheck => switch (state) {
    OperationState.signed ||
    OperationState.submitting ||
    OperationState.submitted ||
    OperationState.unknown ||
    OperationState.rejected => true,
    _ => false,
  };

  /// The outcome is not known yet; the user must not send it again.
  bool get outcomeUnknown =>
      state == OperationState.unknown ||
      state == OperationState.signed ||
      state == OperationState.submitting;
}
