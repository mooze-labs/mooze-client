import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/entry/cross_chain_entry_sheet.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/action_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';

final _t = lookupAppLocalizations(const Locale('pt'));

const _stubs = [
  liquidSendPath,
  liquidReceivePath,
  CrossChainPaths.send,
  CrossChainPaths.receive,
];

void main() {
  /// The wallet buttons on the home screen, with the cross-chain feature
  /// on [networks], or off where [onNetwork] is false.
  Future<TestApp> open(
    WidgetTester tester, {
    List<CrossChainNetworkInfo> networks = const [
      tronInfo,
      solanaInfo,
      usdcBaseInfo,
    ],
    bool onNetwork = true,
  }) async {
    final repository = FakeCrossChainRepository()
      ..networkList = Right(networks);
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: Column(children: [SendButton(), ReceiveButton()]),
      ),
      stubs: _stubs,
      overrides: [
        crossChainOnNetworkProvider.overrideWithValue(onNetwork),
        crossChainRepositoryProvider.overrideWithValue(repository),
      ],
    );
    await app.settle(tester);
    return app;
  }

  Future<void> tapAndSettle(WidgetTester tester, TestApp app, Finder f) async {
    await tester.tap(f);
    await app.settle(tester);
  }

  // The choice between Liquid and another network lives on the send and
  // receive screens, as a card under USDT: the wallet buttons open those
  // screens straight away, with or without cross-chain networks.
  for (final (label, networks, onNetwork) in [
    ('with cross-chain networks', const [tronInfo, solanaInfo], true),
    ('without cross-chain networks', const <CrossChainNetworkInfo>[], true),
    ('on a test network', const [tronInfo, solanaInfo], false),
  ]) {
    group(label, () {
      testWidgets('Send opens the send screen, with no choice first', (
        tester,
      ) async {
        final app = await open(
          tester,
          networks: networks,
          onNetwork: onNetwork,
        );
        await tapAndSettle(tester, app, find.text(_t.wallet_action_send));
        expect(app.stubs.locations, [liquidSendPath]);
        expect(find.byType(BottomSheet), findsNothing);
        await app.close(tester);
      });

      testWidgets('Receive opens the receive screen, with no choice first', (
        tester,
      ) async {
        final app = await open(
          tester,
          networks: networks,
          onNetwork: onNetwork,
        );
        await tapAndSettle(tester, app, find.text(_t.wallet_action_receive));
        expect(app.stubs.locations, [liquidReceivePath]);
        expect(find.byType(BottomSheet), findsNothing);
        await app.close(tester);
      });
    });
  }

  group('the entry functions push the wallet screens', () {
    Future<(TestApp, BuildContext)> pumpHost(WidgetTester tester) async {
      late BuildContext context;
      final app = await pumpApp(
        tester,
        home: Consumer(
          builder: (c, _, _) {
            context = c;
            return const SizedBox();
          },
        ),
        stubs: _stubs,
      );
      return (app, context);
    }

    testWidgets('openSendEntry opens the send screen', (tester) async {
      final (app, context) = await pumpHost(tester);
      openSendEntry(context, const [tronInfo, usdcBaseInfo]);
      await app.settle(tester);
      expect(app.stubs.locations, [liquidSendPath]);
      await app.close(tester);
    });

    testWidgets('openReceiveEntry opens the receive screen', (tester) async {
      final (app, context) = await pumpHost(tester);
      openReceiveEntry(context, const [tronInfo, usdcBaseInfo]);
      await app.settle(tester);
      expect(app.stubs.locations, [liquidReceivePath]);
      await app.close(tester);
    });
  });
}
