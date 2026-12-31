import '../enums/address_chain.dart';
import '../enums/address_kind.dart';
import '../enums/address_status.dart';
import 'address_utxo.dart';
import 'wallet_address.dart';

/// Result of an ownership probe for a single address.
///
/// When [isOwned] is false, the other fields carry no meaning.
class AddressMatch {
  final String address;
  final bool isOwned;
  final AddressChain? chain;
  final AddressKind? kind;
  final AddressStatus? status;

  /// The place of the address among those of its [kind].
  final int? derivationIndex;
  final List<AddressUtxo> utxos;

  const AddressMatch({
    required this.address,
    required this.isOwned,
    this.chain,
    this.kind,
    this.status,
    this.derivationIndex,
    this.utxos = const [],
  });

  const AddressMatch.notOwned(this.address)
    : isOwned = false,
      chain = null,
      kind = null,
      status = null,
      derivationIndex = null,
      utxos = const [];

  const AddressMatch.owned({
    required this.address,
    required AddressChain this.chain,
    required AddressStatus this.status,
    this.kind = AddressKind.receive,
    this.derivationIndex,
    this.utxos = const [],
  }) : isOwned = true;

  /// The address found, or null when the wallet does not own it.
  WalletAddress? get found => switch (this) {
    AddressMatch(
      isOwned: true,
      :final chain?,
      :final kind?,
      :final status?,
      :final derivationIndex?,
    ) =>
      WalletAddress(
        address: address,
        chain: chain,
        kind: kind,
        status: status,
        derivationIndex: derivationIndex,
        utxos: utxos,
      ),
    _ => null,
  };

  /// Number of unspent outputs held by this address.
  int get utxoCount => utxos.length;
}
