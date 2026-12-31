/// What identifies an operation already made, for the support of the
/// company that ran it.
///
/// Only data of the operation itself, which the company already has or can
/// read on the blockchain. A recovery phrase, a PIN or a key never goes in.
class SupportCase {
  const SupportCase({
    this.txid,
    this.address,
    this.orderId,
    this.quoteId,
    this.sent,
    this.received,
    this.date,
  });

  /// The transaction of the wallet that paid the operation.
  final String? txid;

  /// The address of the company that received the deposit.
  final String? address;

  /// The SideSwap order of a peg.
  final String? orderId;

  /// The SideSwap quote that a swap accepted.
  final String? quoteId;

  /// Tickers of the assets given and received.
  final String? sent;
  final String? received;

  final DateTime? date;

  /// Nothing the support could find the operation with.
  bool get isEmpty =>
      [txid, address, orderId, quoteId].every((id) => (id ?? '').isEmpty);
}
