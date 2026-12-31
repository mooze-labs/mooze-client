import 'package:flutter/foundation.dart';
import 'package:mooze_mobile/features/address_explorer/domain/entities/wallet_address.dart';
import 'package:mooze_mobile/features/address_explorer/domain/enums/address_kind.dart';

/// Addresses a page shows, and that "load more" adds.
const int kAddressPageSize = 50;

/// Which addresses of the list show.
enum AddressListFilter {
  all,
  used,
  unused,
  withUtxos;

  bool matches(WalletAddress address) => switch (this) {
    all => true,
    used => address.isUsed,
    unused => address.isUnused,
    withUtxos => address.utxos.isNotEmpty,
  };
}

/// What the user chose to see of the addresses of a chain: a kind, a filter
/// over all of them, and how many of the ones that match. Another kind or
/// filter starts from the first page.
@immutable
class AddressListView {
  const AddressListView({
    this.kind = AddressKind.receive,
    this.filter = AddressListFilter.all,
    this.shown = kAddressPageSize,
  });

  final AddressKind kind;
  final AddressListFilter filter;
  final int shown;

  AddressListView withKind(AddressKind kind) =>
      AddressListView(kind: kind, filter: filter);

  AddressListView withFilter(AddressListFilter filter) =>
      AddressListView(kind: kind, filter: filter);

  AddressListView withMore() => AddressListView(
    kind: kind,
    filter: filter,
    shown: shown + kAddressPageSize,
  );
}
