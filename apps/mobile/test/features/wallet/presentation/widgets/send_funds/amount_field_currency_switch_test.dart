import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';

import '../../../../../support/fake_clock.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

/// A BTC price in the local price cache, fetched at the time of the
/// app's [FakeClock].
MapEntry<String, Object> _cached(Currency currency, double price) => MapEntry(
  'cached_price_${Asset.btc.id}_${currency.name}',
  jsonEncode({
    'price': price,
    'timestamp': FakeClock().now().millisecondsSinceEpoch,
    'currency': currency.name,
    'assetId': Asset.btc.id,
  }),
);

/// A fiat amount typed after a currency switch converts at the price in
/// the new currency. Only APIs older than the fix, so the same test runs on
/// the code before it. The price sources are not reachable in tests; the
/// prices come from the local cache, as offline.
void main() {
  testWidgets('after a switch from BRL to USD, a typed fiat amount converts '
      'at the USD price, not the BRL one', (tester) async {
    final wallet = await FakeWallet.connect();
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: Padding(padding: EdgeInsets.all(16), child: AmountFieldSend()),
      ),
      wallet: wallet,
      preferences: Map.fromEntries([
        _cached(Currency.brl, 500000),
        _cached(Currency.usd, 100000),
      ]),
      overrides: [isOnlineProvider.overrideWithValue(true)],
      before: (c) => c.read(selectedAssetProvider.notifier).state = Asset.btc,
    );
    await tester.runAsync(() => Future.delayed(const Duration(seconds: 1)));
    await app.settle(tester);

    app.read(sendConversionTypeProvider.notifier).state =
        SendConversionType.fiat;
    await app.settle(tester);
    await tester.enterText(find.byType(TextField), '100,00');
    await tester.pump();
    expect(app.read(amountStateProvider), 20000, reason: 'R\$ 100 at 500k');

    await tester.runAsync(
      () => app
          .read(currencyControllerProvider.notifier)
          .setCurrency(Currency.usd),
    );
    await tester.runAsync(() => Future.delayed(const Duration(seconds: 1)));
    await app.settle(tester);

    app.read(sendConversionTypeProvider.notifier).state =
        SendConversionType.fiat;
    await app.settle(tester);
    await tester.enterText(find.byType(TextField), '');
    await tester.enterText(find.byType(TextField), '100,00');
    await tester.pump();

    expect(app.read(amountStateProvider), 100000, reason: 'US\$ 100 at 100k');
    await app.close(tester);
  });
}
