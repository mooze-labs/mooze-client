import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';

import '../entities/wallet_address.dart';
import '../enums/address_chain.dart';
import '../enums/address_kind.dart';
import '../repositories/address_explorer_repository.dart';

class ListAddresses {
  final AddressExplorerRepository repository;

  const ListAddresses(this.repository);

  TaskEither<WalletError, List<WalletAddress>> call({
    required AddressChain chain,
    required AddressKind kind,
  }) {
    switch (chain) {
      case AddressChain.bitcoin:
        return repository.listBitcoinAddresses(kind);
      case AddressChain.liquid:
        return repository.listLiquidAddresses(kind);
    }
  }
}
