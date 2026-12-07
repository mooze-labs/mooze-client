import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/transfer/cross_chain_transfer_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/history/cross_chain_history_item.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/cross_chain_icons.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_coin_mark.dart';

import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

void main() {
  final external = CrossChainNetwork.values.where(
    (n) => n != CrossChainNetwork.liquid,
  );

  test('should give every network and coin its own existing artwork', () {
    final paths = [
      for (final n in external) crossChainNetworkIconPath(n),
      for (final c in CrossChainCoin.values) crossChainCoinIconPath(c),
    ];
    expect(paths.toSet(), hasLength(paths.length), reason: 'no shared file');
    for (final path in paths) {
      expect(File(path).existsSync(), isTrue, reason: path);
    }
  });

  test('should ship the licence notice of every borrowed icon', () {
    final notice = File(
      'assets/icons/asset/LICENSE-web3icons.txt',
    ).readAsStringSync();
    expect(notice, contains('MIT License'));
    expect(notice, contains('usdc.svg and network_*.svg'));
    for (final n in external) {
      expect(
        crossChainNetworkIconPath(n),
        matches(RegExp(r'assets/icons/asset/network_\w+\.svg')),
      );
    }
  });

  testWidgets('should draw every network logo and coin without an error', (
    tester,
  ) async {
    // Parse each file the way the app does; a logo the SVG parser cannot
    // read would otherwise show as an empty circle.
    for (final n in external) {
      final source = File(crossChainNetworkIconPath(n)).readAsStringSync();
      await tester.pumpWidget(SvgPicture.string(source, width: 32));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: n.name);
    }
    await pumpApp(
      tester,
      home: Wrap(
        children: [
          for (final n in external) CrossChainNetworkIcon(network: n),
          for (final c in CrossChainCoin.values)
            CrossChainRouteMark(coin: c, network: CrossChainNetwork.base),
        ],
      ),
    );
    expect(
      find.byType(CrossChainNetworkIcon),
      findsNWidgets(external.length + 2),
    );
    expect(find.byType(CrossChainCoinMark), findsNWidgets(2));
  });

  Finder logoOf(CrossChainNetwork network) => find.byWidgetPredicate(
    (w) => w is CrossChainNetworkIcon && w.network == network,
  );

  testWidgets('should badge a history row with the logo of its network', (
    tester,
  ) async {
    final transfer = fakeTransfer(
      network: CrossChainNetwork.base,
      coin: CrossChainCoin.usdc,
      counterpartyAddress: evmAddress,
    );
    final tracker = FakeCrossChainTracker([transfer]);
    await pumpApp(
      tester,
      overrides: trackingOverrides(
        repository: FakeCrossChainRepository()..stored = [transfer],
        tracker: tracker,
      ),
      home: Scaffold(body: CrossChainHistoryItem(transfer: transfer)),
    );
    expect(logoOf(CrossChainNetwork.base), findsOneWidget);
  });

  testWidgets('should badge the details hero with the logo of its network', (
    tester,
  ) async {
    final transfer = fakeTransfer(
      direction: CrossChainDirection.receive,
      network: CrossChainNetwork.ton,
      depositAddress: 'EQCxE6mUtQJKFnGfaROTKOt1lZbDiiX1kCixRv7Nw2Id_sDs',
      depositMemo: '12345',
      counterpartyAddress: liquidAddress,
    );
    final tracker = FakeCrossChainTracker([transfer]);
    await pumpApp(
      tester,
      overrides: trackingOverrides(
        repository: FakeCrossChainRepository()..stored = [transfer],
        tracker: tracker,
      ),
      home: CrossChainTransferScreen(transferId: transfer.id),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(logoOf(CrossChainNetwork.ton), findsOneWidget);
  });
}
