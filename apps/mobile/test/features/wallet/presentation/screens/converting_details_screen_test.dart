import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/swap/domain/usecases/peg_tracker.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/conversion_strip.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_detail_scaffold.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_status_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/hero_amount.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/in_card_action_button.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/converting_details_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/converting_completed_view.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/prices/store/locale_string_provider.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

import '../../../../support/fake_browser.dart';

/// Price quotes without network or cache access.
class _FakeQuotes extends StateNotifier<PriceQuotes>
    implements PriceQuotesNotifier {
  _FakeQuotes() : super(PriceQuotes.initial(Currency.brl));

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The pending swaps, without storage.
class _FakeSwaps extends PendingSwapsNotifier {
  _FakeSwaps(this.swaps);

  final List<PendingSwap> swaps;

  @override
  List<PendingSwap> build() => swaps;

  /// The reconciler retires every swap: their credits reached the wallet.
  void retireAll() => state = [];

  @override
  void clear(String localId) => state = [
    for (final s in state)
      if (s.localId != localId) s,
  ];
}

/// A peg-in of 100 000 sats in [phase], or a peg-out with [pegOut].
PendingSwap _swap(
  PendingSwapPhase phase, {
  String? txId,
  String? errorMessage,
  String? pegOrderId,
  bool pegOut = false,
}) => PendingSwap(
  localId: 'local-1',
  fromAsset: pegOut ? Asset.lbtc : Asset.btc,
  toAsset: pegOut ? Asset.btc : Asset.lbtc,
  sentAmount: BigInt.from(100000),
  estimatedReceivedAmount: BigInt.from(99000),
  destination: 'lq1qqdestination',
  phase: phase,
  createdAt: DateTime(2026, 11, 9, 14, 30),
  breezSwapId: 'swap-1',
  breezTxId: txId,
  errorMessage: errorMessage,
  pegOrderId: pegOrderId,
);

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  late _FakeSwaps store;

  /// The details of `local-1` with [swaps] pending, in [locale].
  Future<void> pump(
    WidgetTester tester,
    List<PendingSwap> swaps, {
    Locale locale = const Locale('pt'),
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pendingSwapsProvider.overrideWith(() => store = _FakeSwaps(swaps)),
          priceQuotesProvider.overrideWith((ref) => _FakeQuotes()),
          currencySymbolProvider.overrideWithValue(r'R$'),
          localeStringProvider.overrideWithValue('pt_BR'),
          ...overrides,
        ],
        child: MaterialApp.router(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          routerConfig: GoRouter(
            initialLocation: '/details',
            routes: [
              GoRoute(path: '/home', builder: (_, _) => const Text('home')),
              GoRoute(
                path: '/details',
                builder: (_, _) =>
                    const ConvertingDetailsScreen(localId: 'local-1'),
              ),
            ],
          ),
        ),
      ),
    );
    // The step in progress breathes, so the screen never settles.
    await tester.pump(const Duration(seconds: 2));
  }

  List<TxStepState> steps(WidgetTester tester) => [
    for (final step
        in tester.widget<TxStatusPanel>(find.byType(TxStatusPanel)).steps)
      step.state,
  ];

  testWidgets('a swap in progress has the layout of a transaction detail: '
      'the coins and the expected amount, the status track, the conversion, '
      'a note, and the identifiers', (tester) async {
    await pump(tester, [_swap(PendingSwapPhase.broadcasted, txId: 'ab' * 32)]);

    expect(find.byType(TxDetailScaffold), findsOneWidget);
    expect(find.text(t.converting_details_title), findsOneWidget);
    expect(find.byType(HeroSwapIcon), findsOneWidget);
    expect(find.text(t.tx_detail_expected), findsOneWidget);
    expect(
      tester.widget<TxStatusPanel>(find.byType(TxStatusPanel)).title,
      t.converting_details_phase_awaiting_confirmations,
    );
    expect(steps(tester), [
      TxStepState.done,
      TxStepState.done,
      TxStepState.active,
    ]);
    final strip = tester.widget<ConversionStrip>(find.byType(ConversionStrip));
    expect(strip.from.amountInSats, BigInt.from(100000));
    expect(strip.to.amountInSats, BigInt.from(99000));
    expect(
      find.text(t.converting_details_explanation_broadcasted_peg_in),
      findsOneWidget,
    );
    expect(find.text(t.converting_details_swap_id), findsOneWidget);
    expect(find.text(t.converting_details_bitcoin_send_tx), findsOneWidget);
    // The lockup of a peg-in is on Bitcoin.
    final explorer = tester.widget<InCardActionButton>(
      find.byType(InCardActionButton),
    );
    expect(explorer.subtitle, 'Bitcoin');
  });

  testWidgets('the bar names SideSwap for a peg with its order, and no one '
      'for a swap of an older version', (tester) async {
    await pump(tester, [
      _swap(PendingSwapPhase.needsAttention, pegOrderId: 'order-1'),
    ]);
    await tester.tap(find.byTooltip(t.company_info_tooltip));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(t.company_info_title('SideSwap')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, [_swap(PendingSwapPhase.refundable)]);
    expect(find.byTooltip(t.company_info_tooltip), findsNothing);
  });

  testWidgets('each phase moves the track', (tester) async {
    await pump(tester, [_swap(PendingSwapPhase.preparing)]);
    expect(steps(tester), [
      TxStepState.active,
      TxStepState.upcoming,
      TxStepState.upcoming,
    ]);
    // Without a lockup transaction there is nothing to open.
    expect(find.byType(InCardActionButton), findsNothing);

    // A new scope, so the swaps load again.
    await tester.pumpWidget(const SizedBox());
    await pump(tester, [_swap(PendingSwapPhase.broadcasting)]);
    expect(steps(tester), [
      TxStepState.done,
      TxStepState.active,
      TxStepState.upcoming,
    ]);
  });

  testWidgets('a failed swap explains the failure in its own words, never '
      'the stored text, and strikes the amount through', (tester) async {
    await pump(tester, [
      _swap(PendingSwapPhase.failed, errorMessage: 'Fee too low'),
    ]);

    expect(find.text(t.converting_details_explanation_failed), findsOneWidget);
    expect(find.text('Fee too low'), findsNothing);
    expect(steps(tester)[1], TxStepState.failed);
    expect(
      tester.widget<HeroAmount>(find.byType(HeroAmount)).struckThrough,
      isTrue,
    );
  });

  // The deposit may be on the network: the screen says it is checking, and
  // offers nothing to retry.
  testWidgets('a conversion whose deposit is unknown says it is being '
      'checked', (tester) async {
    await pump(tester, [_swap(PendingSwapPhase.unknown)]);

    expect(
      tester.widget<TxStatusPanel>(find.byType(TxStatusPanel)).title,
      t.converting_details_phase_unknown,
    );
    expect(find.text(t.converting_details_explanation_unknown), findsOneWidget);
    expect(steps(tester), [
      TxStepState.done,
      TxStepState.active,
      TxStepState.upcoming,
    ]);
    expect(find.text(t.converting_details_refund_button), findsNothing);
    expect(
      tester.widget<HeroAmount>(find.byType(HeroAmount)).struckThrough,
      isFalse,
    );
  });

  testWidgets('a refundable swap explains the refund instead of the '
      'phase', (tester) async {
    await pump(tester, [_swap(PendingSwapPhase.refundable)]);

    expect(find.text(t.converting_details_refund_title), findsOneWidget);
    expect(find.text(t.converting_details_refund_message), findsOneWidget);
    expect(
      find.text(t.converting_details_explanation_refundable),
      findsNothing,
    );
    expect(steps(tester).last, TxStepState.failed);
    expect(
      tester.widget<HeroSwapIcon>(find.byType(HeroSwapIcon)).isRefund,
      isTrue,
    );
  });

  testWidgets('a swap that finishes while the screen is open turns into '
      'the scene of its two coins, and its button leads home', (tester) async {
    await pump(tester, [_swap(PendingSwapPhase.broadcasted, txId: 'ab' * 32)]);

    store.retireAll();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    final completed = tester.widget<ConvertingCompletedView>(
      find.byType(ConvertingCompletedView),
    );
    expect(completed.fromAsset, Asset.btc);
    expect(completed.toAsset, Asset.lbtc);
    expect(find.byType(TxDetailScaffold), findsNothing);
    expect(find.text(t.converting_details_completed_title), findsOneWidget);
    expect(find.text(t.converting_details_completed_message), findsOneWidget);

    await tester.tap(find.text(t.converting_details_back_to_home));
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });

  // Opened after the swap left, the screen knows neither of its coins.
  testWidgets('a swap already gone when the screen opens shows the '
      'completed state without the scene, and its button leads home', (
    tester,
  ) async {
    await pump(tester, []);

    expect(
      tester.widget<PixStatusView>(find.byType(PixStatusView)).kind,
      PixStatusKind.success,
    );
    expect(find.text(t.converting_details_completed_title), findsOneWidget);
    expect(find.byType(ConvertingCompletedView), findsNothing);

    await tester.tap(find.text(t.converting_details_back_to_home));
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('the screen speaks the language of the app', (tester) async {
    final en = lookupAppLocalizations(const Locale('en'));
    await pump(tester, [
      _swap(PendingSwapPhase.broadcasted),
    ], locale: const Locale('en'));

    expect(find.text(en.converting_details_title), findsOneWidget);
    expect(find.text(en.tx_detail_expected), findsOneWidget);
    expect(find.text(en.converting_details_help_footer), findsOneWidget);
  });

  // SideSwap ended the peg without paying it out. The screen says what
  // becomes of the deposit, gives the order id and leads to support. The
  // chain-swap footer, which says the funds wait in a contract, stays out.
  group('a peg that needs attention', () {
    String? statusTitle(WidgetTester tester) =>
        tester.widget<TxStatusPanel>(find.byType(TxStatusPanel)).title;

    testWidgets('below the minimum, a peg-in says the BTC is not lost and '
        'leads to support', (tester) async {
      await pump(tester, [
        _swap(
          PendingSwapPhase.needsAttention,
          txId: 'tx-1',
          pegOrderId: 'order-1',
        ),
      ]);

      expect(statusTitle(tester), t.converting_details_phase_needs_attention);
      expect(steps(tester), [
        TxStepState.done,
        TxStepState.done,
        TxStepState.failed,
      ]);
      expect(
        tester.widget<HeroAmount>(find.byType(HeroAmount)).struckThrough,
        isTrue,
      );
      expect(find.text(t.converting_details_attention_title), findsOneWidget);
      expect(
        find.text(t.converting_details_attention_below_minimum_peg_in),
        findsOneWidget,
      );
      expect(find.text(t.converting_details_order_id), findsOneWidget);
      expect(find.text(t.company_info_contact('SideSwap')), findsOneWidget);
      expect(find.text(t.support_contact_button), findsNothing);
      expect(find.text(t.converting_details_help_footer), findsNothing);
    });

    // The support of SideSwap recovers the BTC of a peg-in below the minimum:
    // the text never tells the user that SideSwap keeps it.
    for (final (locale, notLost, support, keeps) in const [
      (
        Locale('pt'),
        'seus fundos não estão perdidos',
        'o suporte da sideswap pode ajudar a recuperá-los',
        'não devolve',
      ),
      (
        Locale('en'),
        'your funds are not lost',
        'sideswap support can help you recover them',
        'does not return',
      ),
      (
        Locale('es'),
        'tus fondos no están perdidos',
        'el soporte de sideswap puede ayudarte a recuperarlos',
        'no devuelve',
      ),
    ]) {
      testWidgets('in ${locale.languageCode}, below the minimum, a peg-in '
          'says the funds are not lost and support recovers them', (
        tester,
      ) async {
        final l = lookupAppLocalizations(locale);
        await pump(tester, [
          _swap(
            PendingSwapPhase.needsAttention,
            txId: 'tx-1',
            pegOrderId: 'order-1',
          ),
        ], locale: locale);

        final text = l.converting_details_attention_below_minimum_peg_in;
        expect(find.text(text), findsOneWidget);
        expect(text.toLowerCase(), contains(notLost));
        expect(text.toLowerCase(), contains(support));
        expect(text.toLowerCase(), isNot(contains(keeps)));
        expect(find.text(l.converting_details_order_id), findsOneWidget);
        expect(find.text('order-1'), findsOneWidget);
        expect(find.text(l.company_info_contact('SideSwap')), findsOneWidget);
      });
    }

    testWidgets('below the minimum, a peg-out says the L-BTC comes back', (
      tester,
    ) async {
      await pump(tester, [
        _swap(
          PendingSwapPhase.needsAttention,
          pegOrderId: 'order-1',
          pegOut: true,
        ),
      ]);

      expect(
        find.text(t.converting_details_attention_below_minimum_peg_out),
        findsOneWidget,
      );
      expect(
        find.text(t.converting_details_attention_below_minimum_peg_in),
        findsNothing,
      );
    });

    testWidgets('a failed order says so, without the stored text', (
      tester,
    ) async {
      await pump(tester, [
        _swap(
          PendingSwapPhase.needsAttention,
          pegOrderId: 'order-1',
          errorMessage: 'Ordem não encontrada',
        ),
      ]);

      expect(find.text('Ordem não encontrada'), findsNothing);
      expect(find.text(t.converting_details_attention_failed), findsOneWidget);
      expect(
        find.text(t.converting_details_attention_below_minimum_peg_in),
        findsNothing,
      );
    });

    testWidgets('its support action writes to SideSwap with the order', (
      tester,
    ) async {
      final browser = FakeBrowser(tester);
      await pump(tester, [
        _swap(
          PendingSwapPhase.needsAttention,
          pegOrderId: 'order-1',
          txId: 'funding-tx',
        ),
      ]);

      final contact = find.text(t.company_info_contact('SideSwap'));
      await tester.ensureVisible(contact);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(contact);
      await tester.pump(const Duration(seconds: 1));

      final email = browser.launches.single;
      expect(email.path, 'hello@sideswap.io');
      final body = email.queryParameters['body']!;
      expect(body, contains('Operation: Peg, BTC for L-BTC\r\n'));
      expect(body, contains('Transaction: funding-tx\r\n'));
      expect(body, contains('Order ID: order-1\r\n'));
      // Still there when the user comes back.
      expect(store.state, hasLength(1));
    });

    testWidgets('taking it out of the list leaves the screen, without the '
        'completed scene', (tester) async {
      await pump(tester, [
        _swap(PendingSwapPhase.needsAttention, pegOrderId: 'order-1'),
      ]);

      await tester.ensureVisible(find.text(t.converting_details_dismiss));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text(t.converting_details_dismiss));
      await tester.pump();

      expect(store.state, isEmpty);
      expect(find.byType(ConvertingCompletedView), findsNothing);
      expect(find.text(t.converting_details_completed_title), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });
  });

  testWidgets('a funded peg shows the progress the tracker last saw', (
    tester,
  ) async {
    await pump(
      tester,
      [
        _swap(
          PendingSwapPhase.broadcasted,
          txId: 'tx-1',
          pegOrderId: 'order-1',
        ),
      ],
      overrides: [
        activePegsProvider.overrideWith(
          (ref) => Stream.value([
            TrackedPeg(
              orderId: 'order-1',
              direction: PegDirection.pegIn,
              phase: PegPhase.detected,
              amountSat: BigInt.from(100000),
              depositAddress: 'bc1-deposit',
              confirmations: 3,
              requiredConfirmations: 102,
            ),
          ]),
        ),
      ],
    );

    expect(
      tester.widget<TxStatusPanel>(find.byType(TxStatusPanel)).details,
      contains(t.pending_swap_status_peg_detected(3, 102)),
    );
    expect(find.text(t.converting_details_order_id), findsOneWidget);
  });
}
