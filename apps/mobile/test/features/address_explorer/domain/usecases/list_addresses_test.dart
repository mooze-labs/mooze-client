import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/features/address_explorer/domain/entities/wallet_address.dart';
import 'package:mooze_mobile/features/address_explorer/domain/enums/address_chain.dart';
import 'package:mooze_mobile/features/address_explorer/domain/enums/address_kind.dart';
import 'package:mooze_mobile/features/address_explorer/domain/enums/address_status.dart';
import 'package:mooze_mobile/features/address_explorer/domain/repositories/address_explorer_repository.dart';
import 'package:mooze_mobile/features/address_explorer/domain/usecases/list_addresses.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';

class _MockRepository extends Mock implements AddressExplorerRepository {}

void main() {
  late _MockRepository repo;
  late ListAddresses useCase;

  setUp(() {
    repo = _MockRepository();
    useCase = ListAddresses(repo);
  });

  WalletAddress addr(int i, AddressChain chain) => WalletAddress(
        address: 'addr-$i',
        chain: chain,
        status: AddressStatus.unused,
        derivationIndex: i,
      );

  test('asks the repository of the chain for the kind', () async {
    final bitcoin = [addr(0, AddressChain.bitcoin)];
    final liquid = [addr(0, AddressChain.liquid)];
    when(
      () => repo.listBitcoinAddresses(AddressKind.receive),
    ).thenAnswer((_) => TaskEither.right(bitcoin));
    when(
      () => repo.listLiquidAddresses(AddressKind.change),
    ).thenAnswer((_) => TaskEither.right(liquid));

    final receive = await useCase
        .call(chain: AddressChain.bitcoin, kind: AddressKind.receive)
        .run();
    final change = await useCase
        .call(chain: AddressChain.liquid, kind: AddressKind.change)
        .run();

    expect(receive.toNullable(), bitcoin);
    expect(change.toNullable(), liquid);
  });

  test('propagates failures from the repository', () async {
    when(() => repo.listBitcoinAddresses(AddressKind.receive)).thenAnswer(
      (_) => TaskEither.left(const WalletError(WalletErrorType.sdkError)),
    );

    final result = await useCase
        .call(chain: AddressChain.bitcoin, kind: AddressKind.receive)
        .run();

    expect(result.isLeft(), true);
  });
}
