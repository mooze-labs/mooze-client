import 'package:mooze_mobile/shared/entities/asset.dart';
import '../enums/blockchain.dart';

enum TransactionType { send, receive, swap, redeposit, submarine, unknown }

/// [replaced]: another transaction spent its coins, such as a fee bump of
/// it. It moved no money.
enum TransactionStatus { pending, confirmed, failed, refundable, replaced }

class Transaction {
  final String id;
  final BigInt amount;
  final Blockchain blockchain;
  final Asset asset;
  final TransactionType type;
  final TransactionStatus status;
  final DateTime createdAt;
  final Asset? fromAsset;
  final Asset? toAsset;
  final BigInt? sentAmount;
  final BigInt? receivedAmount;
  final String? sendTxId;
  final String? receiveTxId;
  final Blockchain? sendBlockchain;
  final Blockchain? receiveBlockchain;
  final int? confirmationHeight;

  /// Blocks on top of the transaction, its own included, as the core counts
  /// them from the chain tip: 0 while unconfirmed, and no more than the
  /// depth the core treats as settled (6 on Bitcoin, 2 on Liquid). Null when
  /// unknown, such as on a swap built from two transactions.
  final int? confirmations;
  final String? preimage;
  final String? blockchainUrl;
  final String? destination;
  final BigInt? feesSat;

  Transaction({
    required this.id,
    required this.amount,
    required this.blockchain,
    required this.asset,
    required this.type,
    required this.status,
    required this.createdAt,
    this.fromAsset,
    this.toAsset,
    this.sentAmount,
    this.receivedAmount,
    this.sendTxId,
    this.receiveTxId,
    this.sendBlockchain,
    this.receiveBlockchain,
    this.confirmationHeight,
    this.confirmations,
    this.preimage,
    this.blockchainUrl,
    this.destination,
    this.feesSat,
  });

  @override
  String toString() {
    return 'Transaction{id: $id, amount: $amount, blockchain: $blockchain, asset: $asset, type: $type, status: $status, createdAt: $createdAt, fromAsset: $fromAsset, toAsset: $toAsset, sentAmount: $sentAmount, receivedAmount: $receivedAmount, sendTxId: $sendTxId, receiveTxId: $receiveTxId, sendBlockchain: $sendBlockchain, receiveBlockchain: $receiveBlockchain, confirmationHeight: $confirmationHeight, confirmations: $confirmations, preimage: $preimage, blockchainUrl: $blockchainUrl, destination: $destination, feesSat: $feesSat}';
  }
}
