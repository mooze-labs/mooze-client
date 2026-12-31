import 'chain.dart';

/// What an outgoing operation does. [btcFeeBump] replaces a Bitcoin send
/// with one that pays a higher fee from the same coins.
enum OperationKind { btcSend, liquidSend, assetSwap, pegIn, pegOut, btcFeeBump }

/// A kind of new spend from a wallet.
///
/// While the outcome of an operation is unknown, the user must not start
/// another one of the same kind from the same wallet: it could pay the same
/// thing twice. Other kinds go on, and the core never spends the coins of
/// that operation for them.
enum SpendKind {
  /// A send of any asset, and "Speed up", which replaces a send.
  send,

  /// The DePix deposit of a Pix withdrawal.
  pixWithdrawal,

  /// The USDT deposit of a cross-chain transfer (SideShift).
  crossChain,
  swap,
  pegIn,
  pegOut,
}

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
    required this.blocks,
    required this.createdAt,
    required this.destination,
    required this.amountSat,
    required this.feeSat,
    this.assetId,
    this.txid,
    this.replacesTxid,
    this.quoteId,
    this.lastCheckedAt,
    this.detail,
  });

  final String localId;
  final OperationKind kind;

  /// The wallet whose coins it spends.
  final ChainId wallet;
  final OperationState state;

  /// The kinds of new spend from [wallet] it blocks while its outcome is
  /// unknown. Empty once the outcome is known.
  final Set<SpendKind> blocks;
  final DateTime createdAt;
  final String destination;
  final String? assetId;
  final int amountSat;
  final int feeSat;
  final String? txid;

  /// For a fee bump: the transaction it replaces.
  final String? replacesTxid;

  /// For a swap: the SideSwap quote it accepted, which its support asks for.
  final String? quoteId;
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
