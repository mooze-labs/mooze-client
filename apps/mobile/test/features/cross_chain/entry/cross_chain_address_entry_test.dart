import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/send/cross_chain_send_providers.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/entry/cross_chain_address_entry.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_controller_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/qr_scanner_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/address_field.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/clipboard_address_suggestion.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/clipboard/clipboard_reader.dart';
import 'package:mooze_mobile/shared/widgets/qr_scanner_view.dart';

import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));

const _btcAddress = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';
const _btcLegacyAddress = '1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2';
const _scannerPath = '/send-funds/scanner';

const _usdtEthereumInfo = CrossChainNetworkInfo(
  network: CrossChainNetwork.ethereum,
  displayName: 'Ethereum',
  tokenStandard: 'ERC-20',
);

/// USDT on TRON, Solana, TON and Ethereum; USDC on Base and Stellar.
const _routes = [
  tronInfo,
  solanaInfo,
  tonInfo,
  _usdtEthereumInfo,
  usdcBaseInfo,
  usdcStellarInfo,
];

/// The form check reads balances; these tests look at where the address
/// goes.
class _NoValidation extends SendValidationController {
  _NoValidation(super.ref);

  @override
  Future<void> validateTransaction() async {}
}

/// Loads the networks, as the wallet's home screen does before the send.
class _LoadsNetworks extends ConsumerWidget {
  const _LoadsNetworks({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(crossChainNetworksProvider);
    return child;
  }
}

void main() {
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

  /// What each opening of the send to another network was handed.
  late List<Object?> entries;

  /// The wallet's send form, its address field and clipboard suggestion,
  /// with the networks [routes] loaded unless [loaded] is false.
  Future<TestApp> open(
    WidgetTester tester, {
    List<CrossChainNetworkInfo> routes = _routes,
    bool loaded = true,
  }) async {
    entries = [];
    final repository = FakeCrossChainRepository()..networkList = Right(routes);
    const form = Scaffold(
      body: Column(children: [ClipboardAddressSuggestion(), AddressField()]),
    );
    final app = await pumpApp(
      tester,
      home: loaded ? const _LoadsNetworks(child: form) : form,
      routes: [
        GoRoute(
          path: CrossChainPaths.send,
          builder: (_, state) {
            entries.add(state.extra);
            return const Scaffold(body: Text('cross-chain send'));
          },
        ),
        GoRoute(
          path: _scannerPath,
          builder: (_, _) => const QRCodeScannerScreen(
            debugPreview: ColoredBox(color: Colors.black),
          ),
        ),
      ],
      overrides: [
        ...trackingOverrides(
          repository: repository,
          tracker: FakeCrossChainTracker(),
        ),
        sendValidationControllerProvider.overrideWith(_NoValidation.new),
      ],
    );
    await app.settle(tester);
    return app;
  }

  final crossChainSend = find.text('cross-chain send');
  final pasteButton = find.byTooltip(_t.wallet_send_address_paste);

  /// The send to another network opened once, with [address].
  void expectOpenedWith(String address) {
    expect(crossChainSend, findsOneWidget);
    expect(entries, hasLength(1));
    expect((entries.single! as CrossChainSendEntry).address, address);
  }

  group('the paste button', () {
    for (final (label, address) in [
      ('TRON', tronAddress),
      ('EVM', evmAddress),
      ('Solana', solanaAddress),
      ('Stellar', stellarAddress),
    ]) {
      testWidgets('opens the send to another network for a $label address', (
        tester,
      ) async {
        final app = await open(tester);
        copy(tester, '  $address\n');

        await tester.tap(pasteButton);
        await app.settle(tester);

        expectOpenedWith(address);
        // The wallet's form keeps no address of another network.
        expect(app.read(addressStateProvider), isEmpty);
        expect(app.read(addressControllerProvider).text, isEmpty);
      });
    }

    testWidgets('keeps a Bitcoin address on the wallet send', (tester) async {
      final app = await open(tester);
      copy(tester, _btcAddress);

      await tester.tap(pasteButton);
      await app.settle(tester);

      expect(crossChainSend, findsNothing);
      expect(app.read(addressControllerProvider).text, _btcAddress);
    });

    testWidgets('keeps the address where the feature is off', (tester) async {
      final app = await open(tester, routes: const []);
      copy(tester, tronAddress);

      await tester.tap(pasteButton);
      await app.settle(tester);

      expect(crossChainSend, findsNothing);
      expect(entries, isEmpty);
    });

    testWidgets('never loads the networks itself', (tester) async {
      final app = await open(tester, loaded: false);
      copy(tester, tronAddress);

      await tester.tap(pasteButton);
      await app.settle(tester);

      expect(crossChainSend, findsNothing);
      expect(app.container.exists(crossChainNetworksProvider), isFalse);
    });

    testWidgets('keeps an address of a network that is not offered', (
      tester,
    ) async {
      final app = await open(tester, routes: const [tronInfo]);
      copy(tester, evmAddress);

      await tester.tap(pasteButton);
      await app.settle(tester);

      expect(crossChainSend, findsNothing);
    });
  });

  group('the field', () {
    testWidgets('a pasted address of another network leaves the field', (
      tester,
    ) async {
      final app = await open(tester);

      await tester.enterText(find.byType(TextField), tronAddress);
      await app.settle(tester);

      expectOpenedWith(tronAddress);
      expect(app.read(addressControllerProvider).text, isEmpty);
      expect(app.read(addressStateProvider), isEmpty);
    });

    testWidgets('a part of an address stays in the field', (tester) async {
      final app = await open(tester);

      await tester.enterText(find.byType(TextField), '0xdAC17F958D2ee5');
      await app.settle(tester);

      expect(crossChainSend, findsNothing);
      expect(app.read(addressControllerProvider).text, '0xdAC17F958D2ee5');
    });

    testWidgets('back from the send to another network, the form is empty', (
      tester,
    ) async {
      final app = await open(tester);
      await tester.enterText(find.byType(TextField), tronAddress);
      await app.settle(tester);

      app.router.pop();
      await app.settle(tester);

      expect(find.byType(AddressField), findsOneWidget);
      expect(app.read(addressControllerProvider).text, isEmpty);
      expect(entries, hasLength(1), reason: 'opened once');
    });
  });

  group('the scanner', () {
    testWidgets('an address of another network replaces the scanner', (
      tester,
    ) async {
      final app = await open(tester);
      app.router.push(_scannerPath);
      await app.settle(tester);

      tester.widget<QrScannerView>(find.byType(QrScannerView)).onCode!(
        evmAddress,
      );
      await app.settle(tester);

      expectOpenedWith(evmAddress);
      expect(find.byType(QrScannerView), findsNothing);
      // Back from it: the wallet's send, not the scanner.
      app.router.pop();
      await app.settle(tester);
      expect(find.byType(AddressField), findsOneWidget);
      expect(find.byType(QrScannerView), findsNothing);
    });

    testWidgets('a Bitcoin address fills the wallet send as before', (
      tester,
    ) async {
      final app = await open(tester);
      app.router.push(_scannerPath);
      await app.settle(tester);

      tester.widget<QrScannerView>(find.byType(QrScannerView)).onCode!(
        _btcAddress,
      );
      await app.settle(tester);

      expect(crossChainSend, findsNothing);
      expect(app.read(addressControllerProvider).text, _btcAddress);
    });
  });

  group('the clipboard suggestion', () {
    testWidgets('offers an address of another network and opens its send', (
      tester,
    ) async {
      copy(tester, solanaAddress);
      final app = await open(tester);

      expect(find.text(_t.send_clipboard_address_found), findsOneWidget);
      await tester.tap(find.text(_t.send_clipboard_use));
      await app.settle(tester);

      expectOpenedWith(solanaAddress);
      expect(app.read(addressStateProvider), isEmpty);
    });

    testWidgets('offers nothing for it where the feature is off', (
      tester,
    ) async {
      copy(tester, solanaAddress);
      await open(tester, routes: const []);

      expect(find.text(_t.send_clipboard_address_found), findsNothing);
    });
  });

  group('crossChainRoutesForAddress', () {
    late WidgetRef ref;

    Future<void> pumpRef(WidgetTester tester) async {
      final repository = FakeCrossChainRepository()
        ..networkList = const Right(_routes);
      final app = await pumpApp(
        tester,
        home: _LoadsNetworks(
          child: Consumer(
            builder: (_, r, _) {
              ref = r;
              return const SizedBox();
            },
          ),
        ),
        overrides: trackingOverrides(
          repository: repository,
          tracker: FakeCrossChainTracker(),
        ),
      );
      await app.settle(tester);
    }

    testWidgets('gives the offered routes the address works on', (
      tester,
    ) async {
      await pumpRef(tester);

      expect(crossChainRoutesForAddress(ref, tronAddress), [tronInfo]);
      expect(crossChainRoutesForAddress(ref, ' $stellarAddress '), [
        usdcStellarInfo,
      ]);
      // An EVM address fits every offered EVM route, of both coins.
      expect(crossChainRoutesForAddress(ref, evmAddress), [
        _usdtEthereumInfo,
        usdcBaseInfo,
      ]);
    });

    testWidgets('gives none for the wallet own networks and for text', (
      tester,
    ) async {
      await pumpRef(tester);

      for (final text in [
        '',
        _btcAddress,
        // Base58, like a Solana address: still Bitcoin, the wallet pays it.
        _btcLegacyAddress,
        'bitcoin:$_btcAddress?amount=0.001',
        'not an address',
        'T${'1' * 200}',
      ]) {
        expect(crossChainRoutesForAddress(ref, text), isEmpty, reason: text);
      }
    });
  });

  // The steps after a detected address.
  group('the send to another network for a given address', () {
    Future<TestApp> openSend(WidgetTester tester, String address) async {
      final repository = FakeCrossChainRepository()
        ..networkList = const Right(_routes);
      final app = await pumpApp(
        tester,
        home: const _LoadsNetworks(child: SizedBox()),
        routes: crossChainRoutes,
        overrides: [
          ...trackingOverrides(
            repository: repository,
            tracker: FakeCrossChainTracker(),
          ),
          crossChainUsdtBalanceProvider.overrideWith(
            (ref) async => 1000 * 100000000,
          ),
        ],
      );
      await app.settle(tester);
      app.router.push(
        CrossChainPaths.send,
        extra: CrossChainSendEntry(address: address),
      );
      await app.settle(tester);
      return app;
    }

    final next = find.byKey(const ValueKey('cross_chain_send_next'));
    final notice = find.byKey(const ValueKey('cross_chain_send_detected'));
    Finder coin(CrossChainCoin c) =>
        find.byKey(ValueKey('cross_chain_coin_${c.name}'));
    Finder network(CrossChainNetwork n) =>
        find.byKey(ValueKey('cross_chain_network_${n.name}'));

    testWidgets('a TRON address goes straight to USDT on TRON', (tester) async {
      final app = await openSend(tester, tronAddress);

      expect(notice, findsOneWidget);
      expect(find.text(_t.cross_chain_send_detected('TRON')), findsOneWidget);
      // USDC has no TRON route: only USDT, already chosen.
      expect(coin(CrossChainCoin.usdt), findsOneWidget);
      expect(coin(CrossChainCoin.usdc), findsNothing);

      await tester.tap(next);
      await app.settle(tester);
      expect(network(CrossChainNetwork.tron), findsOneWidget);
      expect(network(CrossChainNetwork.solana), findsNothing);
      final state = app.read(crossChainSendControllerProvider);
      expect(state.network?.network, CrossChainNetwork.tron);
      expect(state.address, tronAddress);

      await tester.tap(next);
      await app.settle(tester);
      // The address step starts with the address, valid.
      expect(find.text(tronAddress), findsOneWidget);
      expect(
        app.read(crossChainSendControllerProvider).addressStatus.name,
        'valid',
      );
    });

    testWidgets('an EVM address offers both coins and only EVM networks', (
      tester,
    ) async {
      final app = await openSend(tester, evmAddress);

      expect(coin(CrossChainCoin.usdt), findsOneWidget);
      expect(coin(CrossChainCoin.usdc), findsOneWidget);
      await tester.tap(coin(CrossChainCoin.usdc));
      await app.settle(tester);
      await tester.tap(next);
      await app.settle(tester);

      // USDC on Base only: Stellar is not EVM. One network: chosen.
      expect(network(CrossChainNetwork.base), findsOneWidget);
      expect(network(CrossChainNetwork.stellar), findsNothing);
      expect(
        app.read(crossChainSendControllerProvider).network?.network,
        CrossChainNetwork.base,
      );

      // Back to the coin: USDT shows Ethereum alone.
      await tester.tap(find.byType(BackButton));
      await app.settle(tester);
      await tester.tap(coin(CrossChainCoin.usdt));
      await app.settle(tester);
      await tester.tap(next);
      await app.settle(tester);
      expect(network(CrossChainNetwork.ethereum), findsOneWidget);
      expect(network(CrossChainNetwork.tron), findsNothing);
      expect(network(CrossChainNetwork.base), findsNothing);
    });

    testWidgets('a Stellar address goes to USDC on Stellar', (tester) async {
      final app = await openSend(tester, stellarAddress);

      expect(coin(CrossChainCoin.usdc), findsOneWidget);
      expect(coin(CrossChainCoin.usdt), findsNothing);
      await tester.tap(next);
      await app.settle(tester);
      expect(
        app.read(crossChainSendControllerProvider).network?.network,
        CrossChainNetwork.stellar,
      );
    });

    testWidgets('without a given address, every coin and network shows', (
      tester,
    ) async {
      final app = await openSend(tester, 'not an address');

      expect(notice, findsNothing);
      expect(coin(CrossChainCoin.usdt), findsOneWidget);
      expect(coin(CrossChainCoin.usdc), findsOneWidget);
      expect(app.read(crossChainSendControllerProvider).address, isEmpty);
    });
  });
}
