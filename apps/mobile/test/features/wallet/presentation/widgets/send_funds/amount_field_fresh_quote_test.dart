import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';
import 'package:mooze_mobile/shared/widgets/glass/glass_segmented_control.dart';

import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  Future<TestApp> open(
    WidgetTester tester, {
    required DateTime fetchedAt,
    bool warming = false,
  }) async {
    final wallet = await FakeWallet.connect();
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: Padding(padding: EdgeInsets.all(16), child: AmountFieldSend()),
      ),
      wallet: wallet,
      overrides: [
        seededPrices(
          {Asset.btc: 500000},
          fetchedAt: fetchedAt,
          warming: warming,
        ),
        isOnlineProvider.overrideWithValue(true),
      ],
      before: (c) => c.read(selectedAssetProvider.notifier).state = Asset.btc,
    );
    await app.settle(tester);
    return app;
  }

  SendConversionType mode(TestApp app) => app.read(sendConversionTypeProvider);

  bool fiatEnabled(WidgetTester tester) => tester
      .widget<GlassSegmentedControl<SendConversionType>>(
        find.byType(GlassSegmentedControl<SendConversionType>),
      )
      .segments
      .singleWhere((s) => s.value == SendConversionType.fiat)
      .enabled;

  Finder staleNotice() =>
      find.text(t.wallet_send_price_stale(Asset.btc.ticker));

  testWidgets('with a fresh quote, a typed fiat amount converts at it', (
    tester,
  ) async {
    final app = await open(tester, fetchedAt: pricesNow);
    expect(mode(app), SendConversionType.fiat);
    expect(fiatEnabled(tester), isTrue);

    await tester.enterText(find.byType(TextField), '100,00');
    await tester.pump();

    expect(app.read(amountStateProvider), 20000, reason: 'R\$ 100 at 500k');
    expect(staleNotice(), findsNothing);
    await app.close(tester);
  });

  testWidgets('a quote six minutes old turns fiat input off: the field '
      'moves to BTC and says why', (tester) async {
    final app = await open(
      tester,
      fetchedAt: pricesNow.subtract(const Duration(minutes: 6)),
    );

    expect(mode(app), SendConversionType.asset);
    expect(fiatEnabled(tester), isFalse);
    expect(staleNotice(), findsOneWidget);

    // Typed now, the amount is BTC, never converted at the old price.
    await tester.enterText(find.byType(TextField), '0.00100000');
    await tester.pump();
    expect(app.read(amountStateProvider), 100000);
    await app.close(tester);
  });

  testWidgets('while the prices still load, an old quote never converts a '
      'typed fiat amount', (tester) async {
    final app = await open(
      tester,
      fetchedAt: pricesNow.subtract(const Duration(minutes: 6)),
      warming: true,
    );
    expect(mode(app), SendConversionType.fiat);

    await tester.enterText(find.byType(TextField), '100,00');
    await tester.pump();

    expect(app.read(amountStateProvider), 0);
    await app.close(tester);
  });

  testWidgets('a quote that ages past five minutes while the form is open '
      'turns fiat input off, and the amount stays', (tester) async {
    final app = await open(tester, fetchedAt: pricesNow);
    await tester.enterText(find.byType(TextField), '100,00');
    await tester.pump();
    expect(app.read(amountStateProvider), 20000);

    app.clock.advance(const Duration(minutes: 5, seconds: 1));
    await tester.pump(const Duration(minutes: 5, seconds: 1));
    await tester.pump();

    expect(mode(app), SendConversionType.asset);
    expect(fiatEnabled(tester), isFalse);
    expect(staleNotice(), findsOneWidget);
    expect(app.read(amountStateProvider), 20000);
    await app.close(tester);
  });

  testWidgets('after a currency switch, fiat input waits for a quote in the '
      'new currency and converts at it', (tester) async {
    final app = await open(tester, fetchedAt: pricesNow);
    await tester.enterText(find.byType(TextField), '100,00');
    await tester.pump();
    expect(app.read(amountStateProvider), 20000);

    await app
        .read(currencyControllerProvider.notifier)
        .setCurrency(Currency.usd);
    await tester.pump();
    await tester.pump();
    expect(fiatEnabled(tester), isFalse, reason: 'the quote is still in BRL');
    expect(mode(app), SendConversionType.asset);

    app
        .read(priceQuotesProvider.notifier)
        .seed(
          PriceQuotes(
            currency: Currency.usd,
            quotes: {
              Asset.btc: PriceQuote(
                asset: Asset.btc,
                currency: Currency.usd,
                price: 100000,
                fetchedAt: app.clock.now(),
              ),
            },
            lastSuccessAt: app.clock.now(),
            warming: false,
            refreshing: false,
          ),
        );
    await tester.pump();
    expect(fiatEnabled(tester), isTrue);

    app.read(sendConversionTypeProvider.notifier).state =
        SendConversionType.fiat;
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byType(TextField), '100,00');
    await tester.pump();
    expect(app.read(amountStateProvider), 100000, reason: 'US\$ 100 at 100k');
    await app.close(tester);
  });
}
