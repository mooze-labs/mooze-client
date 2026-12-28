/// Why the wallet does not bump the fee of a Bitcoin send.
enum FeeBumpRefusal {
  /// The wallet holds no live transaction with that id: unknown, or
  /// already replaced.
  notFound,

  /// The transaction is in a block.
  confirmed,

  /// The transaction does not signal that it may be replaced (BIP125).
  notReplaceable,

  /// The transaction spends a coin of another wallet.
  notOutgoing,

  /// The transaction funds a peg-in, whose order records its txid.
  pegFunding,

  /// The transaction pays a SideShift shift, which takes one deposit and
  /// records its txid.
  sideshiftDeposit,

  /// Another transaction of the wallet spends one of its outputs, such as a
  /// later send from its change: a bump would cancel that one.
  hasDescendants,

  /// A payment of this wallet has an unknown outcome: no new spend until
  /// it is settled.
  operationPending,

  /// No output returns change: nothing pays the extra fee.
  noChange,

  /// The change cannot pay the fee at the rate asked.
  changeTooSmall,

  /// The rate does not beat the transaction's own by the relay increment.
  rateTooLow,

  /// A reason this app version does not know.
  other;

  /// The refusal whose core code is [code], such as `no_change`.
  static FeeBumpRefusal fromCode(String code) => switch (code) {
    'not_found' => notFound,
    'confirmed' => confirmed,
    'not_replaceable' => notReplaceable,
    'not_outgoing' => notOutgoing,
    'peg_funding' => pegFunding,
    'sideshift_deposit' => sideshiftDeposit,
    'has_descendants' => hasDescendants,
    'operation_pending' => operationPending,
    'no_change' => noChange,
    'change_too_small' => changeTooSmall,
    'rate_too_low' => rateTooLow,
    _ => other,
  };
}

/// What a fee bump of one unconfirmed Bitcoin send starts from.
class FeeBumpQuote {
  const FeeBumpQuote({
    required this.txid,
    required this.destination,
    required this.amountSat,
    required this.feeSat,
    required this.vsize,
    required this.feeRateSatPerVByte,
    required this.minFeeRateSatPerVByte,
    required this.changeSat,
    this.maxFeeRateSatPerVByte,
  });

  final String txid;

  /// The address of the first recipient.
  final String destination;

  /// What the recipients receive. A bump keeps it.
  final int amountSat;
  final int feeSat;
  final int vsize;
  final double feeRateSatPerVByte;

  /// The lowest rate a bump may pay, in tenths of a sat/vB.
  final double minFeeRateSatPerVByte;

  /// The change the extra fee comes from; 0 without change.
  final int changeSat;

  /// The highest rate the change can pay; `null` without change.
  final double? maxFeeRateSatPerVByte;

  /// Whether the change can pay a bump at all.
  bool get canBump {
    final max = maxFeeRateSatPerVByte;
    return changeSat > 0 && max != null && max >= minFeeRateSatPerVByte;
  }
}

/// A fee bump built for review. The core keeps the unsigned transaction,
/// and confirming [draftId] signs that transaction and no other.
class FeeBumpDraft {
  const FeeBumpDraft({
    required this.draftId,
    required this.replacesTxid,
    required this.destination,
    required this.amountSat,
    required this.originalFeeSat,
    required this.feeSat,
    required this.feeRateSatPerVByte,
    required this.inputs,
    required this.expiresAt,
  });

  final String draftId;

  /// The transaction the bump replaces.
  final String replacesTxid;
  final String destination;

  /// What the recipients receive: the same as before the bump.
  final int amountSat;

  /// The fee of the transaction it replaces.
  final int originalFeeSat;

  /// The fee of the bump, read from the built transaction.
  final int feeSat;
  final double feeRateSatPerVByte;

  /// The coins it spends, as `txid:vout`: those of the transaction it
  /// replaces.
  final List<String> inputs;

  /// After this the draft can no longer be confirmed.
  final DateTime expiresAt;

  /// What the bump pays on top of the fee already offered.
  int get extraFeeSat => feeSat - originalFeeSat;
}
