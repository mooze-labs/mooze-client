import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/entry/cross_chain_send_options.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/cross_chain_coin_mark.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

void main() {
  const allRoutes = [
    tronInfo,
    solanaInfo,
    usdcBaseInfo,
    CrossChainNetworkInfo(
      network: CrossChainNetwork.polygon,
      coin: CrossChainCoin.usdc,
      displayName: 'Polygon',
    ),
  ];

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
        selectedAssetProvider.overrideWith((ref) => asset),
      ],
      stubs: [CrossChainPaths.send],
      home: const Scaffold(body: Column(children: [CrossChainSendOptions()])),
    );
    await app.settle(tester);
    return app;
  }

  final card = find.byKey(const ValueKey('cross_chain_send_other_card'));

  testWidgets('should show one card with three networks and both coins', (
    tester,
  ) async {
    await pumpOptions(tester);

    expect(card, findsOneWidget);
    expect(find.text('Enviar para outra rede'), findsOneWidget);
    // Four networks offered: three named, then "e mais".
    expect(find.text('TRON, Solana, Base e mais'), findsOneWidget);
    expect(find.byIcon(Icons.language_rounded), findsOneWidget);
    expect(find.byType(CrossChainCoinMark), findsNWidgets(2));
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

  testWidgets('should open the step-by-step send', (tester) async {
    final app = await pumpOptions(tester);

    await tester.tap(card);
    await app.settle(tester);

    expect(app.stubs.last, CrossChainPaths.send);
  });

  testWidgets('should read as one button with its title and networks', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpOptions(tester);

    final node = find.bySemanticsLabel(
      'Enviar para outra rede. TRON, Solana, Base e mais',
    );
    expect(node, findsOneWidget);
    expect(
      tester.getSemantics(node),
      matchesSemantics(
        label: 'Enviar para outra rede. TRON, Solana, Base e mais',
        isButton: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  for (final asset in [Asset.lbtc, Asset.btc, Asset.depix]) {
    testWidgets('should show nothing for ${asset.ticker}', (tester) async {
      await pumpOptions(tester, asset: asset);

      expect(card, findsNothing);
    });
  }

  testWidgets('should show nothing where the feature is off', (tester) async {
    await pumpOptions(tester, routes: const []);

    expect(card, findsNothing);
  });
}
