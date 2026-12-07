import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/receive/cross_chain_receive_controller.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/receive/cross_chain_receive_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/entry/cross_chain_receive_options.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_coin_mark.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/asset_selector_receive.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/network_selector.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

void main() {
  const allRoutes = [tronInfo, solanaInfo, usdcBaseInfo, usdcStellarInfo];

  Future<TestApp> pumpOptions(
    WidgetTester tester, {
    Asset asset = Asset.usdt,
    List<CrossChainNetworkInfo> routes = allRoutes,
  }) async {
    final repository = FakeCrossChainRepository()..networkList = Right(routes);
    final app = await pumpApp(
      tester,
      overrides: [
        ...trackingOverrides(
          repository: repository,
          tracker: FakeCrossChainTracker(),
        ),
        selectedReceiveAssetProvider.overrideWith((ref) => asset),
      ],
      stubs: [CrossChainPaths.receive],
      home: const Scaffold(
        body: Column(children: [NetworkSelector(), CrossChainReceiveOptions()]),
      ),
    );
    await app.settle(tester);
    return app;
  }

  final card = find.byKey(const ValueKey('cross_chain_receive_other_card'));

  testWidgets('should show one card with three networks and both coins', (
    tester,
  ) async {
    await pumpOptions(tester);

    expect(card, findsOneWidget);
    expect(find.text('Receber de outra rede'), findsOneWidget);
    // Four networks offered: three named, then "e mais".
    expect(find.text('TRON, Solana, Base e mais'), findsOneWidget);
    expect(find.byIcon(Icons.language_rounded), findsOneWidget);
    expect(find.byType(CrossChainCoinMark), findsNWidgets(2));
    // No per-network buttons any more: the steps choose the network.
    expect(
      find.byKey(const ValueKey('cross_chain_receive_other_tron')),
      findsNothing,
    );
    expect(
      find.textContaining('Vindo de outra rede, escolha abaixo'),
      findsOneWidget,
      reason: 'the Liquid-only hint would be wrong',
    );
  });

  testWidgets('should name every network when there are three or fewer', (
    tester,
  ) async {
    await pumpOptions(tester, routes: const [tronInfo, solanaInfo]);

    expect(find.text('TRON, Solana'), findsOneWidget);
    expect(
      find.byType(CrossChainCoinMark),
      findsOneWidget,
      reason: 'USDT only',
    );
  });

  testWidgets('should open the step-by-step receive', (tester) async {
    final app = await pumpOptions(tester);

    await tester.tap(card);
    await app.settle(tester);

    expect(app.stubs.last, CrossChainPaths.receive);
  });

  testWidgets('should read as one button that screen readers can tap', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpOptions(tester);

    final node = find.bySemanticsLabel(
      'Receber de outra rede. TRON, Solana, Base e mais',
    );
    expect(node, findsOneWidget);
    expect(
      tester.getSemantics(node),
      matchesSemantics(
        label: 'Receber de outra rede. TRON, Solana, Base e mais',
        isButton: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('should show nothing for another asset', (tester) async {
    await pumpOptions(tester, asset: Asset.btc);

    expect(card, findsNothing);
  });

  testWidgets('should keep the Liquid-only screen where the feature is off', (
    tester,
  ) async {
    await pumpOptions(tester, routes: const []);

    expect(card, findsNothing);
    expect(find.textContaining('suporta apenas rede Liquid'), findsOneWidget);
  });

  group('the cross-chain receive route', () {
    Future<TestApp> open(WidgetTester tester, String location) async {
      final repository = FakeCrossChainRepository()
        ..networkList = const Right(allRoutes);
      final app = await pumpApp(
        tester,
        overrides: trackingOverrides(
          repository: repository,
          tracker: FakeCrossChainTracker(),
        ),
        routes: crossChainRoutes,
        initialLocation: location,
      );
      await app.settle(tester);
      return app;
    }

    testWidgets('should open with the coin and network of its query', (
      tester,
    ) async {
      final app = await open(
        tester,
        CrossChainPaths.receiveFor(
          coin: CrossChainCoin.usdc,
          network: CrossChainNetwork.stellar,
        ),
      );

      final screen = tester.widget<CrossChainReceiveScreen>(
        find.byType(CrossChainReceiveScreen),
      );
      expect(screen.initialCoin, CrossChainCoin.usdc);
      expect(screen.initialNetwork, CrossChainNetwork.stellar);
      final state = app.read(crossChainReceiveControllerProvider);
      expect(
        (state.coin, state.network),
        (CrossChainCoin.usdc, CrossChainNetwork.stellar),
      );
    });

    testWidgets('should leave the choice to the user for unknown values', (
      tester,
    ) async {
      final app = await open(
        tester,
        '${CrossChainPaths.receive}?coin=doge&network=moon',
      );

      final screen = tester.widget<CrossChainReceiveScreen>(
        find.byType(CrossChainReceiveScreen),
      );
      expect(screen.initialCoin, isNull);
      expect(screen.initialNetwork, isNull);
      expect(app.read(crossChainReceiveControllerProvider).network, isNull);
    });
  });
}
