import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/paste.dart';
import '../../../../../support/pump_app.dart';

/// A paste in the send amount field is a whole amount, in every unit the
/// field takes: `950` sends 950, never 9,50 or 950 base units.
void main() {
  Future<TestApp> open(
    WidgetTester tester, {
    required Asset asset,
    required SendConversionType mode,
    Locale locale = const Locale('pt'),
    int balance = 0,
  }) async {
    final wallet = await FakeWallet.connect();
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: Padding(padding: EdgeInsets.all(16), child: AmountFieldSend()),
      ),
      wallet: wallet,
      locale: locale,
      overrides: [
        seededPrices({Asset.btc: 500000, Asset.depix: 1}),
        isOnlineProvider.overrideWithValue(true),
        selectedAssetBalanceRawProvider.overrideWith(
          (ref) async => Right(BigInt.from(balance)),
        ),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = asset;
        c.read(sendConversionTypeProvider.notifier).state = mode;
      },
    );
    await app.settle(tester);
    return app;
  }

  final field = find.byType(TextField);

  String fieldText(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!.text;

  group('950 pasted is 950 of the unit of the field', () {
    const cases = [
      // asset, mode, field, base units
      (Asset.btc, SendConversionType.asset, '950.00000000', 95000000000),
      (Asset.depix, SendConversionType.asset, '950.00000000', 95000000000),
      (Asset.btc, SendConversionType.sats, '950', 950),
      (Asset.depix, SendConversionType.fiat, '950,00', 95000000000),
    ];
    for (final (asset, mode, shown, units) in cases) {
      for (final selectAll in [true, false]) {
        testWidgets('${asset.ticker} in ${mode.name}, pasted '
            '${selectAll ? 'over the field' : 'after the zero it shows'}', (
          tester,
        ) async {
          final app = await open(tester, asset: asset, mode: mode);
          // The field shows zero the way the unit writes it.
          expect(fieldText(tester), isNot(''));

          await pasteInto(tester, field, '950', selectAll: selectAll);

          expect(fieldText(tester), shown);
          expect(app.read(amountStateProvider), units);
          await app.close(tester);
        });
      }
    }
  });

  testWidgets('R\$ and the spaces of a copied amount go in reais', (
    tester,
  ) async {
    final app = await open(
      tester,
      asset: Asset.depix,
      mode: SendConversionType.fiat,
    );
    await pasteInto(tester, field, 'R\$\u00A01.234,56');

    expect(fieldText(tester), '1.234,56');
    expect(app.read(amountStateProvider), 123456000000);
    await app.close(tester);
  });

  testWidgets('a mark of another unit is refused: R\$ 10 is not 10 BTC', (
    tester,
  ) async {
    final app = await open(
      tester,
      asset: Asset.btc,
      mode: SendConversionType.asset,
    );
    await pasteInto(tester, field, 'R\$ 10', selectAll: false);

    expect(fieldText(tester), '0.00000000');
    expect(app.read(amountStateProvider), 0);

    await pasteInto(tester, field, '0.5 BTC');
    expect(app.read(amountStateProvider), 50000000);
    await app.close(tester);
  });

  group('Max in reais', () {
    Future<void> tapMax(WidgetTester tester, TestApp app) async {
      await tester.tap(find.text('MAX'));
      await app.settle(tester);
    }

    testWidgets('on 0.004 Depix shows < 0,01, not 0,00, and sends the exact '
        'balance', (tester) async {
      final app = await open(
        tester,
        asset: Asset.depix,
        mode: SendConversionType.fiat,
        balance: 400000,
      );
      await tapMax(tester, app);

      expect(fieldText(tester), '< 0,01');
      expect(app.read(amountStateProvider), 400000);

      // A key typed starts a new amount.
      await tester.enterText(field, '${fieldText(tester)}5');
      await tester.pump();
      expect(fieldText(tester), '0,05');
      expect(app.read(amountStateProvider), 5000000);
      await app.close(tester);
    });

    testWidgets('on 10.999 Depix shows 10,99, cut down, and sends the exact '
        'balance', (tester) async {
      final app = await open(
        tester,
        asset: Asset.depix,
        mode: SendConversionType.fiat,
        balance: 1099900000,
      );
      await tapMax(tester, app);

      expect(fieldText(tester), '10,99');
      expect(app.read(amountStateProvider), 1099900000);
      await app.close(tester);
    });
  });

  testWidgets('digits typed one by one still fill the field from the right', (
    tester,
  ) async {
    final app = await open(
      tester,
      asset: Asset.depix,
      mode: SendConversionType.fiat,
    );
    await tester.enterText(field, '');
    for (final key in '950'.split('')) {
      await tester.enterText(field, fieldText(tester) + key);
      await tester.pump();
    }

    expect(fieldText(tester), '9,50');
    expect(app.read(amountStateProvider), 950000000);
    await app.close(tester);
  });

  testWidgets('0.5 pasted in BTC sends half a bitcoin, not 5 sats', (
    tester,
  ) async {
    final app = await open(
      tester,
      asset: Asset.btc,
      mode: SendConversionType.asset,
    );
    await pasteInto(tester, field, '0.5', selectAll: false);

    expect(fieldText(tester), '0.50000000');
    expect(app.read(amountStateProvider), 50000000);
    await app.close(tester);
  });
}
