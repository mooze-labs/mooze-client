import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show moozeCoreProvider;
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/domain/entities/chain.dart' show AppNetwork;
import 'package:mooze_mobile/features/cross_chain/data/core_cross_chain_address_rules.dart';
import 'package:mooze_mobile/features/cross_chain/data/core_cross_chain_tracker.dart';
import 'package:mooze_mobile/features/cross_chain/data/repositories/core_cross_chain_repository.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_dev_samples.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_preview_data.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_quote.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/send/cross_chain_send_providers.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';

import '../../../support/fake_mooze_core.dart';
import '../support/fake_cross_chain.dart';

void main() {
  late FakeMoozeCore core;

  ProviderContainer container({AppNetwork network = AppNetwork.mainnet}) {
    final c = ProviderContainer(
      overrides: [
        moozeCoreProvider.overrideWith((ref) async => core),
        walletIdProvider.overrideWith((ref) async => 'wallet-1'),
        appNetworkProvider.overrideWithValue(network),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    core = FakeMoozeCore()
      ..returns<bool>(#sideshiftPermissions, true)
      ..returns<List<CrossChainNetworkDto>>(#sideshiftNetworks, const [
        CrossChainNetworkDto(
          coin: StableCoinDto.usdt,
          network: StableNetworkDto.tron,
          displayName: 'TRON',
          tokenStandard: 'TRC-20',
          needsMemo: false,
        ),
      ]);
  });

  test('the networks come from the core on mainnet', () async {
    final c = container();
    expect(await c.read(crossChainNetworksProvider.future), [tronInfo]);
    expect(core.count(#sideshiftPermissions), 1);
  });

  test('a test network asks the core nothing', () async {
    final c = container(network: AppNetwork.testnet);
    expect(await c.read(crossChainNetworksProvider.future), isEmpty);
    expect(core.calls, isEmpty);
  });

  test('a refused location hides the feature', () async {
    core.returns<bool>(#sideshiftPermissions, false);
    final c = container();
    expect(await c.read(crossChainNetworksProvider.future), isEmpty);
    expect(core.count(#sideshiftNetworks), 0);
  });

  test('the rules and the tracker run over the core', () async {
    final c = container();
    expect(
      c.read(crossChainAddressRulesProvider),
      isA<CoreCrossChainAddressRules>(),
    );
    expect(
      await c.read(crossChainTrackerProvider.future),
      isA<CoreCrossChainTracker>(),
    );
  });

  group('the demo of the developer screen', () {
    void demo(ProviderContainer c, bool on) =>
        c.read(crossChainDemoProvider.notifier).state = on;

    test('runs on the fakes of the preview on any network, with 1,000 USDT, '
        'and asks the core nothing', () async {
      final c = container(network: AppNetwork.testnet);
      expect(c.read(crossChainOnNetworkProvider), isFalse);

      demo(c, true);

      expect(c.read(crossChainOnNetworkProvider), isTrue);
      expect(
        c.read(crossChainRepositoryProvider),
        isA<PreviewCrossChainRepository>(),
      );
      expect(
        await c.read(crossChainTrackerProvider.future),
        isA<PreviewCrossChainTracker>(),
      );
      expect(await c.read(crossChainNetworksProvider.future), previewRoutes);
      final balance = c.listen(crossChainUsdtBalanceProvider, (_, _) {});
      expect(
        await c.read(crossChainUsdtBalanceProvider.future),
        1000 * 100000000,
      );
      balance.close();
      expect(core.calls, isEmpty);
    });

    test('once stopped, gives the core back', () async {
      final c = container();
      demo(c, true);
      await c.read(crossChainTrackerProvider.future);

      demo(c, false);

      expect(
        c.read(crossChainRepositoryProvider),
        isA<CoreCrossChainRepository>(),
      );
      expect(
        await c.read(crossChainTrackerProvider.future),
        isA<CoreCrossChainTracker>(),
      );
      expect(await c.read(crossChainNetworksProvider.future), [tronInfo]);
    });

    test('keeps its transfers when it stops and starts again', () async {
      final c = container();
      demo(c, true);
      final made = await c
          .read(crossChainRepositoryProvider)
          .executeSend(
            const CrossChainSendRequest(
              quoteId: 'q-1',
              network: CrossChainNetwork.tron,
              destination: tronAddress,
              depositUnits: 10000000000,
              maxFeeSat: 100,
            ),
          )
          .run();
      final id = made.getOrElse((f) => throw f).transfer.id;

      demo(c, false);
      await c.read(crossChainTrackerProvider.future);
      demo(c, true);

      final tracker = await c.read(crossChainTrackerProvider.future);
      expect(tracker.current.map((t) => t.id), [id]);
    });
  });
}
