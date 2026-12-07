import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_quote.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/send/cross_chain_send_providers.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_result_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_review_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_network_option.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/send/cross_chain_address_input.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/send/cross_chain_choice_option.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/motion/skeleton.dart';

import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));
final _next = find.byKey(const ValueKey('cross_chain_send_next'));
final _continue = find.byKey(const ValueKey('cross_chain_send_continue'));
final _back = find.byType(BackButton);
final _addressField = find.byKey(const ValueKey('cross_chain_address_field'));
final _memoField = find.byKey(const ValueKey('cross_chain_memo_field'));
final _amountField = find.byKey(const ValueKey('cross_chain_amount_field'));
final _routeNote = find.byKey(const ValueKey('cross_chain_route_note'));
final _hero = find.byKey(const ValueKey('cross_chain_review_hero'));
final _paid = find.byKey(const ValueKey('cross_chain_review_paid'));
final _arrives = find.byKey(const ValueKey('cross_chain_review_arrives'));
final _slide = find.byKey(const ValueKey('cross_chain_review_slide'));
final _refresh = find.byKey(const ValueKey('cross_chain_review_refresh'));
final _form = find.byType(CrossChainSendScreen);
final _review = find.byType(CrossChainSendReviewScreen);
final _launcher = find.text('launcher');
Finder _coin(CrossChainCoin coin) =>
    find.byKey(ValueKey('cross_chain_coin_${coin.name}'));
Finder _network(CrossChainNetwork network) =>
    find.byKey(ValueKey('cross_chain_network_${network.name}'));

/// "Etapa [step] de 4".
Finder _stepOf(int step) => find.text(_t.setup_confirm_seed_step(step, 4));

const _usdtEthereumInfo = CrossChainNetworkInfo(
  network: CrossChainNetwork.ethereum,
  displayName: 'Ethereum',
  tokenStandard: 'ERC-20',
);
const _usdcEthereumInfo = CrossChainNetworkInfo(
  network: CrossChainNetwork.ethereum,
  coin: CrossChainCoin.usdc,
  displayName: 'Ethereum',
  tokenStandard: 'ERC-20',
);

/// Every route of the tests: USDT on TRON, Solana, TON and Ethereum; USDC
/// on Base, Ethereum and Stellar.
const _routes = [
  tronInfo,
  solanaInfo,
  tonInfo,
  _usdtEthereumInfo,
  usdcBaseInfo,
  _usdcEthereumInfo,
  usdcStellarInfo,
];

/// 1,000 USDT.
const _balance = 1000 * 100000000;

/// The wallet's USDT, [_balance], as the balance provider answers it.
Future<int?> _fullBalance() async => _balance;

/// [FakeCrossChainRepository] whose [sendQuote] waits for [holdQuote], as
/// SideShift takes its time to quote.
class _SlowRepository extends FakeCrossChainRepository {
  Completer<void>? holdQuote;

  @override
  TaskEither<CrossChainFailure, CrossChainQuote> sendQuote({
    required CrossChainNetwork network,
    required int amountUnits,
    CrossChainCoin coin = CrossChainCoin.usdt,
  }) {
    final answer = super.sendQuote(
      network: network,
      amountUnits: amountUnits,
      coin: coin,
    );
    return TaskEither(() async {
      final wait = holdQuote;
      if (wait != null) await wait.future;
      return answer.run();
    });
  }
}

void main() {
  late _SlowRepository repository;
  late FakeCrossChainTracker tracker;
  late FakeClock clock;

  setUp(() {
    repository = _SlowRepository()..networkList = const Right(_routes);
    tracker = FakeCrossChainTracker();
    clock = FakeClock(DateTime.now());
  });

  /// Opens the send over a launcher, as the app pushes it. [balance]
  /// answers the wallet's USDT.
  Future<TestApp> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    Future<int?> Function() balance = _fullBalance,
  }) async {
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: Text('launcher')),
      clock: clock,
      size: size,
      routes: [
        GoRoute(
          path: CrossChainPaths.send,
          builder: (_, _) => const CrossChainSendScreen(),
        ),
        GoRoute(
          path: CrossChainPaths.sendReview,
          builder: (_, _) => const CrossChainSendReviewScreen(),
        ),
        GoRoute(
          path: CrossChainPaths.sendResult,
          builder: (_, _) => const CrossChainSendResultScreen(),
        ),
      ],
      stubs: ['/home', CrossChainPaths.transfer],
      overrides: [
        ...trackingOverrides(repository: repository, tracker: tracker),
        crossChainUsdtBalanceProvider.overrideWith((ref) => balance()),
        crossChainAfterFundingProvider.overrideWithValue(() async {}),
        operationsRepositoryProvider.overrideWithValue(_NoOperations()),
        RecordedAnalytics().providerOverride,
      ],
    );
    unawaited(app.router.push(CrossChainPaths.send));
    await app.settle(tester);
    return app;
  }

  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<PrimaryButton>(button).isEnabled;

  bool coinSelected(WidgetTester tester, CrossChainCoin coin) =>
      tester.widget<CrossChainChoiceOption>(_coin(coin)).selected;

  bool networkSelected(WidgetTester tester, CrossChainNetwork network) =>
      tester.widget<CrossChainNetworkOption>(_network(network)).selected;

  /// The network tiles on screen that are chosen.
  Iterable<CrossChainNetworkOption> chosenNetworks(WidgetTester tester) =>
      tester
          .widgetList<CrossChainNetworkOption>(
            find.byType(CrossChainNetworkOption),
          )
          .where((option) => option.selected);

  String fieldText(WidgetTester tester, Finder field) =>
      tester.widget<TextField>(field).controller!.text;

  Iterable<String> quoteCalls() =>
      repository.calls.where((c) => c.startsWith('sendQuote'));

  Future<void> tapAndSettle(
    WidgetTester tester,
    TestApp app,
    Finder target,
  ) async {
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await app.settle(tester);
  }

  Future<void> type(WidgetTester tester, Finder field, String text) async {
    await tester.ensureVisible(field);
    await tester.enterText(field, text);
    await tester.pump();
  }

  /// Goes through the coin and the network steps to the address step.
  Future<void> chooseRoute(
    WidgetTester tester,
    TestApp app, {
    CrossChainCoin coin = CrossChainCoin.usdt,
    required CrossChainNetwork network,
  }) async {
    await tapAndSettle(tester, app, _coin(coin));
    await tapAndSettle(tester, app, _next);
    await tapAndSettle(tester, app, _network(network));
    await tapAndSettle(tester, app, _next);
  }

  /// Types [address], and the [memo] when given, on the address step.
  Future<void> enterAddress(
    WidgetTester tester,
    String address, {
    String? memo,
  }) async {
    await type(tester, _addressField, address);
    if (memo != null) await type(tester, _memoField, memo);
  }

  /// From the address step to the amount step.
  Future<void> goToAmount(WidgetTester tester, TestApp app) =>
      tapAndSettle(tester, app, _next);

  /// A quote of 100 USDT to [network] valid for 15 minutes on the clock.
  CrossChainQuote quoteOf(
    CrossChainNetwork network, {
    CrossChainCoin coin = CrossChainCoin.usdt,
    String settleAmount = '96.2',
  }) => CrossChainQuote(
    quoteId: 'q-1',
    network: network,
    coin: coin,
    depositUnits: 100 * 100000000,
    settleAmount: settleAmount,
    rate: '0.962',
    expiresAt: clock.now().add(const Duration(minutes: 15)),
    feeEstimateSat: 40,
  );

  /// TRON and a TRON address, then the amount step.
  Future<void> toAmountStep(WidgetTester tester, TestApp app) async {
    await chooseRoute(tester, app, network: CrossChainNetwork.tron);
    await enterAddress(tester, tronAddress);
    await goToAmount(tester, app);
    expect(_stepOf(4), findsOneWidget);
  }

  /// Goes through the four steps with [address] and 100 USDT, then opens
  /// the review.
  Future<void> openReview(
    WidgetTester tester,
    TestApp app, {
    CrossChainCoin coin = CrossChainCoin.usdt,
    required CrossChainNetwork network,
    required String address,
  }) async {
    await chooseRoute(tester, app, coin: coin, network: network);
    await enterAddress(tester, address);
    await goToAmount(tester, app);
    await type(tester, _amountField, '100');
    await tapAndSettle(tester, app, _continue);
  }

  testWidgets('shows the step on screen out of four, with its title', (
    tester,
  ) async {
    final app = await open(tester);

    expect(_stepOf(1), findsOneWidget);
    expect(
      find.text(
        _t.cross_chain_send_step_coin_title +
            _t.cross_chain_send_step_coin_highlight,
      ),
      findsOneWidget,
    );
    expect(find.text(_t.cross_chain_send_step_coin_subtitle), findsOneWidget);
    expect(_coin(CrossChainCoin.usdt), findsOneWidget);
    expect(_coin(CrossChainCoin.usdc), findsOneWidget);

    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    expect(_stepOf(2), findsOneWidget);
    expect(_stepOf(1), findsNothing);
    expect(
      find.text(
        _t.cross_chain_send_step_network_title +
            _t.cross_chain_send_step_network_highlight('USDT'),
      ),
      findsOneWidget,
    );
    expect(
      find.text(_t.cross_chain_send_step_network_subtitle),
      findsOneWidget,
    );
    expect(find.byType(CrossChainNetworkOption), findsNWidgets(4));
    expect(_routeNote, findsOneWidget);

    await tapAndSettle(tester, app, _network(CrossChainNetwork.tron));
    await tapAndSettle(tester, app, _next);
    expect(_stepOf(3), findsOneWidget);
    expect(_stepOf(2), findsNothing);
    expect(
      find.text(
        _t.cross_chain_send_step_address_title +
            _t.cross_chain_send_step_address_highlight,
      ),
      findsOneWidget,
    );
    expect(
      find.text(_t.cross_chain_send_step_address_subtitle('USDT', 'TRON')),
      findsOneWidget,
    );
    expect(find.byType(CrossChainAddressInput), findsOneWidget);

    await enterAddress(tester, tronAddress);
    await goToAmount(tester, app);
    expect(_stepOf(4), findsOneWidget);
    expect(_stepOf(3), findsNothing);
    expect(
      find.text(
        _t.cross_chain_send_step_amount_title +
            _t.cross_chain_send_step_amount_highlight,
      ),
      findsOneWidget,
    );
    expect(_amountField, findsOneWidget);
    expect(
      find.byKey(const ValueKey('cross_chain_powered_by')),
      findsOneWidget,
    );
    expect(_next, findsNothing);
    expect(_continue, findsOneWidget);
    await app.close(tester);
  });

  testWidgets('keeps Continue off until each step has its choice', (
    tester,
  ) async {
    final app = await open(tester);

    expect(enabled(tester, _next), isFalse);
    await tester.tap(_next);
    await app.settle(tester);
    expect(_stepOf(1), findsOneWidget);
    expect(find.byType(CrossChainNetworkOption), findsNothing);

    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdc));
    expect(enabled(tester, _next), isTrue);
    await tapAndSettle(tester, app, _next);

    expect(_stepOf(2), findsOneWidget);
    expect(enabled(tester, _next), isFalse);
    await tester.tap(_next);
    await app.settle(tester);
    expect(_stepOf(2), findsOneWidget);
    expect(_addressField, findsNothing);

    await tapAndSettle(tester, app, _network(CrossChainNetwork.base));
    expect(enabled(tester, _next), isTrue);
    await tapAndSettle(tester, app, _next);

    expect(_stepOf(3), findsOneWidget);
    expect(enabled(tester, _next), isFalse);
    await tester.tap(_next);
    await app.settle(tester);
    expect(_stepOf(3), findsOneWidget);
    expect(_amountField, findsNothing);

    // An address of no network keeps it off; one of Base turns it on.
    await enterAddress(tester, 'not-an-address');
    expect(enabled(tester, _next), isFalse);
    await enterAddress(tester, evmAddress);
    expect(enabled(tester, _next), isTrue);
    await goToAmount(tester, app);

    expect(_stepOf(4), findsOneWidget);
    expect(enabled(tester, _continue), isFalse);
    await tester.tap(_continue);
    await app.settle(tester);
    expect(_review, findsNothing);
    expect(quoteCalls(), isEmpty);

    await type(tester, _amountField, '100');
    expect(enabled(tester, _continue), isTrue);
    expect(quoteCalls(), isEmpty);
    await app.close(tester);
  });

  group('going back', () {
    /// USDC on Stellar, its address and memo, and 100 USDT: the amount
    /// step.
    Future<void> fillStellar(WidgetTester tester, TestApp app) async {
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.stellar,
      );
      await enterAddress(tester, stellarAddress, memo: '4021337');
      await goToAmount(tester, app);
      await type(tester, _amountField, '100');
      expect(_stepOf(4), findsOneWidget);
    }

    /// The choices of [fillStellar], step by step back to the first.
    Future<void> expectStepsBack(
      WidgetTester tester,
      TestApp app,
      Future<void> Function() goBack,
    ) async {
      await goBack();
      expect(_stepOf(3), findsOneWidget);
      expect(fieldText(tester, _addressField), stellarAddress);
      expect(fieldText(tester, _memoField), '4021337');
      expect(enabled(tester, _next), isTrue);

      await goBack();
      expect(_stepOf(2), findsOneWidget);
      expect(networkSelected(tester, CrossChainNetwork.stellar), isTrue);
      expect(chosenNetworks(tester), hasLength(1));
      expect(enabled(tester, _next), isTrue);

      await goBack();
      expect(_stepOf(1), findsOneWidget);
      expect(coinSelected(tester, CrossChainCoin.usdc), isTrue);
      expect(coinSelected(tester, CrossChainCoin.usdt), isFalse);
      expect(enabled(tester, _next), isTrue);
      expect(_form, findsOneWidget);
    }

    testWidgets('the back button goes one step back, keeping the choices, '
        'and leaves from the first step', (tester) async {
      final app = await open(tester);
      await fillStellar(tester, app);

      await expectStepsBack(
        tester,
        app,
        () => tapAndSettle(tester, app, _back),
      );

      // Forward again: the network, the address and the memo are there.
      await tapAndSettle(tester, app, _next);
      expect(networkSelected(tester, CrossChainNetwork.stellar), isTrue);
      await tapAndSettle(tester, app, _next);
      expect(fieldText(tester, _addressField), stellarAddress);
      expect(fieldText(tester, _memoField), '4021337');

      await tapAndSettle(tester, app, _back);
      await tapAndSettle(tester, app, _back);
      expect(_stepOf(1), findsOneWidget);
      await tapAndSettle(tester, app, _back);
      expect(_form, findsNothing);
      expect(_launcher, findsOneWidget);
      expect(quoteCalls(), isEmpty);
      await app.close(tester);
    });

    testWidgets('the system back goes one step back too, and leaves from the '
        'first step', (tester) async {
      final app = await open(tester);
      await fillStellar(tester, app);

      await expectStepsBack(tester, app, () async {
        await tester.binding.handlePopRoute();
        await app.settle(tester);
      });

      await tester.binding.handlePopRoute();
      await app.settle(tester);
      expect(_form, findsNothing);
      expect(_launcher, findsOneWidget);
      expect(quoteCalls(), isEmpty);
      await app.close(tester);
    });

    testWidgets('nothing goes back while the quote loads', (tester) async {
      final hold = repository.holdQuote = Completer<void>();
      repository.quote = Right(quoteOf(CrossChainNetwork.tron));
      final app = await open(tester);
      await chooseRoute(tester, app, network: CrossChainNetwork.tron);
      await enterAddress(tester, tronAddress);
      await goToAmount(tester, app);
      await type(tester, _amountField, '100');

      await tester.tap(_continue);
      await tester.pump();
      expect(tester.widget<PrimaryButton>(_continue).isLoading, isTrue);

      await tester.tap(_back);
      await app.settle(tester);
      expect(_stepOf(4), findsOneWidget);
      await tester.binding.handlePopRoute();
      await app.settle(tester);
      expect(_stepOf(4), findsOneWidget);
      expect(_launcher, findsNothing);

      hold.complete();
      await app.settle(tester);
      expect(_review, findsOneWidget);
      expect(quoteCalls(), ['sendQuote:tron:10000000000']);
      await app.close(tester);
    });
  });

  testWidgets('another coin drops a network it has no route on, and keeps '
      'one it also has', (tester) async {
    final app = await open(tester);
    await chooseRoute(tester, app, network: CrossChainNetwork.ethereum);
    await enterAddress(tester, evmAddress);
    expect(enabled(tester, _next), isTrue);

    // USDC also arrives on Ethereum: the network and the address stay.
    await tapAndSettle(tester, app, _back);
    await tapAndSettle(tester, app, _back);
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdc));
    await tapAndSettle(tester, app, _next);
    expect(
      find.text(
        _t.cross_chain_send_step_network_title +
            _t.cross_chain_send_step_network_highlight('USDC'),
      ),
      findsOneWidget,
    );
    expect(networkSelected(tester, CrossChainNetwork.ethereum), isTrue);
    expect(chosenNetworks(tester), hasLength(1));
    expect(
      find.text(_t.cross_chain_send_route_note('USDC', 'Ethereum')),
      findsOneWidget,
    );
    expect(enabled(tester, _next), isTrue);
    await tapAndSettle(tester, app, _next);
    expect(
      find.text(_t.cross_chain_send_step_address_subtitle('USDC', 'Ethereum')),
      findsOneWidget,
    );
    expect(fieldText(tester, _addressField), evmAddress);
    expect(enabled(tester, _next), isTrue);

    // Base is a USDC route only: back on USDT, no network is chosen.
    await tapAndSettle(tester, app, _back);
    await tapAndSettle(tester, app, _network(CrossChainNetwork.base));
    await tapAndSettle(tester, app, _back);
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    expect(_network(CrossChainNetwork.base), findsNothing);
    expect(chosenNetworks(tester), isEmpty);
    expect(
      find.text(_t.cross_chain_send_route_note_any('USDT')),
      findsOneWidget,
    );
    expect(enabled(tester, _next), isFalse);
    await app.close(tester);
  });

  testWidgets('asks for a memo only on the networks that take one', (
    tester,
  ) async {
    final app = await open(tester);
    for (final route in _routes) {
      await chooseRoute(tester, app, coin: route.coin, network: route.network);
      expect(_stepOf(3), findsOneWidget);
      expect(
        _memoField,
        route.needsMemo ? findsOneWidget : findsNothing,
        reason: '${route.coin.ticker} on ${route.displayName}',
      );
      expect(
        find.text(_t.cross_chain_send_memo_label),
        route.needsMemo ? findsOneWidget : findsNothing,
      );
      await tapAndSettle(tester, app, _back);
      await tapAndSettle(tester, app, _back);
    }
    expect(_routes.where((r) => r.needsMemo).map((r) => r.network), [
      CrossChainNetwork.ton,
      CrossChainNetwork.stellar,
    ]);
    await app.close(tester);
  });

  testWidgets('Continue on the amount step opens the review, and the review '
      'goes back to the amount', (tester) async {
    repository.quote = Right(quoteOf(CrossChainNetwork.tron));
    final app = await open(tester);
    await openReview(
      tester,
      app,
      network: CrossChainNetwork.tron,
      address: tronAddress,
    );

    expect(quoteCalls(), ['sendQuote:tron:10000000000']);
    expect(_review, findsOneWidget);
    expect(find.text(_t.cross_chain_send_review_title), findsOneWidget);
    expect(_stepOf(4), findsNothing);

    // The app bar's back leads to the form.
    await tapAndSettle(tester, app, _back);
    expect(_review, findsNothing);
    expect(_stepOf(4), findsOneWidget);
    expect(fieldText(tester, _amountField), '100');
    expect(enabled(tester, _continue), isTrue);
    await app.close(tester);
  });

  group('the amount step', () {
    final from = find.byKey(const ValueKey('cross_chain_amount_from'));
    final max = find.byKey(const ValueKey('cross_chain_amount_max'));
    final poweredBy = find.byKey(const ValueKey('cross_chain_powered_by'));
    final shimmer = find.descendant(
      of: from,
      matching: find.byType(SkeletonShimmer),
    );
    final limits = find.text(
      _t.cross_chain_send_amount_limits('20,00 USDT', '60.000,00 USDT'),
    );

    Finder inFrom(String text) =>
        find.descendant(of: from, matching: find.text(text));

    bool maxActive(WidgetTester tester) =>
        tester.widget<SendMaxAction>(max).isActive;

    /// The selected flag screen readers get from MAX.
    bool? maxSelected(WidgetTester tester) => tester
        .widget<Semantics>(
          find.descendant(of: max, matching: find.byType(Semantics)).first,
        )
        .properties
        .selected;

    testWidgets('pays from the wallet USDT, with its balance', (tester) async {
      final app = await open(tester);
      await toAmountStep(tester, app);

      expect(from, findsOneWidget);
      expect(inFrom(Asset.usdt.name), findsOneWidget);
      expect(inFrom(_t.wallet_send_available_balance), findsOneWidget);
      expect(inFrom('1.000,00 USDT'), findsOneWidget);
      expect(shimmer, findsNothing);
      expect(inFrom(_t.wallet_send_balance_unavailable), findsNothing);
      expect(limits, findsOneWidget);
      await app.close(tester);
    });

    testWidgets('shows a skeleton while the balance loads, then the balance', (
      tester,
    ) async {
      final loading = Completer<int?>();
      final app = await open(tester, balance: () => loading.future);
      await toAmountStep(tester, app);

      expect(shimmer, findsOneWidget);
      expect(inFrom(_t.wallet_send_available_balance), findsOneWidget);
      expect(inFrom('1.000,00 USDT'), findsNothing);
      expect(inFrom(_t.wallet_send_balance_unavailable), findsNothing);
      // No largest amount without a balance.
      expect(max, findsNothing);

      loading.complete(_balance);
      await app.settle(tester);
      expect(shimmer, findsNothing);
      expect(inFrom('1.000,00 USDT'), findsOneWidget);
      expect(max, findsOneWidget);
      await app.close(tester);
    });

    testWidgets('says the balance is unavailable when it is unknown', (
      tester,
    ) async {
      final app = await open(tester, balance: () async => null);
      await toAmountStep(tester, app);

      expect(inFrom(_t.wallet_send_balance_unavailable), findsOneWidget);
      expect(shimmer, findsNothing);
      expect(max, findsNothing);
      expect(limits, findsOneWidget);
      await app.close(tester);
    });

    testWidgets('MAX fills the largest amount and turns on; another amount '
        'turns it off', (tester) async {
      final app = await open(tester);
      await toAmountStep(tester, app);

      expect(
        find.descendant(of: max, matching: find.text(_t.common_max)),
        findsOneWidget,
      );
      expect(maxActive(tester), isFalse);
      expect(maxSelected(tester), isFalse);

      await tapAndSettle(tester, app, max);
      expect(fieldText(tester, _amountField), '1000');
      expect(maxActive(tester), isTrue);
      expect(maxSelected(tester), isTrue);
      expect(enabled(tester, _continue), isTrue);

      await type(tester, _amountField, '500');
      expect(maxActive(tester), isFalse);
      expect(maxSelected(tester), isFalse);

      // Typing the largest amount is the same as MAX.
      await type(tester, _amountField, '1000');
      expect(maxActive(tester), isTrue);
      await app.close(tester);
    });

    testWidgets('MAX stops at the maximum of the network', (tester) async {
      repository.limits = const Right(
        CrossChainPairLimits(min: '20', max: '250.5', rate: '0.962'),
      );
      final app = await open(tester);
      await toAmountStep(tester, app);

      await tapAndSettle(tester, app, max);
      expect(fieldText(tester, _amountField), '250,5');
      expect(maxActive(tester), isTrue);
      await app.close(tester);
    });

    testWidgets('an amount below the minimum shows under the line and keeps '
        'the limits', (tester) async {
      final app = await open(tester);
      await toAmountStep(tester, app);

      await type(tester, _amountField, '19,99');
      final belowMin = find.text(
        _t.cross_chain_send_amount_below_min('20,00 USDT'),
      );
      expect(
        find.descendant(of: find.byType(SendInlineError), matching: belowMin),
        findsOneWidget,
      );
      expect(limits, findsOneWidget);
      expect(enabled(tester, _continue), isFalse);

      await type(tester, _amountField, '20');
      await app.settle(tester);
      expect(belowMin, findsNothing);
      expect(limits, findsOneWidget);
      expect(enabled(tester, _continue), isTrue);
      await app.close(tester);
    });

    testWidgets('ends with the powered-by line, read as the provider note', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final app = await open(tester);
      await toAmountStep(tester, app);

      expect(poweredBy, findsOneWidget);
      expect(
        find.descendant(
          of: poweredBy,
          matching: find.text(_t.cross_chain_common_powered_by('SideShift')),
        ),
        findsOneWidget,
      );
      // One plain line: no icon, and the name in the color and weight of
      // the rest.
      expect(tester.widget<Semantics>(poweredBy).child, isA<Text>());
      expect(
        tester
            .widget<Text>(
              find.descendant(of: poweredBy, matching: find.byType(Text)),
            )
            .textSpan,
        isNull,
      );
      expect(
        tester.getSemantics(poweredBy),
        isSemantics(label: _t.cross_chain_common_provider_note),
      );
      // Screen readers hear the sentence, not the visual line.
      expect(
        find.bySemanticsLabel(_t.cross_chain_common_powered_by('SideShift')),
        findsNothing,
      );
      await app.close(tester);
      semantics.dispose();
    });

    testWidgets('the amount survives going back to the address and coming '
        'back from the review', (tester) async {
      final app = await open(tester);
      await toAmountStep(tester, app);
      await type(tester, _amountField, '150,5');

      await tapAndSettle(tester, app, _back);
      expect(_stepOf(3), findsOneWidget);
      await goToAmount(tester, app);
      expect(_stepOf(4), findsOneWidget);
      expect(fieldText(tester, _amountField), '150,5');
      expect(enabled(tester, _continue), isTrue);

      await tapAndSettle(tester, app, _continue);
      expect(_review, findsOneWidget);
      expect(quoteCalls(), ['sendQuote:tron:15050000000']);
      expect(
        find.descendant(of: _paid, matching: find.text('150,50 USDT')),
        findsOneWidget,
      );

      await tapAndSettle(tester, app, _back);
      expect(_review, findsNothing);
      expect(_stepOf(4), findsOneWidget);
      expect(fieldText(tester, _amountField), '150,5');
      expect(enabled(tester, _continue), isTrue);

      // The same amount opens the same quote, still fresh.
      await tapAndSettle(tester, app, _continue);
      expect(_review, findsOneWidget);
      expect(quoteCalls(), hasLength(1));
      await app.close(tester);
    });
  });

  group('the review hero', () {
    SendHeroAmount amountOf(WidgetTester tester, Finder leg) =>
        tester.widget<SendHeroAmount>(
          find.descendant(of: leg, matching: find.byType(SendHeroAmount)),
        );

    Finder inLeg(Finder leg, String text) =>
        find.descendant(of: leg, matching: find.text(text));

    testWidgets('shows the USDT that leaves and the USDT that arrives', (
      tester,
    ) async {
      repository.quote = Right(quoteOf(CrossChainNetwork.tron));
      final app = await open(tester);
      await openReview(
        tester,
        app,
        network: CrossChainNetwork.tron,
        address: tronAddress,
      );

      expect(_hero, findsOneWidget);
      expect(find.descendant(of: _hero, matching: _paid), findsOneWidget);
      expect(find.descendant(of: _hero, matching: _arrives), findsOneWidget);

      final paid = amountOf(tester, _paid);
      expect(paid.digits, '100,00');
      expect(paid.unit, 'USDT');
      expect(inLeg(_paid, '100,00 USDT'), findsOneWidget);
      expect(inLeg(_paid, _t.cross_chain_send_review_leaving), findsOneWidget);

      final arrives = amountOf(tester, _arrives);
      expect(arrives.digits, '~96,2');
      expect(arrives.unit, 'USDT');
      expect(
        find.descendant(of: _arrives, matching: find.textContaining('~96,2')),
        findsOneWidget,
      );
      expect(
        inLeg(_arrives, _t.cross_chain_send_review_arriving('TRON')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('shows the USDT that leaves and the USDC that arrives', (
      tester,
    ) async {
      repository.quote = Right(
        quoteOf(
          CrossChainNetwork.base,
          coin: CrossChainCoin.usdc,
          settleAmount: '99.1',
        ),
      );
      final app = await open(tester);
      await openReview(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.base,
        address: evmAddress,
      );

      final paid = amountOf(tester, _paid);
      expect(paid.digits, '100,00');
      expect(paid.unit, 'USDT');
      expect(inLeg(_paid, _t.cross_chain_send_review_leaving), findsOneWidget);

      final arrives = amountOf(tester, _arrives);
      expect(arrives.digits, '~99,1');
      expect(arrives.unit, 'USDC');
      expect(inLeg(_arrives, '~99,1 USDC'), findsOneWidget);
      expect(
        inLeg(_arrives, _t.cross_chain_send_review_arriving('Base')),
        findsOneWidget,
      );
      await app.close(tester);
    });
  });

  testWidgets('a valid quote shows the slide under its countdown', (
    tester,
  ) async {
    repository.quote = Right(quoteOf(CrossChainNetwork.tron));
    final app = await open(tester);
    await openReview(
      tester,
      app,
      network: CrossChainNetwork.tron,
      address: tronAddress,
    );

    expect(_slide, findsOneWidget);
    expect(tester.widget<SlideToConfirmButton>(_slide).isEnabled, isTrue);
    expect(_refresh, findsNothing);
    // The countdown ends 30 s before the quote does.
    expect(
      find.text(_t.cross_chain_send_review_expires_in('14:30')),
      findsOneWidget,
    );
    await app.close(tester);
  });

  testWidgets('puts the networks two per row on a phone, and one per row '
      'with a large text on a small phone', (tester) async {
    Offset at(CrossChainNetwork network) =>
        tester.getTopLeft(_network(network));
    bool compact(CrossChainNetwork network) =>
        tester.widget<CrossChainNetworkOption>(_network(network)).compact;
    const usdtNetworks = [
      CrossChainNetwork.tron,
      CrossChainNetwork.solana,
      CrossChainNetwork.ton,
      CrossChainNetwork.ethereum,
    ];

    var app = await open(tester);
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    // TRON and Solana share the first row; TON and Ethereum the second.
    expect(at(CrossChainNetwork.solana).dy, at(CrossChainNetwork.tron).dy);
    expect(
      at(CrossChainNetwork.solana).dx,
      greaterThan(at(CrossChainNetwork.tron).dx),
    );
    expect(
      at(CrossChainNetwork.ton).dy,
      greaterThan(at(CrossChainNetwork.tron).dy),
    );
    expect(at(CrossChainNetwork.ton).dx, at(CrossChainNetwork.tron).dx);
    expect(at(CrossChainNetwork.ethereum).dy, at(CrossChainNetwork.ton).dy);
    expect(at(CrossChainNetwork.ethereum).dx, at(CrossChainNetwork.solana).dx);
    expect(usdtNetworks.every(compact), isTrue);
    expect(tester.takeException(), isNull);
    await app.close(tester);

    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    app = await open(tester, size: const Size(320, 640));
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    for (var i = 1; i < usdtNetworks.length; i++) {
      await tester.ensureVisible(_network(usdtNetworks[i]));
      await tester.pump();
      expect(
        at(usdtNetworks[i]).dy,
        greaterThan(at(usdtNetworks[i - 1]).dy),
        reason: '${usdtNetworks[i].name} under ${usdtNetworks[i - 1].name}',
      );
      expect(at(usdtNetworks[i]).dx, at(CrossChainNetwork.tron).dx);
    }
    expect(usdtNetworks.any(compact), isFalse);
    expect(tester.takeException(), isNull);
    await app.close(tester);
  });
}

/// The core journal, empty: no earlier transfer blocks the send.
class _NoOperations implements OperationsRepository {
  @override
  Future<List<OutgoingOperation>> list() async => const [];

  @override
  Future<List<OutgoingOperation>> check(ChainId wallet) async => const [];

  @override
  Future<OutgoingOperation> rebroadcast(String localId) =>
      throw UnimplementedError();

  @override
  Future<int> unreadableCount() async => 0;
}
