import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/swap/di/providers/swap_repository_provider.dart';
import 'package:mooze_mobile/features/swap/domain/entities/swap_failure.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/swap_controller.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/swap_execution_provider.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_outcome_unknown_screen.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_success_screen.dart';
import 'package:mooze_mobile/features/swap/presentation/utils/post_swap_refresh.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/confirm_swap_bottom_sheet.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/swap_outcome_listener.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';

import '../../../support/fake_browser.dart';
import '../../../support/fake_swap_repository.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';

final _lbtc = Asset.lbtc.id;
final _depix = Asset.depix.id;

/// 1 000 Depix, in base units.
const _thousandDepix = 100000000000;

/// What the swap of 1 000 Depix delivers: SideSwap quotes 246 282 sats and
/// takes its 2 282 sats of fees in L-BTC.
const _received = 244000;

/// The wallet updates that follow a swap, recorded.
class _Effects implements PostSwapEffects {
  final balances = <Map<String, int>>[];
  var refreshes = 0;

  @override
  void applyOptimisticBalance({
    required String sendAssetId,
    required int sendAmountSat,
    required String receiveAssetId,
    required int receiveAmountSat,
  }) => balances.add({
    sendAssetId: -sendAmountSat,
    receiveAssetId: receiveAmountSat,
  });

  @override
  void refresh() => refreshes++;
}

/// The swap screen, as far as the sheet needs it: it keeps the controller
/// alive and opens the sheet.
class _SwapHost extends ConsumerWidget {
  const _SwapHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(swapControllerProvider);
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => ConfirmSwapBottomSheet.show(context),
          child: const Text('open'),
        ),
      ),
    );
  }
}

OutgoingOperationDto _swapOp(OperationStateDto state) => OutgoingOperationDto(
  localId: 'swap-1',
  kind: OperationKindDto.assetSwap,
  wallet: ChainDto.liquid,
  state: state,
  blocks: [if (state == OperationStateDto.unknown) SpendKindDto.swap],
  createdAtMs: BigInt.from(1700000000000),
  destination: 'SideSwap',
  assetId: _depix,
  amountSat: BigInt.from(_thousandDepix),
  feeSat: BigInt.from(2282),
  txid: 'swap-tx',
  quoteId: '8123',
);

class _Swap {
  _Swap(this.app, this.wallet, this.repository, this.effects);

  final TestApp app;
  final FakeWallet wallet;
  final FakeSwapRepository repository;
  final _Effects effects;

  SwapExecution? get execution => app.read(swapExecutionProvider);
}

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  /// The confirm sheet of 1 000 Depix for L-BTC, on the swap host at
  /// `/swap`, with [execute] as SideSwap's answer to the signature.
  Future<_Swap> sheet(
    WidgetTester tester, {
    required Future<Either<SwapFailure, String>> Function(int) execute,
    GlobalKey<NavigatorState>? navigatorKey,
    Widget Function(Widget app)? around,
  }) async {
    final wallet = await FakeWallet.connect();
    final repository = FakeSwapRepository([
      market(base: _lbtc, quote: _depix, feeAsset: 'Base'),
    ])..onExecute = execute;
    final effects = _Effects();
    final app = await pumpApp(
      tester,
      initialLocation: '/swap',
      routes: [GoRoute(path: '/swap', builder: (_, _) => const _SwapHost())],
      stubs: const ['/', '/home'],
      wallet: wallet,
      // The test font draws every glyph as a wide square.
      size: const Size(1400, 1400),
      navigatorKey: navigatorKey,
      around: around,
      overrides: [
        swapRepositoryProvider.overrideWith((ref) async => repository),
        postSwapEffectsProvider.overrideWithValue(effects),
      ],
    );
    await app.settle(tester);
    final controller = app.read(swapControllerProvider.notifier);
    await controller.loadMetadata();
    await controller.startQuote(
      sendAsset: _depix,
      receiveAsset: _lbtc,
      amount: BigInt.from(_thousandDepix),
    );
    repository.quotes.add(
      quoteOf(
        id: 1,
        base: _lbtc,
        quote: _depix,
        requested: _thousandDepix,
        baseAmount: _received + 2282,
        quoteAmount: _thousandDepix,
      ),
    );
    // The first tick of the countdown, as the user reads the quote: a
    // sheet opened before it would ask for a fresh quote at once.
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('open'));
    await app.settle(tester, frames: 5);
    expect(find.byType(ConfirmSwapBottomSheet), findsOneWidget);
    return _Swap(app, wallet, repository, effects);
  }

  Future<void> confirm(WidgetTester tester, TestApp app) async {
    await slideToConfirm(tester);
    await app.settle(tester, frames: 3);
  }

  /// A swap whose signature stays in flight until the test answers it.
  Completer<Either<SwapFailure, String>> held() => Completer();

  /// A point on the top edge of the sheet, above its content.
  Offset topOf(WidgetTester tester) =>
      tester.getRect(find.byType(BottomSheet)).topCenter + const Offset(0, 8);

  /// A point on the side margin of the sheet, beside its glass. The rect of
  /// the [BottomSheet] spans the screen: it centres a narrower sheet.
  Offset sideOf(WidgetTester tester) =>
      tester.getRect(find.byType(GlassSheet)).topLeft + const Offset(4, 80);

  Future<void> dragDown(WidgetTester tester) =>
      tester.dragFrom(topOf(tester), const Offset(0, 900));

  Future<void> dragDownFromSide(WidgetTester tester) =>
      tester.dragFrom(sideOf(tester), const Offset(0, 900));

  Future<void> flingDown(WidgetTester tester) =>
      tester.flingFrom(topOf(tester), const Offset(0, 400), 3000);

  Future<void> tapOutside(WidgetTester tester) =>
      tester.tapAt(const Offset(20, 20));

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
  }

  group('before the swap, the sheet closes and opens again', () {
    Future<void> expectClosedAndOpensAgain(WidgetTester tester, _Swap s) async {
      await s.app.settle(tester);
      expect(find.byType(ConfirmSwapBottomSheet), findsNothing);
      expect(s.repository.signed, isEmpty);
      // Its guard is free: the next tap opens a new sheet.
      await tester.tap(find.text('open'));
      await s.app.settle(tester, frames: 5);
      expect(find.byType(ConfirmSwapBottomSheet), findsOneWidget);
      // Closed for the next test: the guard is static, and a sheet whose
      // app goes away is never popped.
      await tester.tap(find.widgetWithIcon(IconButton, Icons.close));
      await s.app.settle(tester, frames: 5);
    }

    for (final (name, close) in [
      ('with a drag down', dragDown),
      ('with a drag down from its side', dragDownFromSide),
      ('with a fling down', flingDown),
      ('with a tap outside', tapOutside),
      ('with back', back),
    ]) {
      testWidgets(name, (tester) async {
        final s = await sheet(tester, execute: (_) async => right('swap-tx'));

        await close(tester);

        await expectClosedAndOpensAgain(tester, s);
        await s.app.close(tester);
      });
    }

    // A quote that loads from scratch, after an error for example, is no
    // swap.
    for (final (name, close) in [
      ('with a drag down', dragDown),
      ('with back', back),
    ]) {
      testWidgets('while a new quote loads, $name', (tester) async {
        final s = await sheet(tester, execute: (_) async => right('swap-tx'));
        await s.app
            .read(swapControllerProvider.notifier)
            .startQuote(
              sendAsset: _depix,
              receiveAsset: _lbtc,
              amount: BigInt.from(_thousandDepix),
            );
        await tester.pump();
        expect(s.app.read(swapControllerProvider).loading, isTrue);

        await close(tester);

        await expectClosedAndOpensAgain(tester, s);
        await s.app.close(tester);
      });
    }
  });

  testWidgets('a swap that answers after 61 s says it is slow, never that it '
      'failed, and its success applies', (tester) async {
    final s = await sheet(
      tester,
      execute: (_) =>
          Future.delayed(const Duration(seconds: 61), () => right('swap-tx')),
    );
    await confirm(tester, s.app);

    await tester.pump(const Duration(seconds: 59));
    expect(find.text(t.swap_slow_notice), findsNothing);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text(t.swap_slow_notice), findsOneWidget);
    expect(find.text(t.swap_error_timeout), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(ConfirmSwapBottomSheet), findsOneWidget);
    expect(s.execution!.phase, SwapExecutionPhase.slow);

    await tester.pump(const Duration(seconds: 1));
    await s.app.settle(tester);

    expect(s.execution!.phase, SwapExecutionPhase.succeeded);
    expect(find.byType(ConfirmSwapBottomSheet), findsNothing);
    expect(find.byType(SwapSuccessScreen), findsOneWidget);
    expect(find.text(t.swap_error_timeout), findsNothing);
    expect(s.effects.balances, [
      {_depix: -_thousandDepix, _lbtc: _received},
    ]);
    expect(s.effects.refreshes, 1);
    expect(s.repository.signed, [1]);
    await s.app.close(tester);
  });

  testWidgets('while the swap runs, no tap outside, drag or back closes the '
      'sheet', (tester) async {
    final answer = held();
    final s = await sheet(tester, execute: (_) => answer.future);
    await confirm(tester, s.app);

    // Each attempt gets the time a closing sheet takes to leave.
    await tester.tapAt(const Offset(20, 20));
    await s.app.settle(tester);
    expect(find.byType(ConfirmSwapBottomSheet), findsOneWidget);
    await tester.dragFrom(
      tester.getCenter(find.text(t.swap_confirm_title)),
      const Offset(0, 900),
    );
    await s.app.settle(tester);
    expect(find.byType(ConfirmSwapBottomSheet), findsOneWidget);
    await tester.binding.handlePopRoute();
    await s.app.settle(tester);

    expect(find.byType(ConfirmSwapBottomSheet), findsOneWidget);
    final close = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.close),
    );
    expect(close.onPressed, isNull);

    answer.complete(right('swap-tx'));
    await s.app.settle(tester);
    expect(find.byType(SwapSuccessScreen), findsOneWidget);
    await s.app.close(tester);
  });

  testWidgets('while the swap runs, no drag on the edges of the sheet, fling, '
      'tap outside or back closes it, nor opens a second one; its success '
      'then shows', (tester) async {
    final answer = held();
    final s = await sheet(tester, execute: (_) => answer.future);
    await confirm(tester, s.app);

    for (final attempt in [
      dragDown,
      dragDownFromSide,
      flingDown,
      tapOutside,
      back,
    ]) {
      await attempt(tester);
      await s.app.settle(tester);
      expect(find.byType(ConfirmSwapBottomSheet), findsOneWidget);
    }
    // The barrier takes the taps on the host: ask for a sheet as it does.
    final host = tester.element(find.byType(_SwapHost));
    expect(await ConfirmSwapBottomSheet.show(host), isFalse);

    answer.complete(right('swap-tx'));
    await s.app.settle(tester);
    expect(find.byType(ConfirmSwapBottomSheet), findsNothing);
    expect(find.byType(SwapSuccessScreen), findsOneWidget);
    expect(s.effects.balances, [
      {_depix: -_thousandDepix, _lbtc: _received},
    ]);
    expect(s.repository.signed, [1]);
    await s.app.close(tester);
  });

  testWidgets('a success that comes during a drag still shows, once', (
    tester,
  ) async {
    final answer = held();
    final s = await sheet(tester, execute: (_) => answer.future);
    await confirm(tester, s.app);

    final drag = await tester.startGesture(topOf(tester));
    await drag.moveBy(const Offset(0, 300));
    await tester.pump();
    answer.complete(right('swap-tx'));
    await tester.pump();
    await drag.moveBy(const Offset(0, 300));
    await drag.up();
    await s.app.settle(tester);

    expect(find.byType(ConfirmSwapBottomSheet), findsNothing);
    expect(find.byType(SwapSuccessScreen, skipOffstage: false), findsOneWidget);
    expect(s.execution!.phase, SwapExecutionPhase.succeeded);
    expect(s.execution!.handled, isTrue);
    expect(s.effects.balances, [
      {_depix: -_thousandDepix, _lbtc: _received},
    ]);
    await s.app.close(tester);
  });

  testWidgets('with no swap running, the close button closes the sheet', (
    tester,
  ) async {
    final s = await sheet(tester, execute: (_) async => right('swap-tx'));

    await tester.tap(find.widgetWithIcon(IconButton, Icons.close));
    await s.app.settle(tester, frames: 5);

    expect(find.byType(ConfirmSwapBottomSheet), findsNothing);
    expect(s.repository.signed, isEmpty);
    await s.app.close(tester);
  });

  testWidgets('a swap whose sheet and controller are gone still applies its '
      'success, and shows it', (tester) async {
    final answer = held();
    final key = GlobalKey<NavigatorState>();
    final s = await sheet(
      tester,
      execute: (_) => answer.future,
      navigatorKey: key,
      around: (app) => SwapOutcomeListener(navigatorKey: key, child: app),
    );
    await confirm(tester, s.app);

    // The app goes elsewhere while the swap runs: the sheet and the swap
    // screen go, and the controller with them.
    s.app.router.go('/');
    await s.app.settle(tester);
    s.app.container.invalidate(swapControllerProvider);
    await s.app.settle(tester, frames: 2);
    expect(find.byType(ConfirmSwapBottomSheet), findsNothing);

    answer.complete(right('swap-tx'));
    await s.app.settle(tester);

    expect(s.execution!.phase, SwapExecutionPhase.succeeded);
    expect(s.effects.balances, [
      {_depix: -_thousandDepix, _lbtc: _received},
    ]);
    expect(s.effects.refreshes, 1);
    expect(find.byType(SwapSuccessScreen), findsOneWidget);
    expect(find.textContaining('Controller disposed'), findsNothing);
    await s.app.close(tester);
  });

  testWidgets('with the sheet still there, the outcome shows once', (
    tester,
  ) async {
    final answer = held();
    final key = GlobalKey<NavigatorState>();
    final s = await sheet(
      tester,
      execute: (_) => answer.future,
      navigatorKey: key,
      around: (app) => SwapOutcomeListener(navigatorKey: key, child: app),
    );
    await confirm(tester, s.app);

    answer.complete(right('swap-tx'));
    await s.app.settle(tester);

    // Counted offstage too: a second success screen would hide the first.
    expect(find.byType(SwapSuccessScreen, skipOffstage: false), findsOneWidget);
    expect(s.effects.refreshes, 1);
    await s.app.close(tester);
  });

  group('a swap whose outcome is unknown', () {
    Future<_Swap> unknown(WidgetTester tester) async {
      final s = await sheet(
        tester,
        execute: (_) async => left(
          const SwapFailure(
            'submission outcome unknown on Liquid: timeout',
            outcomeUnknown: true,
          ),
        ),
      );
      s.wallet.core.returns(#opsList, [_swapOp(OperationStateDto.unknown)]);
      await confirm(tester, s.app);
      await s.app.settle(tester);
      return s;
    }

    testWidgets('says not to swap again, with nothing about a failure', (
      tester,
    ) async {
      final s = await unknown(tester);

      expect(find.byType(SwapOutcomeUnknownScreen), findsOneWidget);
      expect(find.text(t.swap_unknown_body), findsOneWidget);
      expect(find.text(t.ops_check_status), findsOneWidget);
      expect(find.byTooltip(t.company_info_tooltip), findsOneWidget);
      expect(find.text(t.swap_not_sent_retry), findsNothing);
      expect(find.byType(SwapSuccessScreen), findsNothing);
      expect(s.effects.balances, isEmpty);
      expect(s.execution!.phase, SwapExecutionPhase.unknown);
      await s.app.close(tester);
    });

    testWidgets('its info button writes to SideSwap with the quote', (
      tester,
    ) async {
      final browser = FakeBrowser(tester);
      final s = await unknown(tester);

      await tester.tap(find.byTooltip(t.company_info_tooltip));
      await s.app.settle(tester);
      await tester.tap(find.text(t.company_info_contact('SideSwap')));
      await s.app.settle(tester);

      final body = browser.launches.single.queryParameters['body']!;
      expect(body, contains('Operation: Swap, Depix for L-BTC\r\n'));
      expect(body, contains('Transaction: swap-tx\r\n'));
      expect(body, contains('Quote ID: 8123\r\n'));
      await s.app.close(tester);
    });

    testWidgets('blocks a new swap from the Liquid wallet, and no other '
        'kind', (tester) async {
      final s = await unknown(tester);

      expect(
        s.app
            .read(blockingOperationProvider((ChainId.liquid, SpendKind.swap)))
            ?.localId,
        'swap-1',
      );
      for (final kind in [
        SpendKind.send,
        SpendKind.pegOut,
        SpendKind.pixWithdrawal,
      ]) {
        expect(
          s.app.read(blockingOperationProvider((ChainId.liquid, kind))),
          isNull,
          reason: '$kind',
        );
      }
      await s.app.close(tester);
    });

    testWidgets('Check status: once the core finds it, the swap shows as '
        'done', (tester) async {
      final s = await unknown(tester);
      s.wallet.core.returns(#opsCheck, const <OutgoingOperationDto>[]);
      s.wallet.core.returns(#opsList, [_swapOp(OperationStateDto.succeeded)]);

      await tester.tap(find.text(t.ops_check_status));
      await s.app.settle(tester);

      expect(
        s.wallet.core.callsTo(#opsCheck).single.arg<ChainDto>('wallet'),
        ChainDto.liquid,
      );
      expect(find.byType(SwapSuccessScreen), findsOneWidget);

      // Closing the success leaves the check behind.
      await s.app.settle(tester, frames: 30);
      await tester.tap(find.text(t.refund_success_back_dashboard));
      await s.app.settle(tester);
      expect(find.byType(SwapOutcomeUnknownScreen), findsNothing);
      expect(find.byType(_SwapHost), findsOneWidget);
      await s.app.close(tester);
    });

    testWidgets('Check status: proven not done, a new swap is offered', (
      tester,
    ) async {
      final s = await unknown(tester);
      s.wallet.core.returns(#opsCheck, const <OutgoingOperationDto>[]);
      s.wallet.core.returns(#opsList, [_swapOp(OperationStateDto.notSent)]);

      await tester.tap(find.text(t.ops_check_status));
      await s.app.settle(tester);
      expect(find.text(t.swap_not_sent_title), findsOneWidget);

      await tester.tap(find.text(t.swap_not_sent_retry));
      await s.app.settle(tester);
      expect(find.byType(_SwapHost), findsOneWidget);
      expect(s.repository.signed, [1], reason: 'nothing swapped again');
      await s.app.close(tester);
    });
  });

  testWidgets('a plain failure still shows its error, and nothing about an '
      'unknown outcome', (tester) async {
    final s = await sheet(
      tester,
      execute: (_) async => left(const SwapFailure('quote expired')),
    );
    await confirm(tester, s.app);
    await s.app.settle(tester);

    // The swap's own copy: the core's text stays in the logs.
    expect(find.text(t.swap_error_unexpected), findsOneWidget);
    expect(find.text('quote expired'), findsNothing);
    expect(find.byType(SwapOutcomeUnknownScreen), findsNothing);
    expect(s.execution!.phase, SwapExecutionPhase.failed);
    await s.app.close(tester);
  });

  group('the swap execution', () {
    test('runs one swap at a time', () async {
      final container = ProviderContainer(
        overrides: [postSwapEffectsProvider.overrideWithValue(_Effects())],
      );
      addTearDown(container.dispose);
      final repository = FakeSwapRepository(const []);
      final answer = Completer<Either<SwapFailure, String>>();
      repository.onExecute = (_) => answer.future;
      final notifier = container.read(swapExecutionProvider.notifier);

      final first = notifier.run(repository, const SwapTerms(quoteId: 1));
      final second = await notifier.run(
        repository,
        const SwapTerms(quoteId: 2),
      );

      expect(second.getLeft().toNullable()?.code, SwapErrorCode.utxoBusy);
      answer.complete(right('tx'));
      expect((await first).getRight().toNullable(), 'tx');
      expect(repository.signed, [1]);
    });

    test('an unknown outcome reaches the journal gate with no screen on '
        'top', () async {
      final wallet = await FakeWallet.connect();
      addTearDown(wallet.dispose);
      final container = ProviderContainer(
        overrides: [
          ...wallet.overrides,
          postSwapEffectsProvider.overrideWithValue(_Effects()),
        ],
      );
      addTearDown(container.dispose);
      await container.read(outgoingOperationsProvider.future);
      expect(
        container.read(
          blockingOperationProvider((ChainId.liquid, SpendKind.swap)),
        ),
        isNull,
      );
      wallet.core.returns(#opsList, [_swapOp(OperationStateDto.unknown)]);
      final repository = FakeSwapRepository(const [])
        ..onExecute = (_) async =>
            left(const SwapFailure('timeout', outcomeUnknown: true));

      await container
          .read(swapExecutionProvider.notifier)
          .run(repository, const SwapTerms(quoteId: 1));
      await pumpEventQueue();

      expect(
        container
            .read(blockingOperationProvider((ChainId.liquid, SpendKind.swap)))
            ?.localId,
        'swap-1',
      );
    });

    test(
      'a throw from the repository may come after the swap went out',
      () async {
        final repository = FakeSwapRepository(const [])
          ..onExecute = (_) => throw StateError('bridge gone');

        final result = await executeSwapOutcome(repository, 1);

        expect(
          result.getLeft().toNullable()?.code,
          SwapErrorCode.outcomeUnknown,
        );
      },
    );
  });
}
