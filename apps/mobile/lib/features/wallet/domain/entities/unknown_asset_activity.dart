/// A transfer of a Liquid asset Mooze does not know.
///
/// It is never a money row: no ticker, no fiat value, no conversion. The
/// history shows it as an unknown asset, by the start of its id, in the raw
/// units the chain reports.
class UnknownAssetActivity {
  const UnknownAssetActivity({
    required this.id,
    required this.assetId,
    required this.amount,
    required this.incoming,
    required this.pending,
    required this.timestamp,
  });

  final String id;
  final String assetId;

  /// Raw units, as the chain reports them. Mooze does not know the
  /// precision of the asset.
  final BigInt amount;
  final bool incoming;
  final bool pending;
  final DateTime timestamp;

  /// The start of the asset id, enough to tell assets apart.
  String get assetIdPrefix =>
      assetId.length > 8 ? assetId.substring(0, 8) : assetId;
}
