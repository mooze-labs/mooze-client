import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_quote.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/cross_chain_error_text.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/send/cross_chain_send_providers.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_result_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_review_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/cross_chain_conversion_scene.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_network_option.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_copy_field.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/send/cross_chain_choice_option.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/widgets.dart';

import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));

final _addressField = find.byKey(const ValueKey('cross_chain_address_field'));
final _amountField = find.byKey(const ValueKey('cross_chain_amount_field'));
final _memoField = find.byKey(const ValueKey('cross_chain_memo_field'));
final _next = find.byKey(const ValueKey('cross_chain_send_next'));
final _continue = find.byKey(const ValueKey('cross_chain_send_continue'));
final _back = find.byType(BackButton);
final _suggestion = find.byKey(
  const ValueKey('cross_chain_network_suggestion'),
);
final _slide = find.byKey(const ValueKey('cross_chain_review_slide'));
final _refresh = find.byKey(const ValueKey('cross_chain_review_refresh'));
final _paid = find.byKey(const ValueKey('cross_chain_review_paid'));
final _arrives = find.byKey(const ValueKey('cross_chain_review_arrives'));
final _destination = find.byKey(
  const ValueKey('cross_chain_review_destination'),
);
final _notesTitle = find.text(_t.cross_chain_send_review_notes_title);
final _notesBody = find.byKey(const ValueKey('cross_chain_review_notes_body'));

Finder _network(CrossChainNetwork network) =>
    find.byKey(ValueKey('cross_chain_network_${network.name}'));
Finder _coin(CrossChainCoin coin) =>
    find.byKey(ValueKey('cross_chain_coin_${coin.name}'));

/// "Etapa [step] de 4".
Finder _stepOf(int step) => find.text(_t.setup_confirm_seed_step(step, 4));

/// [text] inside one leg of the review hero.
Finder _inLeg(Finder leg, String text) =>
    find.descendant(of: leg, matching: find.text(text));

final _sendScene = find.byType(CrossChainSendScene);

/// The value of the copy field of the result keyed [name].
String _copyValue(WidgetTester tester, String name) => tester
    .widget<PixCopyField>(find.byKey(ValueKey('cross_chain_result_$name')))
    .value;

/// The opacity of the title of a sent result.
double _titleOpacity(WidgetTester tester) => tester
    .widget<FadeTransition>(
      find
          .ancestor(
            of: find.text(_t.cross_chain_send_sent_title),
            matching: find.byType(FadeTransition),
          )
          .first,
    )
    .opacity
    .value;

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

/// Routes of both coins: USDT on TRON, Solana, TON and Ethereum; USDC on
/// Base, Ethereum and Stellar.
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

void main() {
  late FakeCrossChainRepository repository;
  late FakeCrossChainTracker tracker;
  late RecordedAnalytics analytics;
  late FakeClock clock;

  /// The core's journal of outgoing operations.
  late List<OutgoingOperation> journal;

  setUp(() {
    journal = [];
    clock = FakeClock(DateTime.now());
    repository = FakeCrossChainRepository();
    tracker = FakeCrossChainTracker();
    analytics = RecordedAnalytics();
  });

  Future<TestApp> open(
    WidgetTester tester, {
    int? balance = _balance,
    List<CrossChainNetworkInfo>? networks,
    bool reduceMotion = false,
  }) async {
    final app = await pumpApp(
      tester,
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
      initialLocation: CrossChainPaths.send,
      clock: clock,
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
      stubs: ['/home', '/send-asset', '/swap', CrossChainPaths.transfer],
      overrides: [
        ...trackingOverrides(repository: repository, tracker: tracker),
        if (networks != null)
          crossChainNetworksProvider.overrideWith((ref) async => networks),
        crossChainUsdtBalanceProvider.overrideWith((ref) async => balance),
        crossChainAfterFundingProvider.overrideWithValue(() async {}),
        operationsRepositoryProvider.overrideWithValue(_Journal(journal)),
        analytics.providerOverride,
      ],
    );
    await app.read(analyticsProvider).start();
    await app.settle(tester);
    return app;
  }

  /// Taps [finder] and pumps one frame: for a choice inside a step.
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pump();
  }

  /// Taps [target] and lets the next step slide in.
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

  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<PrimaryButton>(button).isEnabled;

  bool networkSelected(WidgetTester tester, CrossChainNetwork network) =>
      tester.widget<CrossChainNetworkOption>(_network(network)).selected;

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

  /// TRON, a TRON address and 100 USDT, on the amount step.
  Future<void> fill(WidgetTester tester, TestApp app) async {
    await chooseRoute(tester, app, network: CrossChainNetwork.tron);
    await enterAddress(tester, tronAddress);
    await goToAmount(tester, app);
    await type(tester, _amountField, '100');
  }

  group('the form', () {
    testWidgets('offers the networks and waits for a complete form', (
      tester,
    ) async {
      final app = await open(tester);
      expect(find.text(_t.cross_chain_send_title), findsOneWidget);

      await tapAndSettle(tester, app, _next);
      expect(find.text('TRON'), findsOneWidget);
      expect(find.text('Solana'), findsOneWidget);
      expect(enabled(tester, _next), isFalse);

      await tapAndSettle(tester, app, _network(CrossChainNetwork.tron));
      await tapAndSettle(tester, app, _next);
      expect(enabled(tester, _next), isFalse);
      await enterAddress(tester, tronAddress);
      expect(enabled(tester, _next), isTrue);

      await goToAmount(tester, app);
      expect(enabled(tester, _continue), isFalse);
      await type(tester, _amountField, '100');
      expect(enabled(tester, _continue), isTrue);
      expect(
        find.text(
          _t.cross_chain_send_amount_limits('20,00 USDT', '60.000,00 USDT'),
        ),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('a space in the address is an error, never trimmed', (
      tester,
    ) async {
      final app = await open(tester);
      await chooseRoute(tester, app, network: CrossChainNetwork.tron);
      await enterAddress(tester, '$tronAddress ');
      expect(find.text(_t.cross_chain_send_address_whitespace), findsOneWidget);
      expect(
        tester.widget<TextField>(_addressField).controller!.text,
        '$tronAddress ',
      );
      expect(enabled(tester, _next), isFalse);
      await app.close(tester);
    });

    testWidgets('an address of another network offers the switch', (
      tester,
    ) async {
      final app = await open(tester);
      await chooseRoute(tester, app, network: CrossChainNetwork.tron);
      await enterAddress(tester, solanaAddress);
      expect(
        find.text(_t.cross_chain_send_address_other_network('TRON')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_send_switch_title('Solana')),
        findsOneWidget,
      );
      expect(enabled(tester, _next), isFalse);

      await tap(tester, find.byKey(const ValueKey('cross_chain_use_solana')));
      await tester.pump();
      expect(
        find.text(_t.cross_chain_send_address_other_network('TRON')),
        findsNothing,
      );
      expect(_suggestion, findsNothing);
      expect(
        find.text(_t.cross_chain_send_step_address_subtitle('USDT', 'Solana')),
        findsOneWidget,
      );
      expect(enabled(tester, _next), isTrue);

      // The network step shows the switch as the choice.
      await tapAndSettle(tester, app, _back);
      expect(networkSelected(tester, CrossChainNetwork.solana), isTrue);
      expect(networkSelected(tester, CrossChainNetwork.tron), isFalse);
      expect(
        tester
            .widget<Semantics>(
              find
                  .descendant(
                    of: _network(CrossChainNetwork.solana),
                    matching: find.byType(Semantics),
                  )
                  .first,
            )
            .properties
            .selected,
        isTrue,
      );
      await app.close(tester);
    });

    testWidgets('an amount out of the limits or the balance says why', (
      tester,
    ) async {
      final app = await open(tester);
      await chooseRoute(tester, app, network: CrossChainNetwork.tron);
      await enterAddress(tester, tronAddress);
      await goToAmount(tester, app);
      expect(find.text(_t.wallet_send_available_balance), findsOneWidget);
      expect(find.text('1.000,00 USDT'), findsOneWidget);
      final max = find.byKey(const ValueKey('cross_chain_amount_max'));
      expect(
        find.descendant(of: max, matching: find.text(_t.common_max)),
        findsOneWidget,
      );
      await type(tester, _amountField, '19,99');
      expect(
        find.text(_t.cross_chain_send_amount_below_min('20,00 USDT')),
        findsOneWidget,
      );
      expect(enabled(tester, _continue), isFalse);
      await type(tester, _amountField, '2000');
      expect(
        find.text(_t.cross_chain_send_amount_above_balance),
        findsOneWidget,
      );
      expect(enabled(tester, _continue), isFalse);
      await tap(tester, max);
      expect(tester.widget<TextField>(_amountField).controller!.text, '1000');
      expect(find.text(_t.cross_chain_send_amount_above_balance), findsNothing);
      expect(enabled(tester, _continue), isTrue);
      await app.close(tester);
    });

    testWidgets('a refused quote stays on the amount with its text', (
      tester,
    ) async {
      repository.quote = const Left(
        CrossChainFailure(CrossChainErrorCode.rateLimited),
      );
      final app = await open(tester);
      await fill(tester, app);
      await tapAndSettle(tester, app, _continue);

      expect(repository.calls.where((c) => c.startsWith('sendQuote')), [
        'sendQuote:tron:10000000000',
      ]);
      expect(
        find.text(crossChainErrorCodeText(_t, CrossChainErrorCode.rateLimited)),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_send_review_title), findsNothing);
      expect(_stepOf(4), findsOneWidget);
      expect(tester.widget<TextField>(_amountField).controller!.text, '100');
      expect(enabled(tester, _continue), isTrue);
      await app.close(tester);
    });

    testWidgets('where the feature is off, it points to the Liquid send', (
      tester,
    ) async {
      final app = await open(tester, networks: const []);
      expect(find.text(_t.cross_chain_send_unavailable_title), findsOneWidget);
      await tap(tester, find.text(_t.cross_chain_common_entry_send_liquid));
      await app.settle(tester);
      expect(app.stubs.last, '/send-asset');
      await app.close(tester);
    });
  });

  group('the coin', () {
    testWidgets('comes before the network and filters the networks', (
      tester,
    ) async {
      final app = await open(tester, networks: _routes);
      expect(
        find.text(
          _t.cross_chain_send_step_coin_title +
              _t.cross_chain_send_step_coin_highlight,
        ),
        findsOneWidget,
      );
      expect(_coin(CrossChainCoin.usdt), findsOneWidget);
      expect(_coin(CrossChainCoin.usdc), findsOneWidget);
      expect(find.text(_t.cross_chain_send_coin_converted), findsOneWidget);
      // No coin yet: no network to pick.
      expect(_network(CrossChainNetwork.tron), findsNothing);
      expect(enabled(tester, _next), isFalse);

      await tapAndSettle(tester, app, _coin(CrossChainCoin.usdc));
      await tapAndSettle(tester, app, _next);
      expect(_network(CrossChainNetwork.base), findsOneWidget);
      expect(_network(CrossChainNetwork.ethereum), findsOneWidget);
      expect(_network(CrossChainNetwork.stellar), findsOneWidget);
      expect(_network(CrossChainNetwork.tron), findsNothing);
      expect(_network(CrossChainNetwork.ton), findsNothing);
      expect(find.text('USDC · ERC-20'), findsOneWidget);
      expect(
        find.text(_t.cross_chain_send_route_note_any('USDC')),
        findsOneWidget,
      );

      await tapAndSettle(tester, app, _network(CrossChainNetwork.base));
      expect(
        find.text(_t.cross_chain_send_route_note('USDC', 'Base')),
        findsOneWidget,
      );

      await tapAndSettle(tester, app, _back);
      await tapAndSettle(tester, app, _coin(CrossChainCoin.usdt));
      await tapAndSettle(tester, app, _next);
      expect(_network(CrossChainNetwork.tron), findsOneWidget);
      expect(_network(CrossChainNetwork.base), findsNothing);
      expect(find.text('USDT · ERC-20'), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a single coin comes chosen', (tester) async {
      final app = await open(tester);
      expect(_coin(CrossChainCoin.usdt), findsOneWidget);
      expect(_coin(CrossChainCoin.usdc), findsNothing);
      expect(
        tester
            .widget<CrossChainChoiceOption>(_coin(CrossChainCoin.usdt))
            .selected,
        isTrue,
      );
      expect(enabled(tester, _next), isTrue);

      await tapAndSettle(tester, app, _next);
      expect(_stepOf(2), findsOneWidget);
      expect(
        find.text(_t.cross_chain_send_route_note_any('USDT')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('the memo field shows only on TON and Stellar', (tester) async {
      final app = await open(tester, networks: _routes);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.stellar,
      );
      expect(_memoField, findsOneWidget);
      expect(find.text(_t.cross_chain_send_memo_label), findsOneWidget);
      expect(find.text(_t.cross_chain_send_memo_help), findsOneWidget);

      await tapAndSettle(tester, app, _back);
      await tapAndSettle(tester, app, _network(CrossChainNetwork.base));
      await tapAndSettle(tester, app, _next);
      expect(_memoField, findsNothing);

      await tapAndSettle(tester, app, _back);
      await tapAndSettle(tester, app, _back);
      await chooseRoute(tester, app, network: CrossChainNetwork.ton);
      expect(_memoField, findsOneWidget);

      await tapAndSettle(tester, app, _back);
      await tapAndSettle(tester, app, _network(CrossChainNetwork.tron));
      await tapAndSettle(tester, app, _next);
      expect(_memoField, findsNothing);
      await app.close(tester);
    });

    testWidgets('an EVM address on another USDC network offers Base and '
        'Ethereum and picks none', (tester) async {
      final app = await open(tester, networks: _routes);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.stellar,
      );
      await enterAddress(tester, evmAddress);
      expect(find.text(_t.cross_chain_send_several_title), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cross_chain_use_base')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cross_chain_use_ethereum')),
        findsOneWidget,
      );
      expect(enabled(tester, _next), isFalse);

      await tap(tester, find.byKey(const ValueKey('cross_chain_use_base')));
      await tester.pump();
      expect(_suggestion, findsNothing);
      expect(
        find.text(_t.cross_chain_send_step_address_subtitle('USDC', 'Base')),
        findsOneWidget,
      );
      expect(enabled(tester, _next), isTrue);

      await tapAndSettle(tester, app, _back);
      expect(networkSelected(tester, CrossChainNetwork.base), isTrue);
      expect(networkSelected(tester, CrossChainNetwork.stellar), isFalse);
      expect(
        find.text(_t.cross_chain_send_route_note('USDC', 'Base')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('the address comes after the coin and the network, so an EVM '
        'address never waits for a coin', (tester) async {
      final app = await open(tester, networks: _routes);
      expect(_addressField, findsNothing);
      await tapAndSettle(tester, app, _coin(CrossChainCoin.usdc));
      await tapAndSettle(tester, app, _next);
      expect(_addressField, findsNothing);
      await tapAndSettle(tester, app, _network(CrossChainNetwork.base));
      await tapAndSettle(tester, app, _next);

      await enterAddress(tester, evmAddress);
      expect(
        find.byKey(const ValueKey('cross_chain_address_choose_coin')),
        findsNothing,
      );
      expect(find.text(_t.cross_chain_send_address_choose_coin), findsNothing);
      expect(_suggestion, findsNothing);
      expect(enabled(tester, _next), isTrue);
      await app.close(tester);
    });

    testWidgets('an address of a network of the other coin says which coin', (
      tester,
    ) async {
      final app = await open(tester, networks: _routes);
      await chooseRoute(tester, app, network: CrossChainNetwork.tron);
      await enterAddress(tester, stellarAddress);
      expect(
        find.text(_t.cross_chain_send_address_other_coin('USDC')),
        findsOneWidget,
      );
      expect(enabled(tester, _next), isFalse);
      await app.close(tester);
    });

    testWidgets('a USDC send shows USDT leaving and USDC arriving', (
      tester,
    ) async {
      repository.quote = Right(
        CrossChainQuote(
          quoteId: 'q-1',
          network: CrossChainNetwork.base,
          coin: CrossChainCoin.usdc,
          depositUnits: 100 * 100000000,
          settleAmount: '99.1',
          rate: '0.991',
          expiresAt: clock.now().add(const Duration(minutes: 15)),
          feeEstimateSat: 40,
        ),
      );
      final app = await open(tester, networks: _routes);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.base,
      );
      await enterAddress(tester, evmAddress);
      await goToAmount(tester, app);
      await type(tester, _amountField, '100');
      await tapAndSettle(tester, app, _continue);

      expect(find.text(_t.cross_chain_send_review_title), findsOneWidget);
      expect(find.text('USDC na Base'), findsOneWidget);
      expect(find.text(shortenMiddle(evmAddress)), findsOneWidget);
      expect(_inLeg(_paid, '100,00 USDT'), findsOneWidget);
      expect(_inLeg(_paid, _t.cross_chain_send_review_leaving), findsOneWidget);
      expect(_inLeg(_arrives, '~99,1 USDC'), findsOneWidget);
      expect(
        _inLeg(_arrives, _t.cross_chain_send_review_arriving('Base')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_send_review_rate_value('0,991', 'USDC')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_common_minutes_range('5', '30')),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_send_review_memo_label), findsNothing);

      await tester.ensureVisible(_slide);
      await slideToConfirm(tester);
      await app.settle(tester);

      final request = repository.sendRequests.single;
      expect(request.coin, CrossChainCoin.usdc);
      expect(request.network, CrossChainNetwork.base);
      expect(request.destinationMemo, isNull);
      expect(
        find.text(_t.cross_chain_send_sent_body('Base', 'USDC')),
        findsOneWidget,
      );
      expect(analytics.events.map((e) => e.properties), [
        {'network': 'base', 'coin': 'usdc'},
        {'network': 'base', 'coin': 'usdc'},
      ]);
      await app.close(tester);
    });

    testWidgets('a Stellar send without a memo shows none at its end', (
      tester,
    ) async {
      repository.quote = Right(
        CrossChainQuote(
          quoteId: 'q-1',
          network: CrossChainNetwork.stellar,
          coin: CrossChainCoin.usdc,
          depositUnits: 100 * 100000000,
          settleAmount: '99.5',
          rate: '0.995',
          expiresAt: clock.now().add(const Duration(minutes: 15)),
          feeEstimateSat: 40,
        ),
      );
      final app = await open(tester, networks: _routes);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.stellar,
      );
      await enterAddress(tester, stellarAddress);
      await goToAmount(tester, app);
      await type(tester, _amountField, '100');
      await tapAndSettle(tester, app, _continue);
      await tester.ensureVisible(_slide);
      await slideToConfirm(tester);
      await app.settle(tester);

      expect(repository.sendRequests.single.destinationMemo, isNull);
      expect(find.text(_t.cross_chain_send_sent_title), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cross_chain_result_memo')),
        findsNothing,
      );
      await app.close(tester);
    });

    testWidgets('a Stellar memo reaches the review and the send', (
      tester,
    ) async {
      repository.quote = Right(
        CrossChainQuote(
          quoteId: 'q-1',
          network: CrossChainNetwork.stellar,
          coin: CrossChainCoin.usdc,
          depositUnits: 100 * 100000000,
          settleAmount: '99.5',
          rate: '0.995',
          expiresAt: clock.now().add(const Duration(minutes: 15)),
          feeEstimateSat: 40,
        ),
      );
      final app = await open(tester, networks: _routes);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.stellar,
      );
      await enterAddress(tester, stellarAddress, memo: '4021337');
      await goToAmount(tester, app);
      await type(tester, _amountField, '100');
      await tapAndSettle(tester, app, _continue);

      expect(find.text(_t.cross_chain_send_review_memo_label), findsOneWidget);
      expect(find.text('4021337'), findsOneWidget);
      expect(
        find.text(_t.cross_chain_common_minutes_range('5', '20')),
        findsOneWidget,
      );
      await tester.ensureVisible(_slide);
      await slideToConfirm(tester);
      await app.settle(tester);

      final request = repository.sendRequests.single;
      expect(request.coin, CrossChainCoin.usdc);
      expect(request.network, CrossChainNetwork.stellar);
      expect(request.destination, stellarAddress);
      expect(request.destinationMemo, '4021337');
      // The end plays the wallet's USDT turning into USDC on Stellar, and
      // keeps the memo at hand.
      final scene = tester.widget<CrossChainSendScene>(_sendScene);
      expect(scene.coin, CrossChainCoin.usdc);
      expect(scene.network, CrossChainNetwork.stellar);
      expect(
        find.text(_t.cross_chain_send_sent_body('Stellar', 'USDC')),
        findsOneWidget,
      );
      expect(_copyValue(tester, 'memo'), '4021337');
      await app.close(tester);
    });
  });

  group('the review', () {
    CrossChainQuote tronQuote(Duration validFor, {int? missingFee}) =>
        CrossChainQuote(
          quoteId: 'q-1',
          network: CrossChainNetwork.tron,
          depositUnits: 100 * 100000000,
          settleAmount: '96.2',
          rate: '0.962',
          expiresAt: clock.now().add(validFor),
          feeEstimateSat: 40,
          missingFeeSat: missingFee,
        );

    Future<TestApp> openReview(
      WidgetTester tester, {
      Duration validFor = const Duration(minutes: 15),
      int? missingFee,
      bool reduceMotion = false,
    }) async {
      repository.quote = Right(tronQuote(validFor, missingFee: missingFee));
      final app = await open(tester, reduceMotion: reduceMotion);
      await fill(tester, app);
      await tapAndSettle(tester, app, _continue);
      return app;
    }

    testWidgets(
      'without L-BTC for the fee, shows the quote with the slide off',
      (tester) async {
        final app = await openReview(tester, missingFee: 42);
        final notice = find.byKey(
          const ValueKey('cross_chain_review_fee_missing'),
        );

        // The quote shows as usual: what leaves and what would arrive.
        expect(_inLeg(_paid, '100,00 USDT'), findsOneWidget);
        expect(_inLeg(_arrives, '~96,2 USDT'), findsOneWidget);
        expect(notice, findsOneWidget);
        expect(
          find.descendant(
            of: notice,
            matching: find.text(_t.cross_chain_send_review_fee_missing('42')),
          ),
          findsOneWidget,
        );
        expect(find.text(_t.wallet_send_lbtc_banner_title), findsOneWidget);
        expect(
          find.text(_t.cross_chain_send_review_liquid_fee_missing),
          findsOneWidget,
        );
        expect(
          find.text(_t.cross_chain_send_review_liquid_fee_missing_detail('42')),
          findsOneWidget,
        );
        expect(
          find.text(_t.cross_chain_send_review_liquid_fee_value('42')),
          findsNothing,
        );
        // The slide stays on the screen, off.
        expect(_slide, findsOneWidget);
        expect(tester.widget<SlideToConfirmButton>(_slide).isEnabled, isFalse);
        expect(_refresh, findsNothing);
        expect(repository.sendRequests, isEmpty);

        // The notice opens SWAP, to get L-BTC.
        await tapAndSettle(tester, app, notice);
        expect(app.stubs.last, '/swap');
        await app.close(tester);
      },
    );

    testWidgets('with L-BTC for the fee, shows no notice', (tester) async {
      final app = await openReview(tester);
      expect(
        find.byKey(const ValueKey('cross_chain_review_fee_missing')),
        findsNothing,
      );
      expect(tester.widget<SlideToConfirmButton>(_slide).isEnabled, isTrue);
      await app.close(tester);
    });

    testWidgets('shows what leaves, what arrives, the fees and the time', (
      tester,
    ) async {
      final app = await openReview(tester);
      expect(find.text(_t.cross_chain_send_review_title), findsOneWidget);
      // The destination as on the wallet's send: the address with its middle
      // shortened, and the coin and the network under it.
      expect(
        find.descendant(
          of: _destination,
          matching: find.text(shortenMiddle(tronAddress)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cross_chain_review_route')),
          matching: find.text('USDT na TRON (TRC-20)'),
        ),
        findsOneWidget,
      );
      // How long the quote holds sits right under what arrives, above the
      // destination.
      final countdown = tester.getRect(
        find.byKey(const ValueKey('cross_chain_review_countdown')),
      );
      expect(countdown.top, greaterThan(tester.getRect(_arrives).bottom));
      expect(countdown.bottom, lessThan(tester.getRect(_destination).top));
      // The slide alone at the bottom: the app bar's back leads to the form.
      expect(find.text(_t.cross_chain_send_review_edit), findsNothing);
      expect(
        find.byKey(const ValueKey('cross_chain_powered_by')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cross_chain_review_hero')),
        findsOneWidget,
      );
      expect(_inLeg(_paid, '100,00 USDT'), findsOneWidget);
      expect(_inLeg(_paid, _t.cross_chain_send_review_leaving), findsOneWidget);
      expect(_inLeg(_arrives, '~96,2 USDT'), findsOneWidget);
      expect(
        _inLeg(_arrives, _t.cross_chain_send_review_arriving('TRON')),
        findsOneWidget,
      );
      // The amounts show once, in the hero: the summary no longer repeats
      // them.
      expect(find.text('100,00 USDT'), findsOneWidget);
      expect(find.text('~96,2 USDT'), findsOneWidget);
      expect(
        find.text(_t.cross_chain_send_review_rate_value('0,962', 'USDT')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_send_review_liquid_fee_value('40')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_send_review_liquid_fee_max('90')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_common_minutes_range('5', '20')),
        findsOneWidget,
      );
      expect(_slide, findsOneWidget);
      await app.close(tester);
    });

    testWidgets('keeps the notes closed under their warning title, and opens '
        'them on a tap', (tester) async {
      final app = await openReview(tester);
      final notes = find.byKey(const ValueKey('cross_chain_review_notes'));
      // Closed, the title still says to check the network and the address,
      // inside the panel of the details.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cross_chain_review_summary')),
          matching: notes,
        ),
        findsOneWidget,
      );
      expect(_notesTitle, findsOneWidget);
      expect(_notesBody, findsNothing);
      expect(
        find.text(_t.cross_chain_send_review_notes_irreversible),
        findsNothing,
      );

      await tester.ensureVisible(_notesTitle);
      await tester.pump();
      await tapAndSettle(tester, app, _notesTitle);
      expect(
        find.descendant(
          of: _notesBody,
          matching: find.text(_t.cross_chain_send_review_notes_irreversible),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _notesBody,
          matching: find.text(_t.cross_chain_send_review_fee_note),
        ),
        findsOneWidget,
      );

      await tapAndSettle(tester, app, _notesTitle);
      expect(_notesBody, findsNothing);
      await app.close(tester);
    });

    testWidgets('an expired quote offers only a new quote, which brings the '
        'slide back', (tester) async {
      final app = await openReview(
        tester,
        validFor: const Duration(seconds: 32),
      );
      expect(_slide, findsOneWidget);
      clock.advance(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 1));
      expect(_slide, findsNothing);
      expect(_refresh, findsOneWidget);
      expect(find.text(_t.cross_chain_send_review_expired), findsOneWidget);

      repository.quote = Right(tronQuote(const Duration(minutes: 15)));
      await tap(tester, _refresh);
      await app.settle(tester);
      expect(
        repository.calls.where((c) => c.startsWith('sendQuote')),
        hasLength(2),
      );
      expect(_refresh, findsNothing);
      expect(_slide, findsOneWidget);
      expect(find.text(_t.cross_chain_send_review_expired), findsNothing);
      await app.close(tester);
    });

    testWidgets('a send succeeds as sent for conversion, never completed', (
      tester,
    ) async {
      final app = await openReview(tester);
      await tester.ensureVisible(_slide);
      await slideToConfirm(tester);
      await app.settle(tester);

      expect(repository.sendRequests.single.destination, tronAddress);
      expect(find.text(_t.cross_chain_send_sent_title), findsOneWidget);
      expect(
        find.text(_t.cross_chain_send_sent_body('TRON', 'USDT')),
        findsOneWidget,
      );
      expect(find.textContaining('Concluído'), findsNothing);
      // As the wallet's send ends: the scene, the amount that left, what
      // the destination should get, and the addresses to copy.
      final scene = tester.widget<CrossChainSendScene>(_sendScene);
      expect(scene.coin, CrossChainCoin.usdt);
      expect(scene.network, CrossChainNetwork.tron);
      expect(
        tester
            .widget<SendHeroAmount>(
              find.byKey(const ValueKey('cross_chain_result_amount')),
            )
            .digits,
        '100,00',
      );
      expect(
        find.text(
          _t.cross_chain_transfer_hero_destination_expected(
            '96,2 USDT',
            'TRON',
          ),
        ),
        findsOneWidget,
      );
      expect(_copyValue(tester, 'destination'), tronAddress);
      expect(_copyValue(tester, 'txid'), 'ab' * 32);
      expect(
        find.byKey(const ValueKey('cross_chain_result_memo')),
        findsNothing,
      );
      expect(tracker.current, hasLength(1));
      expect(analytics.events.map((e) => e.name), [
        'cross_chain_send_started',
        'cross_chain_send_submission_succeeded',
      ]);
      expect(analytics.events.first.properties, {
        'network': 'tron',
        'coin': 'usdt',
      });

      await tap(tester, find.byKey(const ValueKey('cross_chain_result_track')));
      await app.settle(tester);
      final details = CrossChainPaths.transferOf(tracker.current.single.id);
      expect(app.stubs.locations, contains(details));
      expect(find.text('stub ${CrossChainPaths.transfer}'), findsOneWidget);
      // Back from the details goes home, not to the finished flow.
      app.router.pop();
      await app.settle(tester);
      expect(find.text('stub /home'), findsOneWidget);
      expect(find.text(_t.cross_chain_send_sent_title), findsNothing);
      await app.close(tester);
    });

    testWidgets('the screen stays while the send runs', (tester) async {
      final app = await openReview(tester);
      repository.holdSend = Completer<void>();
      await tester.ensureVisible(_slide);
      await slideToConfirm(tester);
      await tester.pump();

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text(_t.cross_chain_send_review_title), findsOneWidget);

      repository.holdSend!.complete();
      await app.settle(tester);
      expect(find.text(_t.cross_chain_send_sent_title), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('the title shows once the coin of the destination lands', (
      tester,
    ) async {
      final app = await openReview(tester);
      await tester.ensureVisible(_slide);
      await slideToConfirm(tester);
      await app.settle(tester);

      expect(_sendScene, findsOneWidget);
      expect(_titleOpacity(tester), lessThan(1));

      await app.settle(tester, frames: 25);
      expect(_titleOpacity(tester), 1);
      await app.close(tester);
    });

    testWidgets('under reduced motion, the end shows at once', (tester) async {
      final app = await openReview(tester, reduceMotion: true);
      await tester.ensureVisible(_slide);
      await slideToConfirm(tester);
      await app.settle(tester);

      expect(_sendScene, findsOneWidget);
      expect(_titleOpacity(tester), 1);
      await app.close(tester);
    });

    testWidgets(
      'an unknown outcome says nothing was paid and offers no retry',
      (tester) async {
        repository.sendResult = const Left(
          CrossChainFailure(CrossChainErrorCode.outcomeUnknown),
        );
        final app = await openReview(tester);
        await tester.ensureVisible(_slide);
        await slideToConfirm(tester);
        await app.settle(tester);

        expect(find.text(_t.cross_chain_send_unknown_title), findsOneWidget);
        expect(find.text(_t.cross_chain_error_outcome_unknown), findsOneWidget);
        // Nothing may have moved: nothing plays.
        expect(_sendScene, findsNothing);
        expect(_slide, findsNothing);
        expect(_refresh, findsNothing);
        expect(
          find.byKey(const ValueKey('cross_chain_result_track')),
          findsNothing,
        );
        expect(repository.sendRequests, hasLength(1));

        await tap(
          tester,
          find.byKey(const ValueKey('cross_chain_result_home')),
        );
        await app.settle(tester);
        expect(app.stubs.last, '/home');
        await app.close(tester);
      },
    );

    testWidgets('a refused send shows its text and asks for a new quote', (
      tester,
    ) async {
      repository.sendResult = const Left(
        CrossChainFailure(CrossChainErrorCode.insufficientFunds),
      );
      final app = await openReview(tester);
      await tester.ensureVisible(_slide);
      await slideToConfirm(tester);
      await app.settle(tester);

      expect(
        find.text(_t.cross_chain_error_insufficient_funds),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_send_review_not_sent), findsOneWidget);
      expect(_slide, findsNothing);
      expect(_refresh, findsOneWidget);
      await app.close(tester);
    });

    testWidgets('an earlier transfer of unknown outcome keeps the slide off', (
      tester,
    ) async {
      journal.add(
        OutgoingOperation(
          localId: 'op-1',
          kind: OperationKind.liquidSend,
          wallet: ChainId.liquid,
          state: OperationState.unknown,
          blocks: const {SpendKind.crossChain},
          createdAt: DateTime(2026),
          destination: 'lq1qqdeposit',
          amountSat: 1000,
          feeSat: 30,
        ),
      );
      final app = await openReview(tester);
      expect(tester.widget<SlideToConfirmButton>(_slide).isEnabled, isFalse);
      expect(find.text(_t.ops_cross_chain_unknown_title), findsWidgets);
      await app.close(tester);
    });
  });
}

/// The core journal, with the records of the test.
class _Journal implements OperationsRepository {
  _Journal(this.ops);

  final List<OutgoingOperation> ops;

  @override
  Future<List<OutgoingOperation>> list() async => ops;

  @override
  Future<List<OutgoingOperation>> check(ChainId wallet) async => const [];

  @override
  Future<OutgoingOperation> rebroadcast(String localId) =>
      throw UnimplementedError();

  @override
  Future<int> unreadableCount() async => 0;
}
