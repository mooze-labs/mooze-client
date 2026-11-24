import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/network_detection_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/amount_field_receive.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/asset_selector_receive.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/generate_qr_button.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/receive_conversion_providers.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/selected_receive_network_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/paste.dart';
import '../../../../../support/pump_app.dart';

const _liquidAddress = 'lq1qqreceiveaddress';
const _bitcoinAddress = 'bc1qreceiveaddress';

/// A paste in the receive amount field is a whole amount, in every unit the
/// field takes: `950` asks for 950, never 9,50 or 950 base units.
void main() {
  Future<TestApp> open(
    WidgetTester tester, {
    required Asset asset,
    NetworkType network = NetworkType.liquid,
    ReceiveConversionType mode = ReceiveConversionType.asset,
    Locale locale = const Locale('pt'),
  }) async {
    final wallet = await FakeWallet.connect();
    wallet.core.returns<ReceiveAddressDto>(
      #liquidReceiveAddress,
      const ReceiveAddressDto(chain: ChainDto.liquid, address: _liquidAddress),
    );
    wallet.core.returns<ReceiveAddressDto>(
      #bitcoinReceiveAddress,
      const ReceiveAddressDto(
        chain: ChainDto.bitcoin,
        address: _bitcoinAddress,
      ),
    );
    final app = await pumpApp(
      tester,
      home: const Scaffold(
        body: Padding(
          padding: EdgeInsets.all(16),
          child: Column(children: [AmountFieldReceive(), GenerateQRButton()]),
        ),
      ),
      wallet: wallet,
      locale: locale,
      stubs: const ['/receive-qr'],
      overrides: [
        seededPrices({Asset.btc: 500000, Asset.usdt: 5.4, Asset.depix: 1}),
      ],
      before: (c) {
        c.read(selectedReceiveAssetProvider.notifier).state = asset;
        c.read(selectedReceiveNetworkProvider.notifier).state = network;
        c.read(receiveConversionTypeProvider.notifier).state = mode;
      },
    );
    await app.settle(tester);
    return app;
  }

  final field = find.byType(TextField);

  String fieldText(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!.text;

  /// Types [keys] one at a time at the end of the field.
  Future<void> press(WidgetTester tester, String keys) async {
    for (final key in keys.split('')) {
      await tester.enterText(field, fieldText(tester) + key);
      await tester.pump();
    }
  }

  /// The base units the `amount` of the request asks for.
  Future<BigInt> requested(
    WidgetTester tester,
    TestApp app, [
    String label = 'Gerar fatura',
  ]) async {
    await tester.tap(find.text(label));
    await app.settle(tester);
    final uri = (app.stubs.extras.last as Map)['qrData'] as String;
    return MoneyParser.parseUnits(
      Uri.parse(uri).queryParameters['amount']!,
      decimals: 8,
      locale: MoneyLocale.plain,
    );
  }

  group('950 pasted is 950 of the unit of the field', () {
    const cases = [
      // asset, network, mode, field, base units
      (
        Asset.usdt,
        NetworkType.liquid,
        ReceiveConversionType.asset,
        '950,00',
        95000000000,
      ),
      (
        Asset.depix,
        NetworkType.liquid,
        ReceiveConversionType.fiat,
        '950,00',
        95000000000,
      ),
      (
        Asset.lbtc,
        NetworkType.liquid,
        ReceiveConversionType.asset,
        '950.00000000',
        95000000000,
      ),
      (Asset.btc, NetworkType.bitcoin, ReceiveConversionType.sats, '950', 950),
    ];
    for (final (asset, network, mode, shown, units) in cases) {
      for (final selectAll in [true, false]) {
        testWidgets('${asset.ticker} in ${mode.name}, pasted '
            '${selectAll ? 'over the field' : 'at the caret'}', (tester) async {
          final app = await open(
            tester,
            asset: asset,
            network: network,
            mode: mode,
          );
          // A field that went back to zero shows it: the paste still is
          // the whole amount.
          await press(tester, '1');
          await tester.enterText(field, '');
          await tester.pump();

          await pasteInto(tester, field, '950', selectAll: selectAll);

          expect(fieldText(tester), shown);
          expect(await requested(tester, app), BigInt.from(units));
          await app.close(tester);
        });
      }
    }
  });

  group('the currency or ticker of the field and the spaces of a copied '
      'amount go', () {
    const cases = [
      // asset, network, mode, pasted, field, base units
      (
        Asset.depix,
        NetworkType.liquid,
        ReceiveConversionType.asset,
        'R\$\u00A01.234,56',
        '1.234,56',
        123456000000,
      ),
      (
        Asset.depix,
        NetworkType.liquid,
        ReceiveConversionType.fiat,
        'R\$ 1.234,56',
        '1.234,56',
        123456000000,
      ),
      (
        Asset.lbtc,
        NetworkType.liquid,
        ReceiveConversionType.asset,
        '0,5 L-BTC',
        '0.50000000',
        50000000,
      ),
      (
        Asset.btc,
        NetworkType.bitcoin,
        ReceiveConversionType.sats,
        '1.000 sats',
        '1.000',
        1000,
      ),
    ];
    for (final (asset, network, mode, pasted, shown, units) in cases) {
      testWidgets('$pasted in ${asset.ticker}, ${mode.name}', (tester) async {
        final app = await open(
          tester,
          asset: asset,
          network: network,
          mode: mode,
        );
        await pasteInto(tester, field, pasted);

        expect(fieldText(tester), shown);
        expect(await requested(tester, app), BigInt.from(units));
        await app.close(tester);
      });
    }

    testWidgets('reais are not dollars: R\$ 10,00 in USDT is refused', (
      tester,
    ) async {
      final app = await open(tester, asset: Asset.usdt);
      await pasteInto(tester, field, 'R\$ 10,00');

      expect(fieldText(tester), '');
      await app.close(tester);
    });
  });

  testWidgets('digits typed one by one still fill the field from the right', (
    tester,
  ) async {
    final app = await open(
      tester,
      asset: Asset.depix,
      mode: ReceiveConversionType.fiat,
    );
    await press(tester, '950');

    expect(fieldText(tester), '9,50');
    expect(await requested(tester, app), BigInt.from(950000000));
    await app.close(tester);
  });

  testWidgets('0.5 pasted in BTC is half a bitcoin, not 5 sats', (
    tester,
  ) async {
    final app = await open(
      tester,
      asset: Asset.btc,
      network: NetworkType.bitcoin,
    );
    await pasteInto(tester, field, '0.5');

    expect(fieldText(tester), '0.50000000');
    expect(await requested(tester, app), BigInt.from(50000000));
    await app.close(tester);
  });
}
