import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';

import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

/// What the user types in the send amount field is what the send carries,
/// to the base unit. Only APIs older than the fix, so the same tests run on
/// the code before it.
void main() {
  Future<TestApp> open(
    WidgetTester tester, {
    required Asset asset,
    required SendConversionType mode,
    Map<Asset, double> prices = const {Asset.btc: 500000},
  }) async {
    final wallet = await FakeWallet.connect();
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: Padding(padding: EdgeInsets.all(16), child: AmountFieldSend()),
      ),
      wallet: wallet,
      overrides: [
        seededPrices(prices),
        isOnlineProvider.overrideWithValue(true),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = asset;
        c.read(sendConversionTypeProvider.notifier).state = mode;
      },
    );
    await app.settle(tester);
    return app;
  }

  String fieldText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  /// Sets the input unit, and lets the field redraw.
  Future<void> switchTo(
    WidgetTester tester,
    TestApp app,
    SendConversionType mode,
  ) async {
    app.read(sendConversionTypeProvider.notifier).state = mode;
    await tester.pump();
    await tester.pump();
  }

  /// Replaces the quotes of the price store, fetched now.
  Future<void> seedQuote(
    WidgetTester tester,
    TestApp app,
    Asset asset,
    double price,
  ) async {
    app
        .read(priceQuotesProvider.notifier)
        .seed(
          PriceQuotes(
            currency: Currency.brl,
            quotes: {
              asset: PriceQuote(
                asset: asset,
                currency: Currency.brl,
                price: price,
                fetchedAt: app.clock.now(),
              ),
            },
            lastSuccessAt: app.clock.now(),
            warming: false,
            refreshing: false,
          ),
        );
    await tester.pump();
    await tester.pump();
  }

  group('typed in the asset', () {
    const cases = [
      // typed, asset, base units
      ('0.29000000', Asset.btc, 29000000),
      ('0.00029000', Asset.lbtc, 29000),
      ('1.15000000', Asset.usdt, 115000000),
      ('2.01000000', Asset.depix, 201000000),
    ];
    for (final (typed, asset, units) in cases) {
      testWidgets('$typed ${asset.ticker} sends exactly $units base units', (
        tester,
      ) async {
        final app = await open(
          tester,
          asset: asset,
          mode: SendConversionType.asset,
        );
        await type(tester, typed);

        expect(fieldText(tester), typed);
        expect(app.read(amountStateProvider), units);
        await app.close(tester);
      });
    }

    // Through the field, a few; send_amount_units_test checks the first
    // 100,000 on the code the field uses.
    testWidgets('the first 60 base units round-trip: the field draws each '
        'one and reads it back', (tester) async {
      final app = await open(
        tester,
        asset: Asset.btc,
        mode: SendConversionType.asset,
      );
      final wrong = <int>[];
      for (var units = 1; units <= 60; units++) {
        app.read(amountStateProvider.notifier).state = units;
        await tester.pump();
        await tester.pump();
        final text = fieldText(tester);
        // Cleared first, so the text typed is new to the field.
        await type(tester, '');
        await type(tester, text);
        if (app.read(amountStateProvider) != units) wrong.add(units);
      }
      expect(wrong, isEmpty);
      await app.close(tester);
    });

    testWidgets('the field draws the largest amount it takes exactly', (
      tester,
    ) async {
      final app = await open(
        tester,
        asset: Asset.usdt,
        mode: SendConversionType.asset,
      );
      app.read(amountStateProvider.notifier).state = 9999999999999999;
      await tester.pump();
      await tester.pump();

      expect(fieldText(tester), '99999999.99999999');
      await app.close(tester);
    });
  });

  group('typed in fiat', () {
    testWidgets('R\$ 64,35 of DePix at R\$ 1.00 sends exactly 6,435,000,000 '
        'base units, and the line below shows them', (tester) async {
      final app = await open(
        tester,
        asset: Asset.depix,
        mode: SendConversionType.fiat,
        prices: {Asset.depix: 1.0},
      );
      await type(tester, '64,35');

      expect(fieldText(tester), '64,35');
      expect(app.read(amountStateProvider), 6435000000);
      expect(find.text('≈ 64.35 ${Asset.depix.ticker}'), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a fiat amount rounds half-up to the base unit, and the line '
        'below shows every decimal', (tester) async {
      final app = await open(
        tester,
        asset: Asset.usdt,
        mode: SendConversionType.fiat,
        prices: {Asset.usdt: 6.0},
      );
      // R$ 1,00 at R$ 6.00 is 16,666,666.67 base units.
      await type(tester, '1,00');

      expect(app.read(amountStateProvider), 16666667);
      expect(find.text('≈ 0.16666667 ${Asset.usdt.ticker}'), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('R\$ 100,00 of BTC at R\$ 500,000 sends exactly 20,000 sats', (
      tester,
    ) async {
      final app = await open(
        tester,
        asset: Asset.btc,
        mode: SendConversionType.fiat,
      );
      await type(tester, '100,00');

      expect(app.read(amountStateProvider), 20000);
      expect(find.text('≈ 0.0002 BTC · 20.000 sats'), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('where a cent buys less than a sat, the field keeps the cents '
        'typed while the amount and the price stay', (tester) async {
      final app = await open(
        tester,
        asset: Asset.btc,
        mode: SendConversionType.fiat,
        prices: {Asset.btc: 2000000},
      );
      // Half a sat rounds up to one; one sat is worth two cents.
      await type(tester, '1');
      expect(fieldText(tester), '0,01');
      expect(app.read(amountStateProvider), 1);
      expect(find.text('≈ 0.00000001 BTC · 1 sat'), findsOneWidget);

      await switchTo(tester, app, SendConversionType.sats);
      expect(fieldText(tester), '1');
      await switchTo(tester, app, SendConversionType.fiat);
      expect(fieldText(tester), '0,01');

      // A refresh at the same price changes nothing.
      await seedQuote(tester, app, Asset.btc, 2000000);
      expect(fieldText(tester), '0,01');
      expect(app.read(amountStateProvider), 1);

      // At a new price the amount stays, and the field shows its value.
      await seedQuote(tester, app, Asset.btc, 4000000);
      expect(fieldText(tester), '0,04');
      expect(app.read(amountStateProvider), 1);
      await app.close(tester);
    });

    testWidgets('cents that buy no base unit are not kept: the field shows '
        'the 0 that would be sent', (tester) async {
      final app = await open(
        tester,
        asset: Asset.btc,
        mode: SendConversionType.fiat,
        prices: {Asset.btc: 4000000},
      );
      // A quarter of a sat rounds down to none.
      await type(tester, '1');
      expect(app.read(amountStateProvider), 0);

      await switchTo(tester, app, SendConversionType.sats);
      await switchTo(tester, app, SendConversionType.fiat);
      expect(fieldText(tester), '0,00');
      await app.close(tester);
    });

    testWidgets('an amount set from elsewhere draws at its own value, not the '
        'cents typed before', (tester) async {
      final app = await open(
        tester,
        asset: Asset.btc,
        mode: SendConversionType.fiat,
        prices: {Asset.btc: 2000000},
      );
      await type(tester, '1');
      expect(app.read(amountStateProvider), 1);

      app.read(amountStateProvider.notifier).state = 3;
      await tester.pump();
      await tester.pump();
      expect(fieldText(tester), '0,06');

      // Back to one sat, it is no longer the amount typed: its value at
      // this price is two cents.
      app.read(amountStateProvider.notifier).state = 1;
      await tester.pump();
      await tester.pump();
      expect(fieldText(tester), '0,02');
      await app.close(tester);
    });
  });
}
