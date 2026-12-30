import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/domain/entities/chain.dart' show AppNetwork;
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';

import '../support/fake_cross_chain.dart';

void main() {
  ProviderContainer containerWith(FakeCrossChainRepository repository) {
    final container = ProviderContainer(
      overrides: [
        appNetworkProvider.overrideWithValue(AppNetwork.mainnet),
        crossChainRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  int permissionChecks(FakeCrossChainRepository repository) =>
      repository.calls.where((c) => c == 'canCreateTransfers').length;

  testWidgets(
    'should offer the networks again when a failure at start passes',
    (tester) async {
      final repository = FakeCrossChainRepository()
        ..permission = const Left(
          CrossChainFailure(CrossChainErrorCode.network),
        );
      final container = containerWith(repository);

      expect(await container.read(crossChainNetworksProvider.future), isEmpty);

      repository.permission = const Right(true);
      await tester.pump(crossChainNetworksRetryDelay);

      expect(await container.read(crossChainNetworksProvider.future), [
        tronInfo,
        solanaInfo,
      ]);
      expect(permissionChecks(repository), 2);
    },
  );

  testWidgets('should keep the feature hidden when the location is refused', (
    tester,
  ) async {
    final repository = FakeCrossChainRepository()
      ..permission = const Left(
        CrossChainFailure(CrossChainErrorCode.regionBlocked),
      );
    final container = containerWith(repository);

    expect(await container.read(crossChainNetworksProvider.future), isEmpty);
    await tester.pump(crossChainNetworksRetryDelay * 3);
    expect(await container.read(crossChainNetworksProvider.future), isEmpty);
    expect(permissionChecks(repository), 1, reason: 'no retry');
  });

  testWidgets('should ask again when the network list fails for a while', (
    tester,
  ) async {
    final repository = FakeCrossChainRepository()
      ..networkList = const Left(
        CrossChainFailure(CrossChainErrorCode.timeout),
      );
    final container = containerWith(repository);

    expect(await container.read(crossChainNetworksProvider.future), isEmpty);
    repository.networkList = const Right([tronInfo]);
    await tester.pump(crossChainNetworksRetryDelay);
    expect(await container.read(crossChainNetworksProvider.future), [tronInfo]);
  });

  test('should hide a refused route and ask nothing again', () async {
    final repository = FakeCrossChainRepository();
    final container = containerWith(repository);
    final lists = <Object?>[];
    container.listen(
      crossChainNetworksProvider,
      (_, next) => lists.add(next.valueOrNull),
    );
    await container.read(crossChainNetworksProvider.future);
    final asked = repository.calls.length;
    lists.clear();

    container.read(crossChainRefusedRoutesProvider.notifier).state = {tronInfo};
    expect(await container.read(crossChainNetworksProvider.future), [
      solanaInfo,
    ]);

    // An open screen always has a list to show.
    expect(lists, isNot(contains(null)));
    expect(repository.calls, hasLength(asked));
  });

  test('should treat only passing failures as transient', () {
    const transient = {
      CrossChainErrorCode.network,
      CrossChainErrorCode.timeout,
      CrossChainErrorCode.unavailable,
      CrossChainErrorCode.temporarilyUnavailable,
      CrossChainErrorCode.pairUnavailable,
      CrossChainErrorCode.creationInProgress,
      CrossChainErrorCode.rateLimited,
      CrossChainErrorCode.session,
      CrossChainErrorCode.notConnected,
      CrossChainErrorCode.unexpected,
    };
    for (final code in CrossChainErrorCode.values) {
      expect(
        crossChainFailureIsTransient(code),
        transient.contains(code),
        reason: code.name,
      );
    }
  });
}
