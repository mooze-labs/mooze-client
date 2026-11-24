import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_controller_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/clean_address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/network_detection_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/qr_scanner_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/address_field.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/clipboard_address_suggestion.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/clipboard/clipboard_reader.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets/qr_scanner_view.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

const _address = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';

/// An alphanumeric-mode QR code: everything in uppercase.
const _upperRequest =
    'BITCOIN:BC1QXY2KGDYGJRSQTZQ2N0YRF2493P83KKFJHX0WLH?AMOUNT=0.001';
const _canonicalRequest = 'bitcoin:$_address?amount=0.001';

/// One character of the address in the other case: no valid address.
const _mixedRequest =
    'BITCOIN:BC1Qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh?AMOUNT=0.001';

/// A Boltz invoice with an amount (500 µBTC), once applied as an L-BTC
/// payment of 50 000 sats.
const _boltzInvoice =
    'lnbc500u1p53etmlpp5wrrnh9lvr0ed4zvs6khdeyff9nl05r9udmej9sv07x7jnwa98uzqdql2djkuepqw3hjqsj5gvsxzerywfjhxuccqzylxqyp2xqsp56h4m2g04mpw4lfcx7au86h3cajhxj2mysjatlvfzm6cryzqac5tq9qxpqysgqn78d8dnkm8z76nywktl5yz66pzdcf9s27scjgr5c9rferjjjge4pg8rtkg6wp622u4yvvqw0xessyfu3jl9yynjzjnac4jyqx7s65zqpu48hu2';
const _lightningLink = 'LIGHTNING:LNBC10U1P0XLKHKPP5TEST';
const _lightningAddressLink = 'lightning:satoshi@walletofsatoshi.com';
const _lnurl =
    'LNURL1DP68GURN8GHJ7UM9WFMXJCM99E3K7MF0V9CXJ0M385EKVCENXC6R2C35XVUKXEFCV5MKVV34X5EKZD3EV56NYD3HXQURZEPEXEJXXEPNXSCRVWFNV9NXZCN9XQ6XYEFHVGCXXCMYXYMNSERXFQ5FNS';

/// A bare user@domain: an e-mail, or a Lightning address without its link.
const _emails = ['ana@exemplo.com.br', 'satoshi@walletofsatoshi.com'];

/// The form check reads balances; these tests only look at the form state.
class _NoValidation extends SendValidationController {
  _NoValidation(super.ref);

  @override
  Future<void> validateTransaction() async {}
}

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  tearDown(ClipboardReader.debugReset);

  /// Puts [text] in the clipboard of the test.
  void copy(WidgetTester tester, String text) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': text} : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  /// [home] in the app's theme and texts, over the providers of a send form.
  Future<ProviderContainer> open(
    WidgetTester tester,
    Widget home, {
    bool validate = false,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (!validate)
            sendValidationControllerProvider.overrideWith(_NoValidation.new),
        ],
        child: MaterialApp(
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: Scaffold(body: home),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byWidget(home)));
  }

  /// The form holds the canonical request and pays the lowercase address.
  void expectApplied(ProviderContainer container) {
    expect(container.read(addressStateProvider), _canonicalRequest);
    expect(container.read(cleanAddressProvider), _address);
    expect(container.read(addressControllerProvider).text, _address);
    expect(container.read(selectedAssetProvider), Asset.btc);
    expect(container.read(finalAmountProvider), 100000);
  }

  group('an uppercase QR code', () {
    late GoRouter router;

    /// The send form, with the scan step pushed on top of it.
    Future<ProviderContainer> openScan(WidgetTester tester) async {
      router = GoRouter(
        initialLocation: '/send',
        routes: [
          GoRoute(
            path: '/send',
            builder: (_, _) => const Scaffold(body: Text('send')),
          ),
          GoRoute(
            path: '/send/scanner',
            builder: (_, _) => const QRCodeScannerScreen(
              debugPreview: ColoredBox(color: Colors.black),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sendValidationControllerProvider.overrideWith(_NoValidation.new),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            locale: const Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) =>
                Theme(data: AppTheme.darkTheme(context), child: child!),
          ),
        ),
      );
      router.push('/send/scanner');
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(Navigator)));
    }

    Future<void> scan(WidgetTester tester, String code) async {
      tester.widget<QrScannerView>(find.byType(QrScannerView)).onCode!(code);
      await tester.pumpAndSettle();
    }

    testWidgets('is paid at its lowercase address', (tester) async {
      final container = await openScan(tester);

      await scan(tester, _upperRequest);

      expect(find.byType(QrScannerView), findsNothing, reason: 'closed');
      expectApplied(container);
    });

    testWidgets('with an address in mixed case is refused and applies '
        'nothing', (tester) async {
      final container = await openScan(tester);

      await scan(tester, _mixedRequest);

      expect(find.text(t.qr_validation_bitcoin_invalid), findsOneWidget);
      expect(find.byType(QrScannerView), findsOneWidget, reason: 'stays');
      expect(container.read(addressStateProvider), isEmpty);
      await tester.pump(const Duration(seconds: 6));
    });
  });

  group('an uppercase request in the clipboard', () {
    testWidgets('is pasted as the lowercase address', (tester) async {
      copy(tester, _upperRequest);
      final container = await open(tester, const AddressField());

      await tester.tap(find.byTooltip(t.wallet_send_address_paste));
      await tester.pumpAndSettle();

      expectApplied(container);
      expect(find.text(_address), findsOneWidget);
    });

    testWidgets('with an address in mixed case is not pasted', (tester) async {
      copy(tester, _mixedRequest);
      final container = await open(tester, const AddressField());

      await tester.tap(find.byTooltip(t.wallet_send_address_paste));
      await tester.pumpAndSettle();

      expect(find.text(t.qr_validation_bitcoin_invalid), findsOneWidget);
      expect(container.read(addressStateProvider), isEmpty);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('is suggested with its lowercase address, and used as it', (
      tester,
    ) async {
      copy(tester, _upperRequest);
      final container = await open(tester, const ClipboardAddressSuggestion());

      expect(find.text(_address), findsOneWidget);

      await tester.tap(find.text(t.send_clipboard_use));
      await tester.pumpAndSettle();

      expectApplied(container);
    });

    testWidgets('with an address in mixed case is not suggested', (
      tester,
    ) async {
      copy(tester, _mixedRequest);
      await open(tester, const ClipboardAddressSuggestion());

      expect(find.text(t.send_clipboard_use), findsNothing);
    });
  });

  group('a Lightning request', () {
    late GoRouter router;

    Future<ProviderContainer> openScan(WidgetTester tester) async {
      router = GoRouter(
        initialLocation: '/send',
        routes: [
          GoRoute(
            path: '/send',
            builder: (_, _) => const Scaffold(body: Text('send')),
          ),
          GoRoute(
            path: '/send/scanner',
            builder: (_, _) => const QRCodeScannerScreen(
              debugPreview: ColoredBox(color: Colors.black),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sendValidationControllerProvider.overrideWith(_NoValidation.new),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            locale: const Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) =>
                Theme(data: AppTheme.darkTheme(context), child: child!),
          ),
        ),
      );
      router.push('/send/scanner');
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(Navigator)));
    }

    for (final code in [
      _boltzInvoice,
      _lightningLink,
      _lightningAddressLink,
      _lnurl,
    ]) {
      testWidgets('is refused the moment it is scanned: $code', (tester) async {
        final container = await openScan(tester);
        // A token is selected: an invoice once switched the form to L-BTC.
        container.read(selectedAssetProvider.notifier).state = Asset.usdt;

        tester.widget<QrScannerView>(find.byType(QrScannerView)).onCode!(code);
        await tester.pump();

        expect(
          find.text(t.qr_validation_lightning_unsupported),
          findsOneWidget,
        );
        expect(find.byType(QrScannerView), findsOneWidget, reason: 'stays');
        expect(container.read(addressStateProvider), isEmpty);
        expect(container.read(selectedAssetProvider), Asset.usdt);
        expect(container.read(finalAmountProvider), 0);
        await tester.pump(const Duration(seconds: 6));
      });
    }

    testWidgets('is refused when pasted, with its own message', (tester) async {
      copy(tester, _boltzInvoice);
      final container = await open(tester, const AddressField());

      await tester.tap(find.byTooltip(t.wallet_send_address_paste));
      await tester.pump();

      expect(find.text(t.qr_validation_lightning_unsupported), findsOneWidget);
      expect(container.read(addressStateProvider), isEmpty);
      expect(container.read(finalAmountProvider), 0);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('in the clipboard is not suggested', (tester) async {
      copy(tester, _boltzInvoice);
      await open(tester, const ClipboardAddressSuggestion());

      expect(find.text(t.send_clipboard_use), findsNothing);
    });

    for (final code in [_boltzInvoice, _lightningAddressLink, _lnurl]) {
      testWidgets('typed in the field says Lightning is not supported: '
          '$code', (tester) async {
        final container = await open(
          tester,
          const AddressField(),
          validate: true,
        );
        await tester.enterText(find.byType(TextField), code);
        await tester.pumpAndSettle();

        expect(
          find.text(t.qr_validation_lightning_unsupported),
          findsOneWidget,
        );
        expect(find.text(t.wallet_send_error_address_invalid), findsNothing);
        expect(container.read(finalAmountProvider), 0);
      });
    }
  });

  // Lightning is gone from the wallet: a bare user@domain is most often an
  // e-mail typed in the wrong field. It is an invalid address, and the
  // Lightning message, which would only confuse, never shows.
  group('an e-mail', () {
    for (final email in _emails) {
      testWidgets('typed in the field is an invalid address, not '
          'Lightning: $email', (tester) async {
        final container = await open(
          tester,
          const AddressField(),
          validate: true,
        );
        await tester.enterText(find.byType(TextField), email);
        await tester.pumpAndSettle();

        expect(find.text(t.wallet_send_error_address_invalid), findsOneWidget);
        expect(find.text(t.qr_validation_lightning_unsupported), findsNothing);
        expect(container.read(finalAmountProvider), 0);
      });

      testWidgets('pasted is refused as no address, not Lightning: $email', (
        tester,
      ) async {
        copy(tester, email);
        final container = await open(tester, const AddressField());

        await tester.tap(find.byTooltip(t.wallet_send_address_paste));
        await tester.pump();

        expect(find.text(t.qr_validation_unrecognized), findsOneWidget);
        expect(find.text(t.qr_validation_lightning_unsupported), findsNothing);
        expect(container.read(addressStateProvider), isEmpty);
        await tester.pump(const Duration(seconds: 6));
      });
    }

    test('is not named by the Lightning message, in any language', () {
      for (final locale in AppLocalizations.supportedLocales) {
        final message = lookupAppLocalizations(
          locale,
        ).qr_validation_lightning_unsupported;
        expect(message, isNot(contains('@')), reason: '$locale');
      }
    });
  });

  group('a request with a required parameter', () {
    const request = 'bitcoin:$_address?amount=0.001&req-foo=1';

    testWidgets('is refused when pasted', (tester) async {
      copy(tester, request);
      final container = await open(tester, const AddressField());

      await tester.tap(find.byTooltip(t.wallet_send_address_paste));
      await tester.pump();

      expect(
        find.text(t.qr_validation_unsupported_requirement),
        findsOneWidget,
      );
      expect(container.read(addressStateProvider), isEmpty);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('typed in the field says why it is refused', (tester) async {
      final container = await open(
        tester,
        const AddressField(),
        validate: true,
      );
      await tester.enterText(find.byType(TextField), request);
      await tester.pumpAndSettle();

      expect(
        find.text(t.qr_validation_unsupported_requirement),
        findsOneWidget,
      );
      expect(container.read(finalAmountProvider), 0);
    });
  });

  group('a typed address', () {
    Future<ProviderContainer> type(WidgetTester tester, String text) async {
      final container = await open(
        tester,
        const AddressField(),
        validate: true,
      );
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('in uppercase is paid in lowercase, with no error', (
      tester,
    ) async {
      final container = await type(tester, _address.toUpperCase());

      expect(container.read(cleanAddressProvider), _address);
      expect(
        NetworkDetectionService.detectNetworkType(
          container.read(cleanAddressProvider),
        ),
        NetworkType.bitcoin,
      );
      expect(container.read(selectedAssetProvider), Asset.btc);
      expect(find.text(t.wallet_send_error_address_invalid), findsNothing);
    });

    testWidgets('in mixed case is an invalid address', (tester) async {
      await type(tester, 'bc1qXY2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh');

      expect(find.text(t.wallet_send_error_address_invalid), findsOneWidget);
    });

    testWidgets('of base58 keeps its case', (tester) async {
      const legacy = '1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa';
      final container = await type(tester, legacy);

      expect(container.read(cleanAddressProvider), legacy);
      expect(container.read(selectedAssetProvider), Asset.btc);
      expect(find.text(t.wallet_send_error_address_invalid), findsNothing);
    });
  });
}
