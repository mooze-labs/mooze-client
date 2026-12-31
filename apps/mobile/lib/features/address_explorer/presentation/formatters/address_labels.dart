import 'package:mooze_mobile/features/address_explorer/domain/entities.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

String addressKindLabel(AppLocalizations t, AddressKind kind) => switch (kind) {
  AddressKind.receive => t.address_explorer_kind_receive,
  AddressKind.change => t.address_explorer_kind_change,
};

/// Where [address] is in the wallet: its chain and its index, and that it
/// takes change, as the change addresses have indexes of their own.
String addressPlaceLabel(AppLocalizations t, WalletAddress address) {
  final chain = switch (address.chain) {
    AddressChain.bitcoin => t.address_explorer_tab_onchain,
    AddressChain.liquid => t.address_explorer_tab_liquid,
  };
  return t.address_explorer_search_match_at_index(
    address.kind == AddressKind.receive
        ? chain
        : '$chain · ${addressKindLabel(t, address.kind)}',
    address.derivationIndex,
  );
}
