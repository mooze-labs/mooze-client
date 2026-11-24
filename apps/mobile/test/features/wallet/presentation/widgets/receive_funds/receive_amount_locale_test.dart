import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
/// for, to the base unit, in the format of the app language. A stablecoin
/// amount fills its cents from the right, as the merchant keypad does. Only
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

  /// Replaces the whole text of the field with [text] in one edit.
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  /// Types [keys] one at a time at the end of the field, as the keyboard
  /// sends them.
  Future<void> press(WidgetTester tester, String keys) async {
    for (final key in keys.split('')) {
      await type(tester, fieldText(tester) + key);
    }
  }

  Future<void> backspace(WidgetTester tester) async {
    final text = fieldText(tester);
    await type(tester, text.substring(0, text.length - 1));
  }

  /// Pastes [text] from the clipboard over the whole field, as the Paste
  /// action of the field does.
  Future<void> paste(WidgetTester tester, String text) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': text} : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.showKeyboard(find.byType(TextField));
    final controller = tester
        .widget<TextField>(find.byType(TextField))
        .controller!;
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.length,
    );
    await tester
        .state<EditableTextState>(find.byType(EditableText))
        .pasteText(SelectionChangedCause.toolbar);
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

  group('a stablecoin amount in pt-BR fills its cents from the right', () {
    const cases = [
      // keys, asset, field, plain amount, URI amount, base units
      ('1050', Asset.usdt, '10,50', '10.5', '10.50000000', 1050000000),
      ('6435', Asset.depix, '64,35', '64.35', '64.35000000', 6435000000),
      ('29', Asset.usdt, '0,29', '0.29', '0.29000000', 29000000),
      ('115', Asset.depix, '1,15', '1.15', '1.15000000', 115000000),
      (
        '123456',
        Asset.usdt,
        '1.234,56',
        '1234.56',
        '1234.56000000',
        123456000000,
      ),
    ];
    for (final (keys, asset, shown, plain, uriAmount, units) in cases) {
      testWidgets('$keys typed is $shown ${asset.ticker}, exactly $units '
          'base units', (tester) async {
        final app = await open(tester, asset: asset);
        await press(tester, keys);

        expect(fieldText(tester), shown);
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

  testWidgets('each digit comes in as the last cent; a separator typed '
      'changes nothing, and backspace takes the last digit off', (
    tester,
  ) async {
    final app = await open(tester, asset: Asset.usdt);
    const steps = [('9', '0,09', '0.09'), ('5', '0,95', '0.95')];
    for (final (key, shown, plain) in steps) {
      await press(tester, key);
      expect(fieldText(tester), shown);
      expect(app.read(receiveAmountProvider), plain);
    }
    await press(tester, '0');
    for (final key in [',', '.']) {
      await press(tester, key);
      expect(fieldText(tester), '9,50', reason: key);
      expect(app.read(receiveAmountProvider), '9.5', reason: key);
    }

    await backspace(tester);
    expect(fieldText(tester), '0,95');
    expect(app.read(receiveAmountProvider), '0.95');
    expect(
      uriUnits((await generate(tester, app, 'Gerar fatura'))!),
      BigInt.from(95000000),
    );
    await app.close(tester);
  });

  testWidgets('in English, the cents show with the decimal point and comma '
      'groups', (tester) async {
    final app = await open(
      tester,
      asset: Asset.usdt,
      locale: const Locale('en'),
    );
    await press(tester, '123456');
    expect(fieldText(tester), '1,234.56');
    expect(app.read(receiveAmountProvider), '1234.56');
    await press(tester, '.');
    expect(fieldText(tester), '1,234.56');

    expect(
      uriUnits((await generate(tester, app, 'Generate invoice'))!),
      BigInt.from(123456000000),
    );
    await app.close(tester);
  });

  testWidgets('in Spanish, as in pt-BR', (tester) async {
    final app = await open(
      tester,
      asset: Asset.depix,
      locale: const Locale('es'),
    );
    await press(tester, '123456');
    expect(fieldText(tester), '1.234,56');
    expect(
      uriUnits((await generate(tester, app, 'Generar factura'))!),
      BigInt.from(123456000000),
    );
    await app.close(tester);
  });

  testWidgets('the keyboard of the cents has no decimal key; BTC keeps it', (
    tester,
  ) async {
    TextInputType keyboard() =>
        tester.widget<TextField>(find.byType(TextField)).keyboardType;

    var app = await open(tester, asset: Asset.usdt);
    expect(keyboard(), const TextInputType.numberWithOptions());
    await app.close(tester);

    app = await open(tester, asset: Asset.lbtc);
    expect(keyboard(), const TextInputType.numberWithOptions(decimal: true));
    await app.close(tester);
  });

  testWidgets('an amount is never half-typed: no digits, or zero, is an '
      'empty field, which asks for no amount', (tester) async {
    final app = await open(tester, asset: Asset.usdt);
    // The hint shows zero as the field writes it.
    expect(find.text('0,00'), findsOneWidget);

    await press(tester, '0');
    expect(fieldText(tester), '');
    await press(tester, '9');
    await backspace(tester);
    expect(fieldText(tester), '');
    expect(app.read(receiveAmountProvider), '');
    expect(app.read(receiveValidationControllerProvider).amountError, isNull);
    expect(find.text('0,00'), findsOneWidget);

    expect(
      await generate(tester, app, 'Gerar fatura'),
      'liquidnetwork:$_liquidAddress?assetid=${Asset.usdt.id}',
    );
    await app.close(tester);
  });

  testWidgets('the field takes at most 12 digits, and nothing but digits', (
    tester,
  ) async {
    final app = await open(tester, asset: Asset.usdt);
    await press(tester, '999999999999');
    expect(fieldText(tester), '9.999.999.999,99');
    expect(app.read(receiveAmountProvider), '9999999999.99');

    // A 13th digit, a sign, an exponent, a letter, a space.
    for (final key in ['9', '-', 'e', 'a', ' ']) {
      await press(tester, key);
      expect(fieldText(tester), '9.999.999.999,99', reason: key);
      expect(app.read(receiveAmountProvider), '9999999999.99', reason: key);
    }
    expect(
      uriUnits((await generate(tester, app, 'Gerar fatura'))!),
      BigInt.parse('999999999999000000'),
    );
    await app.close(tester);
  });

  testWidgets('back from fiat, the asset field shows the cents typed, and the '
      'request keeps them', (tester) async {
    final app = await open(tester, asset: Asset.usdt);
    await press(tester, '1050');

    await tester.tap(find.text(r'R$').first);
    await app.settle(tester);
    expect(app.read(receiveConversionTypeProvider), ReceiveConversionType.fiat);
    await tester.tap(find.text('USDT').first);
    await app.settle(tester);
    expect(
      app.read(receiveConversionTypeProvider),
      ReceiveConversionType.asset,
    );

    expect(fieldText(tester), '10,50');
    expect(app.read(receiveAmountProvider), '10.5');
    expect(
      uriUnits((await generate(tester, app, 'Gerar fatura'))!),
      BigInt.from(1050000000),
    );
    await app.close(tester);
  });

  testWidgets('an amount converted from fiat shows in the asset field as the '
      'nearest cent, and the request asks for that cent', (tester) async {
    final app = await open(
      tester,
      asset: Asset.usdt,
      mode: ReceiveConversionType.fiat,
    );
    // R$ 10,00 at R$ 5,40 per USDt is 1.851852 USDt.
    await press(tester, '1000');
    await app.settle(tester);
    expect(app.read(receiveAmountProvider), '1.851852');

    await tester.tap(find.text('USDT').first);
    await app.settle(tester);
    expect(fieldText(tester), '1,85');
    expect(app.read(receiveAmountProvider), '1.85');
    expect(
      uriUnits((await generate(tester, app, 'Gerar fatura'))!),
      BigInt.from(185000000),
    );
    await app.close(tester);
  });

  group('a pasted amount grouped by thousands', () {
    const cases = [
      // locale, pasted, field, button
      (Locale('pt'), '1.000,50', '1.000,50', 'Gerar fatura'),
      (Locale('pt'), '1000,5', '1.000,50', 'Gerar fatura'),
      (Locale('es'), '1.000,50', '1.000,50', 'Generar factura'),
      (Locale('en'), '1,000.50', '1,000.50', 'Generate invoice'),
    ];
    for (final (locale, pasted, shown, button) in cases) {
      testWidgets('in ${locale.languageCode}, $pasted requests exactly '
          '1000.5 and shows as $shown', (tester) async {
        final app = await open(tester, asset: Asset.usdt, locale: locale);
        await paste(tester, pasted);

        expect(fieldText(tester), shown);
        expect(app.read(receiveAmountProvider), '1000.5');
        final uri = await generate(tester, app, button);
        expect(
          uri,
          'liquidnetwork:$_liquidAddress?amount=1000.50000000'
          '&assetid=${Asset.usdt.id}',
        );
        expect(uriUnits(uri!), BigInt.from(100050000000));
        await app.close(tester);
      });
    }

    testWidgets('a pasted amount the language does not write is refused, and '
        'the field keeps what it had', (tester) async {
      const refused = [
        (Locale('pt'), '0,07', ['1.00,5', '1,000.50', '10.50', r'R$ 1,00']),
        (Locale('en'), '0.07', ['1,0000.5', '1.000,50', '10,50', r'R$1.00']),
      ];
      for (final (locale, kept, texts) in refused) {
        final app = await open(tester, asset: Asset.usdt, locale: locale);
        await press(tester, '7');
        for (final text in texts) {
          await paste(tester, text);
          expect(fieldText(tester), kept, reason: text);
          expect(app.read(receiveAmountProvider), '0.07', reason: text);
        }
        await app.close(tester);
      }
    });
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
    await press(tester, '29000000');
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
