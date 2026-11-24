import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/app/network/test_network_banner.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';

void main() {
  late int taps;

  setUp(() => taps = 0);

  Future<void> pump(WidgetTester tester, AppNetwork network) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [appNetworkProvider.overrideWithValue(network)],
          child: MaterialApp(
            // The app turns the debug ribbon off, as here.
            debugShowCheckedModeBanner: false,
            home: TestNetworkBanner(
              child: Scaffold(
                // Under the corner of the ribbon.
                body: Align(
                  alignment: Alignment.topRight,
                  child: IconButton(
                    onPressed: () => taps++,
                    icon: const Icon(Icons.settings),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('a mainnet build shows no ribbon', (tester) async {
    await pump(tester, AppNetwork.mainnet);

    expect(find.byType(Banner), findsNothing);
    expect(find.byIcon(Icons.settings), findsOneWidget);
  });

  for (final network in [AppNetwork.testnet, AppNetwork.regtest]) {
    testWidgets('a ${network.name} build names its network on every screen', (
      tester,
    ) async {
      await pump(tester, network);

      final banner = tester.widget<Banner>(find.byType(Banner));
      expect(banner.message, network.name.toUpperCase());
      // The ribbon only paints: the screen under it still takes taps.
      await tester.tap(find.byIcon(Icons.settings));
      expect(taps, 1);
    });
  }

  test('the app runs on the network of its build', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(appNetworkProvider), Env.current.network);
    expect(AppNetwork.mainnet.isTest, isFalse);
    expect(AppNetwork.testnet.isTest, isTrue);
    expect(AppNetwork.regtest.isTest, isTrue);
  });
}
