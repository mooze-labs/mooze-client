import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/address_explorer/domain/entities/wallet_address.dart';
import 'package:mooze_mobile/features/address_explorer/domain/enums/address_chain.dart';
import 'package:mooze_mobile/features/address_explorer/domain/enums/address_kind.dart';
import 'package:mooze_mobile/features/address_explorer/presentation/controllers/address_list_view.dart';
import 'package:mooze_mobile/features/address_explorer/presentation/providers/address_explorer_repository_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';

/// What the user chose to see of each chain. Only the kind of address asks
/// the wallet again: the filter and the page run on the loaded list.
final addressListViewProvider = StateProvider.autoDispose
    .family<AddressListView, AddressChain>((ref, _) => const AddressListView());

/// Every address of one kind of a chain, by index.
final addressListProvider = FutureProvider.autoDispose
    .family<List<WalletAddress>, ({AddressChain chain, AddressKind kind})>((
      ref,
      key,
    ) async {
      final useCaseEither = await ref.watch(
        listAddressesUseCaseProvider.future,
      );
      return useCaseEither.match(
        (err) => throw WalletError(WalletErrorType.sdkError, err),
        (useCase) async {
          final result = await useCase
              .call(chain: key.chain, kind: key.kind)
              .run();
          return result.match(
            (failure) => throw failure,
            (addresses) => addresses,
          );
        },
      );
    });
