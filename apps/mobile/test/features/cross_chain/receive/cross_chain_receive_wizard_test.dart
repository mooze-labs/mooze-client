import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/cross_chain_error_text.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/receive/cross_chain_receive_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_coin_option.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_deposit_instructions.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_network_option.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/cross_chain_conversion_scene.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_qr_panel.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets.dart';

import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));
final _next = find.byKey(const ValueKey('cross_chain_receive_next'));
final _generate = find.byKey(const ValueKey('cross_chain_receive_generate'));
final _refundField = find.byKey(const ValueKey('cross_chain_receive_refund'));
final _back = find.byType(BackButton);
final _scene = find.byType(CrossChainReceiveScene);
final _instructions = find.byType(CrossChainDepositInstructions);
final _launcher = find.text('launcher');
Finder _coin(CrossChainCoin coin) =>
    find.byKey(ValueKey('cross_chain_receive_coin_${coin.name}'));
Finder _route(CrossChainCoin coin, CrossChainNetwork network) => find.byKey(
  ValueKey('cross_chain_receive_route_${coin.name}_${network.name}'),
);

/// "Etapa [step] de 3".
Finder _stepOf(int step) => find.text(_t.setup_confirm_seed_step(step, 3));

/// Every route of the tests: USDT on TRON, Solana and TON, USDC on Base and
/// Stellar.
const _allRoutes = [
  tronInfo,
  solanaInfo,
  tonInfo,
  usdcBaseInfo,
  usdcStellarInfo,
];

/// [FakeCrossChainRepository] whose [createReceive] waits for [hold], as
/// SideShift takes its time to answer.
class _SlowRepository extends FakeCrossChainRepository {
  Completer<void>? hold;

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer> createReceive({
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? refundAddress,
  }) {
    final answer = super.createReceive(
      network: network,
      coin: coin,
      refundAddress: refundAddress,
    );
    return TaskEither(() async {
      final wait = hold;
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
    repository = _SlowRepository();
    tracker = FakeCrossChainTracker();
    clock = FakeClock();
  });

  /// Opens [screen] over a launcher, as the app pushes it. With
  /// [reduceMotion], the system asks for reduced motion.
  Future<TestApp> open(
    WidgetTester tester, {
    CrossChainReceiveScreen screen = const CrossChainReceiveScreen(),
    Size size = const Size(390, 844),
    bool reduceMotion = false,
  }) async {
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: Text('launcher')),
      routes: [GoRoute(path: '/receive', builder: (_, _) => screen)],
      clock: clock,
      size: size,
      stubs: ['/cross-chain/transfer/:id'],
      overrides: [
        ...trackingOverrides(repository: repository, tracker: tracker),
        RecordedAnalytics().providerOverride,
      ],
      around: reduceMotion
          ? (app) => Builder(
              builder: (context) => MediaQuery(
                data: MediaQueryData.fromView(
                  View.of(context),
                ).copyWith(disableAnimations: true),
                child: app,
              ),
            )
          : null,
    );
    unawaited(app.router.push('/receive'));
    await app.settle(tester);
    return app;
  }

  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<PrimaryButton>(button).isEnabled;

  bool coinSelected(WidgetTester tester, CrossChainCoin coin) =>
      tester.widget<CrossChainCoinOption>(_coin(coin)).selected;

  bool routeSelected(
    WidgetTester tester,
    CrossChainCoin coin,
    CrossChainNetwork network,
  ) => tester.widget<CrossChainNetworkOption>(_route(coin, network)).selected;

  /// The network tiles on screen that are chosen.
  Iterable<CrossChainNetworkOption> chosenRoutes(WidgetTester tester) => tester
      .widgetList<CrossChainNetworkOption>(find.byType(CrossChainNetworkOption))
      .where((option) => option.selected);

  Iterable<String> createCalls() =>
      repository.calls.where((c) => c.startsWith('createReceive'));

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

  /// Goes through the wizard to the refund step of [network].
  Future<void> chooseRoute(
    WidgetTester tester,
    TestApp app, {
    CrossChainCoin coin = CrossChainCoin.usdt,
    required CrossChainNetwork network,
  }) async {
    await tapAndSettle(tester, app, _coin(coin));
    await tapAndSettle(tester, app, _next);
    await tapAndSettle(tester, app, _route(coin, network));
    await tapAndSettle(tester, app, _next);
  }

  /// A receive SideShift created now on [network].
  CrossChainTransfer created({
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    required String depositAddress,
    String? memo,
  }) => fakeTransfer(
    id: 'receive-1',
    direction: CrossChainDirection.receive,
    network: network,
    coin: coin,
    fixedRate: false,
    createdAt: clock.now(),
    expiresAt: clock.now().add(const Duration(days: 7)),
    depositAddress: depositAddress,
    depositMemo: memo,
    depositAmount: null,
    settleAmount: null,
    amountUnits: null,
    counterpartyAddress: liquidAddress,
    refundAddress: null,
  );

  testWidgets('shows the step on screen out of three, with its title', (
    tester,
  ) async {
    repository.networkList = const Right(_allRoutes);
    final app = await open(tester);

    expect(_stepOf(1), findsOneWidget);
    expect(
      find.text(
        _t.cross_chain_receive_step_coin_title +
            _t.cross_chain_receive_step_coin_highlight,
      ),
      findsOneWidget,
    );

    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    expect(_stepOf(2), findsOneWidget);
    expect(_stepOf(1), findsNothing);
    expect(
      find.text(
        _t.cross_chain_receive_step_network_title +
            _t.cross_chain_receive_step_network_highlight('USDT'),
      ),
      findsOneWidget,
    );

    await tapAndSettle(
      tester,
      app,
      _route(CrossChainCoin.usdt, CrossChainNetwork.tron),
    );
    await tapAndSettle(tester, app, _next);
    expect(_stepOf(3), findsOneWidget);
    expect(_stepOf(2), findsNothing);
    expect(
      find.text(
        _t.cross_chain_receive_step_refund_title +
            _t.cross_chain_receive_step_refund_highlight,
      ),
      findsOneWidget,
    );
    expect(
      find.text(_t.cross_chain_receive_step_refund_subtitle('TRON')),
      findsOneWidget,
    );
    await app.close(tester);
  });

  testWidgets('keeps Continue off until a coin, then a network, is chosen', (
    tester,
  ) async {
    repository.networkList = const Right(_allRoutes);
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
    expect(_refundField, findsNothing);
    expect(_generate, findsNothing);

    await tapAndSettle(
      tester,
      app,
      _route(CrossChainCoin.usdc, CrossChainNetwork.base),
    );
    expect(enabled(tester, _next), isTrue);
    await tapAndSettle(tester, app, _next);
    expect(_stepOf(3), findsOneWidget);
    expect(enabled(tester, _generate), isTrue);
    expect(createCalls(), isEmpty);
    await app.close(tester);
  });

  testWidgets('the back button goes one step back, keeping the choices, and '
      'leaves from the first step', (tester) async {
    repository.networkList = const Right(_allRoutes);
    final app = await open(tester);
    await chooseRoute(
      tester,
      app,
      coin: CrossChainCoin.usdc,
      network: CrossChainNetwork.stellar,
    );
    await tester.enterText(_refundField, stellarAddress);
    await tester.pump();

    await tapAndSettle(tester, app, _back);
    expect(_stepOf(2), findsOneWidget);
    expect(
      routeSelected(tester, CrossChainCoin.usdc, CrossChainNetwork.stellar),
      isTrue,
    );
    expect(enabled(tester, _next), isTrue);

    await tapAndSettle(tester, app, _back);
    expect(_stepOf(1), findsOneWidget);
    expect(coinSelected(tester, CrossChainCoin.usdc), isTrue);
    expect(coinSelected(tester, CrossChainCoin.usdt), isFalse);
    expect(enabled(tester, _next), isTrue);

    // Forward again: the network and the refund address are still there.
    await tapAndSettle(tester, app, _next);
    expect(
      routeSelected(tester, CrossChainCoin.usdc, CrossChainNetwork.stellar),
      isTrue,
    );
    await tapAndSettle(tester, app, _next);
    expect(_stepOf(3), findsOneWidget);
    expect(
      find.descendant(of: _refundField, matching: find.text(stellarAddress)),
      findsOneWidget,
    );

    await tapAndSettle(tester, app, _back);
    await tapAndSettle(tester, app, _back);
    expect(_stepOf(1), findsOneWidget);
    expect(find.byType(CrossChainReceiveScreen), findsOneWidget);

    await tapAndSettle(tester, app, _back);
    expect(find.byType(CrossChainReceiveScreen), findsNothing);
    expect(_launcher, findsOneWidget);
    expect(createCalls(), isEmpty);
    await app.close(tester);
  });

  testWidgets('the system back goes one step back too, and leaves from the '
      'first step', (tester) async {
    final app = await open(tester);
    await chooseRoute(tester, app, network: CrossChainNetwork.tron);
    expect(_stepOf(3), findsOneWidget);

    await tester.binding.handlePopRoute();
    await app.settle(tester);
    expect(_stepOf(2), findsOneWidget);
    expect(
      routeSelected(tester, CrossChainCoin.usdt, CrossChainNetwork.tron),
      isTrue,
    );

    await tester.binding.handlePopRoute();
    await app.settle(tester);
    expect(_stepOf(1), findsOneWidget);
    expect(find.byType(CrossChainReceiveScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await app.settle(tester);
    expect(find.byType(CrossChainReceiveScreen), findsNothing);
    expect(_launcher, findsOneWidget);
    await app.close(tester);
  });

  testWidgets('another coin on the first step drops the network; the same '
      'coin keeps it', (tester) async {
    repository.networkList = const Right(_allRoutes);
    final app = await open(tester);
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    await tapAndSettle(
      tester,
      app,
      _route(CrossChainCoin.usdt, CrossChainNetwork.tron),
    );

    // The same coin again keeps its network.
    await tapAndSettle(tester, app, _back);
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    expect(
      routeSelected(tester, CrossChainCoin.usdt, CrossChainNetwork.tron),
      isTrue,
    );
    expect(enabled(tester, _next), isTrue);

    // Another coin has networks of its own, none chosen.
    await tapAndSettle(tester, app, _back);
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdc));
    await tapAndSettle(tester, app, _next);
    expect(find.text('Base'), findsOneWidget);
    expect(find.text('Stellar'), findsOneWidget);
    expect(find.text('TRON'), findsNothing);
    expect(chosenRoutes(tester), isEmpty);
    expect(enabled(tester, _next), isFalse);

    // Back on the first coin, its network is gone.
    await tapAndSettle(tester, app, _back);
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    expect(chosenRoutes(tester), isEmpty);
    expect(enabled(tester, _next), isFalse);
    await app.close(tester);
  });

  group('making the address', () {
    testWidgets('plays the scene, says when the address is ready, then shows '
        'where to send', (tester) async {
      final hold = repository.hold = Completer<void>();
      final app = await open(tester);
      await chooseRoute(tester, app, network: CrossChainNetwork.tron);

      await tester.tap(_generate);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scene, findsOneWidget);
      expect(find.text(_t.cross_chain_receive_making), findsOneWidget);
      expect(
        find.text(_t.cross_chain_receive_making_body('USDT', 'TRON')),
        findsOneWidget,
      );
      expect(_generate, findsNothing);
      expect(_stepOf(3), findsNothing);
      expect(_instructions, findsNothing);

      // No way out while the address is made.
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(_scene, findsOneWidget);
      expect(_launcher, findsNothing);

      // SideShift answers while the coins still turn.
      hold.complete();
      await tester.pump();
      expect(repository.calls, contains('createReceive:tron'));
      expect(find.text(_t.cross_chain_receive_making_done), findsOneWidget);
      expect(find.text(_t.cross_chain_receive_making), findsNothing);
      expect(_scene, findsOneWidget);
      expect(_instructions, findsNothing);

      // The instructions come once the scene ends.
      await app.settle(tester, frames: 25);
      expect(_scene, findsNothing);
      expect(_instructions, findsOneWidget);
      expect(
        find.text(_t.cross_chain_receive_instructions_title('USDT', 'TRON')),
        findsOneWidget,
      );
      expect(find.byType(PixQrPanel), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('waits on the scene at rest for a slow answer, then shows '
        'where to send', (tester) async {
      final hold = repository.hold = Completer<void>();
      final app = await open(tester);
      await chooseRoute(tester, app, network: CrossChainNetwork.tron);

      await tester.tap(_generate);
      await app.settle(tester, frames: 30);
      expect(_scene, findsOneWidget);
      expect(find.text(_t.cross_chain_receive_making), findsOneWidget);
      expect(_instructions, findsNothing);

      hold.complete();
      await app.settle(tester);
      expect(_scene, findsNothing);
      expect(_instructions, findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a failure stops the scene and goes back to the refund step '
        'with its text', (tester) async {
      final hold = repository.hold = Completer<void>();
      repository.receiveResult = const Left(
        CrossChainFailure(
          CrossChainErrorCode.tooManyOpenShifts,
          rawMessage: 'sideshift too_many_open_shifts: 5 open for TR7NHq',
        ),
      );
      final app = await open(tester);
      await chooseRoute(tester, app, network: CrossChainNetwork.tron);
      await tester.enterText(_refundField, tronAddress);
      await tester.pump();

      await tester.tap(_generate);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scene, findsOneWidget);

      hold.complete();
      await app.settle(tester);
      expect(_scene, findsNothing);
      expect(_instructions, findsNothing);
      expect(_stepOf(3), findsOneWidget);
      expect(
        find.text(
          crossChainErrorCodeText(_t, CrossChainErrorCode.tooManyOpenShifts),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _refundField, matching: find.text(tronAddress)),
        findsOneWidget,
      );
      expect(enabled(tester, _generate), isTrue);

      // The scene does not come back once its time is up.
      await app.settle(tester, frames: 25);
      expect(_scene, findsNothing);
      expect(_stepOf(3), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('under reduced motion, goes straight to the instructions', (
      tester,
    ) async {
      final app = await open(tester, reduceMotion: true);
      await chooseRoute(tester, app, network: CrossChainNetwork.tron);

      await tester.tap(_generate);
      await tester.pump();
      expect(_scene, findsNothing);
      expect(_instructions, findsOneWidget);
      expect(
        find.text(_t.cross_chain_receive_instructions_title('USDT', 'TRON')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('"new address" goes back to the refund step on the same '
        'route', (tester) async {
      repository.networkList = const Right(_allRoutes);
      // A memo network without its memo: the address is not shown, a new
      // one is offered.
      repository.receiveResult = Right(
        created(
          network: CrossChainNetwork.stellar,
          coin: CrossChainCoin.usdc,
          depositAddress: stellarAddress,
        ),
      );
      final app = await open(tester);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.stellar,
      );
      await tester.tap(_generate);
      await app.settle(tester, frames: 25);
      expect(_instructions, findsOneWidget);

      await tapAndSettle(
        tester,
        app,
        find.text(_t.cross_chain_receive_new_address),
      );
      expect(_instructions, findsNothing);
      expect(_stepOf(3), findsOneWidget);
      expect(
        find.text(_t.cross_chain_transfer_refund_hint('Stellar')),
        findsOneWidget,
      );
      expect(enabled(tester, _generate), isTrue);

      await tapAndSettle(tester, app, _back);
      expect(
        routeSelected(tester, CrossChainCoin.usdc, CrossChainNetwork.stellar),
        isTrue,
      );
      await tapAndSettle(tester, app, _back);
      expect(coinSelected(tester, CrossChainCoin.usdc), isTrue);
      await app.close(tester);
    });
  });

  group('opened with a choice', () {
    setUp(() => repository.networkList = const Right(_allRoutes));

    testWidgets('of a coin, starts on its networks', (tester) async {
      final app = await open(
        tester,
        screen: const CrossChainReceiveScreen(initialCoin: CrossChainCoin.usdc),
      );

      expect(_stepOf(2), findsOneWidget);
      expect(
        find.text(
          _t.cross_chain_receive_step_network_title +
              _t.cross_chain_receive_step_network_highlight('USDC'),
        ),
        findsOneWidget,
      );
      expect(find.text('Base'), findsOneWidget);
      expect(find.text('Stellar'), findsOneWidget);
      expect(find.text('TRON'), findsNothing);
      expect(chosenRoutes(tester), isEmpty);
      expect(enabled(tester, _next), isFalse);

      await tapAndSettle(tester, app, _back);
      expect(_stepOf(1), findsOneWidget);
      expect(coinSelected(tester, CrossChainCoin.usdc), isTrue);
      expect(enabled(tester, _next), isTrue);
      await app.close(tester);
    });

    testWidgets('of a coin and a network, starts on the refund address', (
      tester,
    ) async {
      final app = await open(
        tester,
        screen: const CrossChainReceiveScreen(
          initialCoin: CrossChainCoin.usdt,
          initialNetwork: CrossChainNetwork.ton,
        ),
      );

      expect(_stepOf(3), findsOneWidget);
      expect(
        find.text(_t.cross_chain_receive_step_refund_subtitle('TON')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_transfer_refund_hint('TON')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_receive_refund_memo_note),
        findsOneWidget,
      );
      expect(enabled(tester, _generate), isTrue);

      await tapAndSettle(tester, app, _back);
      expect(_stepOf(2), findsOneWidget);
      expect(
        routeSelected(tester, CrossChainCoin.usdt, CrossChainNetwork.ton),
        isTrue,
      );

      await tapAndSettle(tester, app, _next);
      await tester.tap(_generate);
      await app.settle(tester, frames: 25);
      expect(createCalls(), ['createReceive:ton']);
      await app.close(tester);
    });
  });

  testWidgets('puts the networks two per row on a phone, and one per row '
      'with a large text on a small phone', (tester) async {
    repository.networkList = const Right(_allRoutes);
    Offset at(CrossChainNetwork network) =>
        tester.getTopLeft(_route(CrossChainCoin.usdt, network));
    bool compact(CrossChainNetwork network) => tester
        .widget<CrossChainNetworkOption>(_route(CrossChainCoin.usdt, network))
        .compact;
    const usdtNetworks = [
      CrossChainNetwork.tron,
      CrossChainNetwork.solana,
      CrossChainNetwork.ton,
    ];

    var app = await open(tester);
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    // TRON and Solana share the first row; TON starts the second.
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
    expect(usdtNetworks.every(compact), isTrue);
    await app.close(tester);

    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    app = await open(tester, size: const Size(320, 640));
    await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
    await tapAndSettle(tester, app, _next);
    expect(
      at(CrossChainNetwork.solana).dy,
      greaterThan(at(CrossChainNetwork.tron).dy),
    );
    expect(
      at(CrossChainNetwork.ton).dy,
      greaterThan(at(CrossChainNetwork.solana).dy),
    );
    expect(at(CrossChainNetwork.solana).dx, at(CrossChainNetwork.tron).dx);
    expect(at(CrossChainNetwork.ton).dx, at(CrossChainNetwork.tron).dx);
    expect(usdtNetworks.any(compact), isFalse);
    expect(tester.takeException(), isNull);
    await app.close(tester);
  });
}
