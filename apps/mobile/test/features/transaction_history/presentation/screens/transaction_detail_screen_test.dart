import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart'
    show ChainDto, OperationKindDto, OperationStateDto, OutgoingOperationDto;
import 'package:mooze_mobile/features/transaction_history/presentation/screens/transaction_detail_screen.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail_row.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/hero_amount.dart';
import 'package:mooze_mobile/features/support/domain/service_company.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_info.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/peg_evidence_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/utils/peg_evidence.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/explorer/wallet_explorer_page.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../../support/fake_browser.dart';
import '../../../../support/fake_prices.dart';
import '../../../../support/fake_wallet.dart';
import '../../../../support/pump_app.dart';

final _t = lookupAppLocalizations(const Locale('pt'));

const _sendId =
    '1111111111111111111111111111111111111111111111111111111111111111';
const _receiveId =
    '2222222222222222222222222222222222222222222222222222222222222222';

Transaction _tx({
  TransactionType type = TransactionType.send,
  TransactionStatus status = TransactionStatus.confirmed,
  Blockchain blockchain = Blockchain.bitcoin,
  Asset asset = Asset.btc,
  int amount = 30000,
  int? confirmations,
  Asset? from,
  Asset? to,
  int? sent,
  int? received,
  String? sendTxId,
  String? receiveTxId,
  Blockchain? sendBlockchain,
  Blockchain? receiveBlockchain,
  String? destination,
  String? preimage,
}) => Transaction(
  id: _sendId,
  amount: BigInt.from(amount),
  blockchain: blockchain,
  asset: asset,
  type: type,
  status: status,
  createdAt: DateTime(2026, 11, 24, 10),
  confirmations: confirmations,
  fromAsset: from,
  toAsset: to,
  sentAmount: sent == null ? null : BigInt.from(sent),
  receivedAmount: received == null ? null : BigInt.from(received),
  sendTxId: sendTxId,
  receiveTxId: receiveTxId,
  sendBlockchain: sendBlockchain,
  receiveBlockchain: receiveBlockchain,
  destination: destination,
  preimage: preimage,
  feesSat: BigInt.from(282),
);

/// A browser that cannot open links, seen through the platform channels.
///
/// Opening a link fails once [launch] completes; copying it to the
/// clipboard is recorded in [copies] at once and finishes when [copy]
/// completes. Both complete at once unless the test holds them.
class _BrokenBrowser {
  _BrokenBrowser({bool holdLaunch = false, bool holdCopy = false}) {
    if (!holdLaunch) launch.complete();
    if (!holdCopy) copy.complete();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const urlLauncher = MethodChannel('plugins.flutter.io/url_launcher');
    messenger.setMockMethodCallHandler(urlLauncher, (call) async {
      launches.add((call.arguments as Map)['url'] as String);
      await launch.future;
      throw PlatformException(code: 'ACTIVITY_NOT_FOUND');
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copies.add((call.arguments as Map)['text'] as String);
        await copy.future;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(urlLauncher, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
  }

  final launch = Completer<void>();
  final copy = Completer<void>();
  final List<String> launches = [];
  final List<String> copies = [];
}

const _linkCopied =
    'Não foi possível abrir o navegador. Link copiado para área de '
    'transferência.';

/// The text of the hero amount: sign, digits and unit.
String _heroText(WidgetTester tester) {
  final hero = find.descendant(
    of: find.byType(HeroAmount),
    matching: find.byType(RichText),
  );
  return tester.widget<RichText>(hero.first).text.toPlainText();
}

/// The color of the hero digits.
Color? _heroColor(WidgetTester tester) {
  final hero = find.descendant(
    of: find.byType(HeroAmount),
    matching: find.byType(RichText),
  );
  return tester.widget<RichText>(hero.first).text.style?.color;
}

void main() {
  Future<TestApp> open(
    WidgetTester tester,
    Transaction tx, {
    Locale locale = const Locale('pt'),
    Stream<List<Transaction>>? history,
    List<PegRecord> pegs = const [],
    List<OutgoingOperationDto> operations = const [],
    String? unblinding,
  }) async {
    final wallet = await FakeWallet.connect();
    wallet.core
      ..returns(#opsList, operations)
      ..returns<String?>(#liquidUnblinding, unblinding);
    final app = await pumpApp(
      tester,
      home: TransactionDetailScreen(transaction: tx),
      wallet: wallet,
      locale: locale,
      overrides: [
        seededPrices({
          Asset.btc: 500000,
          Asset.lbtc: 500000,
          Asset.usdt: 5,
          Asset.depix: 1,
        }),
        currencySymbolProvider.overrideWithValue(r'R$'),
        if (history != null)
          v2LegacyTransactionsProvider.overrideWith((ref) => history),
        pegEvidenceProvider.overrideWith(
          (ref) => Stream.value(PegEvidence(pegs)),
        ),
      ],
    );
    await app.settle(tester);
    return app;
  }

  // The screen follows the wallet history while it is open: a peg that
  // completes, or a send that turns out to be the funding of a peg, shows
  // without leaving the screen.
  group('the transaction as the history has it now', () {
    Transaction pegIn(TransactionStatus status) => _tx(
      type: TransactionType.swap,
      status: status,
      blockchain: Blockchain.liquid,
      asset: Asset.lbtc,
      amount: 29000,
      from: Asset.btc,
      to: Asset.lbtc,
      sent: 30000,
      received: 29000,
      sendTxId: _sendId,
      receiveTxId: _receiveId,
      sendBlockchain: Blockchain.bitcoin,
      receiveBlockchain: Blockchain.liquid,
    );

    testWidgets('a swap that completes shows completed', (tester) async {
      final history = StreamController<List<Transaction>>();
      addTearDown(history.close);
      final app = await open(
        tester,
        pegIn(TransactionStatus.pending),
        history: history.stream,
      );
      expect(find.text('Troca em andamento'), findsOneWidget);

      history.add([pegIn(TransactionStatus.confirmed)]);
      await app.settle(tester);

      expect(find.text('Troca concluída'), findsOneWidget);
      expect(find.text('Troca em andamento'), findsNothing);
      await app.close(tester);
    });

    testWidgets('a send joined into a swap shows the swap', (tester) async {
      final history = StreamController<List<Transaction>>();
      addTearDown(history.close);
      final app = await open(tester, _tx(), history: history.stream);
      expect(find.text('Troca concluída'), findsNothing);

      // The swap row takes the id of neither leg.
      final swap = pegIn(TransactionStatus.confirmed);
      history.add([
        Transaction(
          id: '${_sendId}_${_receiveId}_swap',
          amount: swap.amount,
          blockchain: swap.blockchain,
          asset: swap.asset,
          type: swap.type,
          status: swap.status,
          createdAt: swap.createdAt,
          fromAsset: swap.fromAsset,
          toAsset: swap.toAsset,
          sentAmount: swap.sentAmount,
          receivedAmount: swap.receivedAmount,
          sendTxId: swap.sendTxId,
          receiveTxId: swap.receiveTxId,
          sendBlockchain: swap.sendBlockchain,
          receiveBlockchain: swap.receiveBlockchain,
        ),
      ]);
      await app.settle(tester);

      expect(find.text('Troca concluída'), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a transaction the history no longer has stays as it was', (
      tester,
    ) async {
      final history = StreamController<List<Transaction>>();
      addTearDown(history.close);
      final app = await open(
        tester,
        pegIn(TransactionStatus.pending),
        history: history.stream,
      );

      history.add([
        Transaction(
          id: '3333333333333333333333333333333333333333333333333333333333333333',
          amount: BigInt.from(1000),
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.receive,
          status: TransactionStatus.confirmed,
          createdAt: DateTime(2026, 11, 24, 11),
        ),
      ]);
      await app.settle(tester);

      expect(find.text('Troca em andamento'), findsOneWidget);
      await app.close(tester);
    });
  });

  // The app bar names a company only where the wallet knows which one it was.
  group('the company of the operation', () {
    ServiceOperation? operation(WidgetTester tester) {
      final button = find.byType(ServiceCompanyInfoButton);
      return button.evaluate().isEmpty
          ? null
          : tester.widget<ServiceCompanyInfoButton>(button).operation;
    }

    final pegIn = _tx(
      type: TransactionType.swap,
      blockchain: Blockchain.liquid,
      asset: Asset.lbtc,
      from: Asset.btc,
      to: Asset.lbtc,
      sent: 30000,
      received: 29000,
      sendTxId: _sendId,
      receiveTxId: _receiveId,
      sendBlockchain: Blockchain.bitcoin,
      receiveBlockchain: Blockchain.liquid,
    );
    final record = PegRecord(
      orderId: 'order-1',
      isPegIn: true,
      amountSat: BigInt.from(30000),
      createdAt: DateTime(2026, 11, 24, 10),
      status: pegEvidenceStatusCompleted,
      fundingTxId: _sendId,
      payoutTxId: _receiveId,
    );

    testWidgets('a swap inside Liquid ran on the SideSwap market', (
      tester,
    ) async {
      final app = await open(
        tester,
        _tx(
          type: TransactionType.swap,
          blockchain: Blockchain.liquid,
          asset: Asset.usdt,
          from: Asset.lbtc,
          to: Asset.usdt,
          sent: 100000,
          received: 1099900000,
        ),
      );
      expect(operation(tester), ServiceOperation.liquidSwap);
      await app.close(tester);
    });

    testWidgets('a peg this phone recorded ran on SideSwap, also while only '
        'its deposit shows', (tester) async {
      var app = await open(tester, pegIn, pegs: [record]);
      expect(operation(tester), ServiceOperation.peg);
      await app.close(tester);

      app = await open(tester, _tx(), pegs: [record]);
      expect(operation(tester), ServiceOperation.peg);
      await app.close(tester);
    });

    /// The value of the row [label], as its copy button gives it.
    String? copied(WidgetTester tester, String label) {
      final rows = tester
          .widgetList<DetailRow>(find.byType(DetailRow))
          .where((row) => row.label == label);
      if (rows.isEmpty) return null;
      expect(rows.single.copyable, isTrue);
      return rows.single.copyValue;
    }

    final swap = _tx(
      type: TransactionType.swap,
      blockchain: Blockchain.liquid,
      asset: Asset.usdt,
      from: Asset.lbtc,
      to: Asset.usdt,
      sent: 100000,
      received: 1099900000,
    );
    OutgoingOperationDto accepted({
      String txid = _sendId,
      OperationKindDto kind = OperationKindDto.assetSwap,
    }) => OutgoingOperationDto(
      localId: 'op-1',
      kind: kind,
      wallet: ChainDto.liquid,
      state: OperationStateDto.succeeded,
      blocks: const [],
      createdAtMs: BigInt.from(1700000000000),
      destination: 'SideSwap',
      amountSat: BigInt.from(100000),
      feeSat: BigInt.zero,
      txid: txid,
      quoteId: '8123',
    );

    // What the support of SideSwap asks for first.
    testWidgets('a peg shows its order to copy, and writes it to SideSwap', (
      tester,
    ) async {
      final browser = FakeBrowser(tester);
      final app = await open(tester, pegIn, pegs: [record]);
      expect(copied(tester, _t.converting_details_order_id), 'order-1');
      expect(copied(tester, _t.tx_detail_quote_id), isNull);

      await tester.tap(find.byType(ServiceCompanyInfoButton));
      await app.settle(tester);
      await tester.tap(find.text(_t.company_info_contact('SideSwap')));
      await app.settle(tester);
      final body = browser.launches.single.queryParameters['body']!;
      expect(body, contains('Operation: Peg, BTC for L-BTC\r\n'));
      expect(body, contains('Transaction: $_sendId\r\n'));
      expect(body, contains('Order ID: order-1\r\n'));
      await app.close(tester);
    });

    testWidgets('a swap shows its quote to copy, and writes it to SideSwap', (
      tester,
    ) async {
      final browser = FakeBrowser(tester);
      final app = await open(tester, swap, operations: [accepted()]);
      expect(copied(tester, _t.tx_detail_quote_id), '8123');
      expect(copied(tester, _t.converting_details_order_id), isNull);

      await tester.tap(find.byType(ServiceCompanyInfoButton));
      await app.settle(tester);
      await tester.tap(find.text(_t.company_info_contact('SideSwap')));
      await app.settle(tester);
      final body = browser.launches.single.queryParameters['body']!;
      expect(body, contains('Operation: Swap, L-BTC for USDT\r\n'));
      expect(body, contains('Transaction: $_sendId\r\n'));
      expect(body, contains('Quote ID: 8123\r\n'));
      await app.close(tester);
    });

    testWidgets('a swap this phone did not make has no quote', (tester) async {
      final app = await open(
        tester,
        swap,
        operations: [accepted(txid: _receiveId)],
      );
      expect(copied(tester, _t.tx_detail_quote_id), isNull);
      await app.close(tester);
    });

    testWidgets('a BTC and L-BTC pair without a record names no one', (
      tester,
    ) async {
      final app = await open(tester, pegIn);
      expect(operation(tester), isNull);
      await app.close(tester);
    });

    testWidgets('a plain send or receive names no one', (tester) async {
      for (final type in [TransactionType.send, TransactionType.receive]) {
        final app = await open(tester, _tx(type: type));
        expect(operation(tester), isNull, reason: '$type');
        await app.close(tester);
      }
    });
  });

  group('the fiat value', () {
    testWidgets('reads as the current value in the hero', (tester) async {
      final app = await open(tester, _tx());

      expect(
        find.textContaining(r'0,0003 BTC  •  Valor atual: R$ 150,00'),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('reads as the current value in English and Spanish', (
      tester,
    ) async {
      for (final (locale, text) in [
        (const Locale('en'), r'0.0003 BTC  •  Current value: R$ 150.00'),
        (const Locale('es'), r'0,0003 BTC  •  Valor actual: R$ 150,00'),
      ]) {
        final app = await open(tester, _tx(), locale: locale);
        expect(find.textContaining(text), findsOneWidget, reason: '$locale');
        await app.close(tester);
      }
    });

    testWidgets('reads as the current value on both sides of a swap', (
      tester,
    ) async {
      final swap = _tx(
        type: TransactionType.swap,
        blockchain: Blockchain.liquid,
        asset: Asset.usdt,
        from: Asset.lbtc,
        to: Asset.usdt,
        sent: 100000,
        // 10.999 USDt.
        received: 1099900000,
      );
      final app = await open(tester, swap);

      expect(find.text(r'Valor atual: R$ 500,00'), findsOneWidget);
      // R$ 54,995, cut to the cent, never R$ 55,00.
      expect(find.text(r'Valor atual: R$ 54,99'), findsWidgets);
      await app.close(tester);
    });
  });

  group('the sign of the hero', () {
    testWidgets('a send leaves, a receive arrives', (tester) async {
      var app = await open(tester, _tx());
      expect(_heroText(tester), '− 30.000 sats');
      await app.close(tester);

      app = await open(tester, _tx(type: TransactionType.receive));
      expect(_heroText(tester), '+ 30.000 sats');
      final context = tester.element(find.byType(HeroAmount));
      expect(_heroColor(tester), context.colors.positiveColor);
      await app.close(tester);
    });

    testWidgets('a swap and a peg show what they brought in', (tester) async {
      final swap = _tx(
        type: TransactionType.swap,
        blockchain: Blockchain.liquid,
        asset: Asset.usdt,
        from: Asset.lbtc,
        to: Asset.usdt,
        sent: 100000,
        received: 1099900000,
      );
      var app = await open(tester, swap);
      // The exact stablecoin amount, not 11,00, in the hero and the strip.
      expect(_heroText(tester), '+ 10,999 USDT');
      expect(find.text('10,999 USDT'), findsOneWidget);
      expect(find.text('100.000 sats'), findsOneWidget);
      await app.close(tester);

      final peg = _tx(
        type: TransactionType.swap,
        blockchain: Blockchain.liquid,
        asset: Asset.lbtc,
        from: Asset.btc,
        to: Asset.lbtc,
        sent: 100000,
        received: 99000,
        sendTxId: _sendId,
        receiveTxId: _receiveId,
        sendBlockchain: Blockchain.bitcoin,
        receiveBlockchain: Blockchain.liquid,
      );
      app = await open(tester, peg);
      expect(_heroText(tester), '+ 99.000 sats');
      await app.close(tester);
    });

    testWidgets('a swap that gave the coins back has no sign and no green', (
      tester,
    ) async {
      final refund = _tx(
        type: TransactionType.swap,
        amount: 2800,
        from: Asset.btc,
        to: Asset.btc,
        sent: 3000,
        received: 2800,
        sendTxId: _sendId,
        receiveTxId: _receiveId,
        sendBlockchain: Blockchain.bitcoin,
        receiveBlockchain: Blockchain.bitcoin,
      );
      final app = await open(tester, refund);

      expect(_heroText(tester), '2.800 sats');
      final context = tester.element(find.byType(HeroAmount));
      expect(_heroColor(tester), context.colors.textPrimary);
      expect(_heroColor(tester), isNot(context.colors.positiveColor));
      await app.close(tester);
    });

    testWidgets('a redeposit moved no money in or out', (tester) async {
      final app = await open(
        tester,
        _tx(type: TransactionType.redeposit, amount: 500),
      );

      expect(_heroText(tester), '500 sats');
      await app.close(tester);
    });

    testWidgets('a replaced send keeps its sign, struck through', (
      tester,
    ) async {
      final app = await open(
        tester,
        _tx(status: TransactionStatus.replaced, confirmations: 0),
      );

      expect(_heroText(tester), '− 30.000 sats');
      final hero = find.descendant(
        of: find.byType(HeroAmount),
        matching: find.byType(RichText),
      );
      expect(
        tester.widget<RichText>(hero.first).text.style?.decoration,
        TextDecoration.lineThrough,
      );
      await app.close(tester);
    });
  });

  group('the confirmations', () {
    Future<void> expectLine(
      WidgetTester tester,
      Transaction tx,
      String? line,
    ) async {
      final app = await open(tester, tx);
      if (line != null) {
        expect(find.text(line), findsOneWidget, reason: '$tx');
      }
      expect(
        find.textContaining('confirmações'),
        line == null ? findsNothing : findsOneWidget,
        reason: '$tx',
      );
      await app.close(tester);
    }

    testWidgets('count up to six on Bitcoin', (tester) async {
      await expectLine(
        tester,
        _tx(type: TransactionType.receive, confirmations: 3),
        '3/6 confirmações',
      );
      await expectLine(
        tester,
        _tx(type: TransactionType.receive, confirmations: 6),
        '6+ confirmações',
      );
      await expectLine(
        tester,
        _tx(
          type: TransactionType.receive,
          status: TransactionStatus.pending,
          confirmations: 0,
        ),
        '0/6 confirmações',
      );
    });

    testWidgets('count up to two on Liquid', (tester) async {
      Transaction liquid(int count) => _tx(
        type: TransactionType.receive,
        blockchain: Blockchain.liquid,
        asset: Asset.lbtc,
        confirmations: count,
      );
      await expectLine(tester, liquid(1), '1/2 confirmações');
      await expectLine(tester, liquid(2), '2+ confirmações');
    });

    testWidgets('show nothing when the count is unknown, or for a replaced '
        'send', (tester) async {
      await expectLine(tester, _tx(type: TransactionType.receive), null);
      await expectLine(
        tester,
        _tx(status: TransactionStatus.replaced, confirmations: 0),
        null,
      );
    });
  });

  // Whoever has the link sees the amounts: it is made when the user asks,
  // and after the warning.
  group('the amounts in the explorer', () {
    const unblinding = '1000,asset,blinder,blinder';
    final page = walletExplorerPage(Blockchain.liquid, _sendId)!.url;
    final received = _tx(
      type: TransactionType.receive,
      blockchain: Blockchain.liquid,
      asset: Asset.lbtc,
    );

    Future<void> tap(WidgetTester tester, TestApp app, String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pump();
      await tester.tap(find.text(text));
      await app.settle(tester);
    }

    testWidgets('open only after the warning is accepted', (tester) async {
      final browser = FakeBrowser(tester);
      final app = await open(tester, received, unblinding: unblinding);
      final [asked] = app.wallet!.core.callsTo(#liquidUnblinding);
      expect(asked.arg<String>('txid'), _sendId);

      await tap(tester, app, _t.tx_reveal_action);
      expect(find.text(_t.tx_reveal_message), findsOneWidget);
      await tap(tester, app, _t.common_cancel);
      expect(find.text(_t.tx_reveal_message), findsNothing);
      expect(browser.launches, isEmpty);

      await tap(tester, app, _t.tx_reveal_action);
      await tap(tester, app, _t.tx_reveal_confirm);
      expect(browser.launches, [Uri.parse('$page#blinded=$unblinding')]);
      await app.close(tester);
    });

    testWidgets('stay out of the usual link', (tester) async {
      final browser = FakeBrowser(tester);
      final app = await open(tester, received, unblinding: unblinding);
      await tap(tester, app, _t.pix_deposit_view_explorer);
      expect(browser.launches, [page]);
      await app.close(tester);
    });

    testWidgets('are not offered with nothing to reveal, nor on Bitcoin', (
      tester,
    ) async {
      var app = await open(tester, received);
      expect(find.text(_t.pix_deposit_view_explorer), findsOneWidget);
      expect(find.text(_t.tx_reveal_action), findsNothing);
      await app.close(tester);

      app = await open(tester, _tx(), unblinding: unblinding);
      expect(find.text(_t.tx_reveal_action), findsNothing);
      expect(app.wallet!.core.callsTo(#liquidUnblinding), isEmpty);
      await app.close(tester);
    });
  });

  group('a link the browser cannot open', () {
    final lightning = _tx(
      blockchain: Blockchain.lightning,
      destination: 'lnbc1invoice',
      preimage: 'ab' * 32,
    );
    final links = {
      'Ver no Explorer': (
        _tx(),
        '${walletExplorerPage(Blockchain.bitcoin, _sendId)!.url}',
      ),
      'Validar Pagamento': (
        lightning,
        'https://validate-payment.com/?invoice=lnbc1invoice'
            '&preimage=${'ab' * 32}',
      ),
    };

    /// Opens the details of [tx] over a home screen, so a test can leave
    /// them, and taps the link [label].
    Future<TestApp> openAndTap(
      WidgetTester tester,
      Transaction tx,
      String label,
    ) async {
      final app = await pumpApp(
        tester,
        home: const Scaffold(body: Text('home')),
        routes: [
          GoRoute(
            path: '/tx',
            builder: (_, _) => TransactionDetailScreen(transaction: tx),
          ),
        ],
        overrides: [
          seededPrices({Asset.btc: 500000}),
        ],
      );
      unawaited(app.router.push('/tx'));
      await app.settle(tester);
      await tester.ensureVisible(find.text(label));
      await tester.pump();
      await tester.tap(find.text(label));
      await tester.pump();
      return app;
    }

    /// Leaves the details for the home screen.
    Future<void> leave(WidgetTester tester, TestApp app) async {
      app.router.pop();
      await app.settle(tester);
      expect(find.byType(TransactionDetailScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    }

    for (final MapEntry(key: label, value: (tx, url)) in links.entries) {
      testWidgets('"$label" copies the link and says so', (tester) async {
        final browser = _BrokenBrowser();
        final app = await openAndTap(tester, tx, label);
        await tester.pump();

        expect(browser.launches, [url]);
        expect(browser.copies, [url]);
        expect(find.text(_linkCopied), findsOneWidget);
        await app.close(tester);
      });

      testWidgets('"$label" stays quiet when the screen closes while the '
          'link is copied', (tester) async {
        final browser = _BrokenBrowser(holdCopy: true);
        final app = await openAndTap(tester, tx, label);
        expect(browser.copies, [url]);

        await leave(tester, app);
        browser.copy.complete();
        await tester.pump();

        // The details are gone: no lookup on their context, no message.
        expect(tester.takeException(), isNull);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.text(_linkCopied), findsNothing);
        await app.close(tester);
      });

      testWidgets('"$label" copies nothing when the screen closes while the '
          'browser opens', (tester) async {
        final browser = _BrokenBrowser(holdLaunch: true);
        final app = await openAndTap(tester, tx, label);
        expect(browser.launches, [url]);

        await leave(tester, app);
        browser.launch.complete();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(browser.copies, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
        await app.close(tester);
      });
    }
  });
}
