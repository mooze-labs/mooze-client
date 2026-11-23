import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/network_detection_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/amount_field_receive.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/asset_selector_receive.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/generate_qr_button.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/receive_conversion_providers.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/receive_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/selected_receive_network_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

const _liquidAddress = 'lq1qqreceiveaddress';
const _bitcoinAddress = 'bc1qreceiveaddress';

/// The amount typed on the receive screen is the amount the request asks
/// for, to the base unit, in the decimal format of the app language. Only
/// APIs older than the fix, so the same tests run on the code before it.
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

  String fieldText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  /// Taps the button that generates the request, and returns the QR data
  /// of the screen it opens, or null when none opened.
  Future<String?> generate(
    WidgetTester tester,
    TestApp app,
    String label,
  ) async {
    await tester.tap(find.text(label));
    await app.settle(tester);
    if (app.stubs.extras.isEmpty) return null;
    return (app.stubs.extras.last as Map)['qrData'] as String?;
  }

  /// The base units the `amount` of [uri] stands for, read as a payer reads
  /// it: plain, with a decimal point.
  BigInt uriUnits(String uri) {
    final amount = Uri.parse(uri).queryParameters['amount']!;
    expect(amount, isNot(contains(',')));
    return MoneyParser.parseUnits(
      amount,
      decimals: 8,
      locale: MoneyLocale.plain,
    );
  }

  group('a stablecoin amount with the decimal comma of pt-BR', () {
    const cases = [
      // typed, asset, plain amount, URI amount, base units
      ('10,50', Asset.usdt, '10.5', '10.50000000', 1050000000),
      ('64,35', Asset.depix, '64.35', '64.35000000', 6435000000),
      ('0,29', Asset.usdt, '0.29', '0.29000000', 29000000),
      ('1,15', Asset.depix, '1.15', '1.15000000', 115000000),
    ];
    for (final (typed, asset, plain, uriAmount, units) in cases) {
      testWidgets('$typed ${asset.ticker} requests exactly $units base '
          'units', (tester) async {
        final app = await open(tester, asset: asset);
        await type(tester, typed);

        expect(fieldText(tester), typed);
        expect(app.read(receiveAmountProvider), plain);

        final uri = await generate(tester, app, 'Gerar fatura');
        expect(
          uri,
          'liquidnetwork:$_liquidAddress?amount=$uriAmount'
          '&assetid=${asset.id}',
        );
        expect(uriUnits(uri!), BigInt.from(units));
        await app.close(tester);
      });
    }
  });

  testWidgets('in pt-BR, a dot typed is the decimal key too, and the field '
      'shows the comma', (tester) async {
    final app = await open(tester, asset: Asset.usdt);
    await type(tester, '10.50');

    expect(fieldText(tester), '10,50');
    expect(app.read(receiveAmountProvider), '10.5');
    expect(
      uriUnits((await generate(tester, app, 'Gerar fatura'))!),
      BigInt.from(1050000000),
    );
    await app.close(tester);
  });

  testWidgets('in English, the decimal point is kept and a comma typed '
      'becomes it', (tester) async {
    final app = await open(
      tester,
      asset: Asset.usdt,
      locale: const Locale('en'),
    );
    await type(tester, '10.50');
    expect(fieldText(tester), '10.50');
    expect(app.read(receiveAmountProvider), '10.5');

    await type(tester, '');
    await type(tester, '10,50');
    expect(fieldText(tester), '10.50');
    expect(app.read(receiveAmountProvider), '10.5');

    // Half-typed, as in pt-BR: no amount yet, though a double reads it.
    for (final text in ['10.', '.5']) {
      await type(tester, text);
      expect(app.read(receiveAmountProvider), '', reason: text);
    }
    await type(tester, '10.50');

    expect(
      uriUnits((await generate(tester, app, 'Generate invoice'))!),
      BigInt.from(1050000000),
    );
    await app.close(tester);
  });

  testWidgets('a half-typed amount is no amount yet, not an error', (
    tester,
  ) async {
    final app = await open(tester, asset: Asset.usdt);
    for (final text in ['10,', ',']) {
      await type(tester, text);
      expect(fieldText(tester), text);
      expect(app.read(receiveAmountProvider), '', reason: text);
      expect(app.read(receiveValidationControllerProvider).amountError, isNull);
    }

    await type(tester, ',5');
    expect(app.read(receiveAmountProvider), '');
    await type(tester, '0,5');
    expect(app.read(receiveAmountProvider), '0.5');
    await app.close(tester);
  });

  testWidgets('the field refuses what is not an amount and keeps what was '
      'there', (tester) async {
    final app = await open(tester, asset: Asset.usdt);
    await type(tester, '1,12345678');
    expect(app.read(receiveAmountProvider), '1.12345678');

    // A ninth decimal, a second separator, a sign, an exponent, a letter.
    for (final text in ['1,123456789', '1,1,2', '-1', '1e5', '1a', '1 0']) {
      await type(tester, text);
      expect(fieldText(tester), '1,12345678', reason: text);
      expect(app.read(receiveAmountProvider), '1.12345678', reason: text);
    }
    await app.close(tester);
  });

  testWidgets('back from fiat, the asset field shows the amount with the '
      'comma, and the request keeps it', (tester) async {
    final app = await open(tester, asset: Asset.usdt);
    await type(tester, '10,50');

    await tester.tap(find.text(r'R$').first);
    await app.settle(tester);
    expect(app.read(receiveConversionTypeProvider), ReceiveConversionType.fiat);
    await tester.tap(find.text('USDT').first);
    await app.settle(tester);
    expect(
      app.read(receiveConversionTypeProvider),
      ReceiveConversionType.asset,
    );

    expect(fieldText(tester), '10,5');
    expect(app.read(receiveAmountProvider), '10.5');
    expect(
      uriUnits((await generate(tester, app, 'Gerar fatura'))!),
      BigInt.from(1050000000),
    );
    await app.close(tester);
  });

  testWidgets('a few sats request exactly those sats, never a rounded or '
      'exponent amount', (tester) async {
    final app = await open(
      tester,
      asset: Asset.lbtc,
      mode: ReceiveConversionType.sats,
    );
    await type(tester, '50');

    final uri = await generate(tester, app, 'Gerar fatura');
    expect(
      uri,
      'liquidnetwork:$_liquidAddress?assetid=${Asset.lbtc.id}'
      '&amount=0.00000050',
    );
    expect(uriUnits(uri!), BigInt.from(50));
    await app.close(tester);
  });

  testWidgets('a Bitcoin request carries the BTC typed with its 8 decimals', (
    tester,
  ) async {
    final app = await open(
      tester,
      asset: Asset.btc,
      network: NetworkType.bitcoin,
    );
    await type(tester, '29000000');
    expect(fieldText(tester), '0.29000000');

    final uri = await generate(tester, app, 'Gerar fatura');
    expect(uri, 'bitcoin:$_bitcoinAddress?amount=0.29000000');
    expect(uriUnits(uri!), BigInt.from(29000000));
    await app.close(tester);
  });

  testWidgets('a zero amount is a request without an amount, not a request '
      'for zero', (tester) async {
    final app = await open(tester, asset: Asset.usdt);
    // A fiat amount far below a base unit converts to `0`.
    app.read(receiveAmountProvider.notifier).state = '0';
    await tester.pump();

    expect(
      await generate(tester, app, 'Gerar fatura'),
      'liquidnetwork:$_liquidAddress?assetid=${Asset.usdt.id}',
    );
    expect((app.stubs.extras.last as Map)['amount'], isNull);
    await app.close(tester);
  });

  testWidgets('an amount that does not read is refused, never dropped from '
      'the request', (tester) async {
    final app = await open(tester, asset: Asset.usdt);
    app.read(receiveAmountProvider.notifier).state = '10,50';
    await tester.pump();

    expect(await generate(tester, app, 'Gerar fatura'), isNull);
    expect(app.stubs.locations, isEmpty);
    expect(find.text('Valor inválido.'), findsOneWidget);
    await app.close(tester);
  });
}
