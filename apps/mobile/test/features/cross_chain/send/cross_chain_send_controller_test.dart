import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_address_issue.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_quote.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/controllers/send/cross_chain_send_controller.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';

import '../support/fake_cross_chain.dart';

const _evmAddress = evmAddress;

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

/// USDT on TRON, Solana, Avalanche and Ethereum; USDC on Base, Ethereum and
/// Solana.
const _bothCoins = [
  tronInfo,
  solanaInfo,
  avalancheInfo,
  _usdtEthereumInfo,
  usdcBaseInfo,
  _usdcEthereumInfo,
  usdcSolanaInfo,
];

/// 100 USDT.
const _hundred = 10000000000;

void main() {
  late FakeCrossChainRepository repository;
  late DateTime now;
  late List<AnalyticsEvent> events;
  late List<CrossChainTransfer> tracked;
  late int syncs;
  late List<CrossChainNetworkInfo> refused;
  late CrossChainSendController controller;

  CrossChainSendController build({
    List<CrossChainNetworkInfo> networks = const [tronInfo, solanaInfo],
  }) => CrossChainSendController(
    repository: repository,
    rules: _TestRules(),
    networks: networks,
    now: () => now,
    track: events.add,
    onTransfer: tracked.add,
    onFunded: () async => syncs++,
    onRouteRefused: refused.add,
  );

  CrossChainQuote quote({
    CrossChainNetwork network = CrossChainNetwork.tron,
    CrossChainCoin coin = CrossChainCoin.usdt,
    int units = _hundred,
    Duration validFor = const Duration(minutes: 15),
    int fee = 40,
    int? missingFee,
    String id = 'q-1',
  }) => CrossChainQuote(
    quoteId: id,
    network: network,
    coin: coin,
    depositUnits: units,
    settleAmount: '96.2',
    rate: '0.962',
    expiresAt: now.add(validFor),
    feeEstimateSat: fee,
    missingFeeSat: missingFee,
  );

  /// A form ready for a quote: TRON, a TRON address, 100 USDT, rich wallet.
  Future<void> fillForm() async {
    controller.selectNetwork(CrossChainNetwork.tron);
    controller.setAddress(tronAddress);
    controller.setAmountText('100');
    controller.setBalance(1000 * 100000000);
    await Future<void>.delayed(Duration.zero);
  }

  /// A form under review.
  Future<void> review() async {
    await fillForm();
    repository.quote = Right(quote());
    expect(await controller.requestQuote(), isTrue);
  }

  setUp(() {
    repository = FakeCrossChainRepository();
    now = DateTime.utc(2026, 12, 5, 12);
    events = [];
    tracked = [];
    syncs = 0;
    refused = [];
    controller = build();
  });

  tearDown(() {
    if (controller.mounted) controller.dispose();
  });

  group('the form', () {
    test('starts with no network chosen when there are several', () {
      expect(controller.state.network, isNull);
      expect(controller.state.canQuote, isFalse);
    });

    test('a single network is chosen at once and its limits load', () async {
      controller.dispose();
      controller = build(networks: const [solanaInfo]);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.network, solanaInfo);
      expect(repository.calls, contains('pairLimits:solana'));
      expect(controller.state.minUnits, 20 * 100000000);
      expect(controller.state.maxUnits, 60000 * 100000000);
    });

    test('the address is kept exactly as typed; spaces are an issue', () async {
      controller.selectNetwork(CrossChainNetwork.tron);
      controller.setAddress(' $tronAddress\n');
      expect(controller.state.address, ' $tronAddress\n');
      expect(
        controller.state.addressStatus,
        CrossChainAddressStatus.whitespace,
      );
      expect(controller.state.canQuote, isFalse);
    });

    test('an address of another offered network offers that network', () {
      controller.selectNetwork(CrossChainNetwork.tron);
      controller.setAddress(solanaAddress);
      expect(
        controller.state.addressStatus,
        CrossChainAddressStatus.otherNetwork,
      );
      expect(controller.state.suggestedNetworks, [solanaInfo]);

      controller.selectNetwork(CrossChainNetwork.solana);
      expect(controller.state.addressStatus, CrossChainAddressStatus.valid);
      expect(controller.state.suggestedNetworks, isEmpty);
    });

    test('without a network, a known address suggests it, never picks it', () {
      controller.setAddress(solanaAddress);
      expect(controller.state.network, isNull);
      expect(
        controller.state.addressStatus,
        CrossChainAddressStatus.chooseNetwork,
      );
      expect(controller.state.suggestedNetworks, [solanaInfo]);
    });

    test('an EVM address suggests every offered EVM network', () {
      const polygonInfo = CrossChainNetworkInfo(
        network: CrossChainNetwork.polygon,
        displayName: 'Polygon',
      );
      const bscInfo = CrossChainNetworkInfo(
        network: CrossChainNetwork.bsc,
        displayName: 'BSC',
      );
      controller.dispose();
      controller = build(networks: const [tronInfo, polygonInfo, bscInfo]);
      controller.selectNetwork(CrossChainNetwork.tron);
      controller.setAddress(_evmAddress);
      expect(controller.state.suggestedNetworks, [polygonInfo, bscInfo]);
      expect(controller.state.network, tronInfo);
    });

    test('an address of a network that is not offered says so', () {
      controller.selectNetwork(CrossChainNetwork.tron);
      controller.setAddress(_evmAddress);
      expect(
        controller.state.addressStatus,
        CrossChainAddressStatus.unsupportedNetwork,
      );
      expect(controller.state.suggestedNetworks, isEmpty);
    });

    test('a Liquid address points to the Liquid send', () {
      controller.setAddress(liquidAddress);
      expect(controller.state.addressStatus, CrossChainAddressStatus.liquid);
      controller.selectNetwork(CrossChainNetwork.tron);
      expect(controller.state.addressStatus, CrossChainAddressStatus.liquid);
      controller.setAddress('');
      expect(controller.state.addressStatus, CrossChainAddressStatus.none);
    });

    test('the amount is checked against the limits and the balance', () async {
      await fillForm();
      expect(controller.state.canQuote, isTrue);

      controller.setAmountText('19.99');
      expect(controller.state.amountIssue, CrossChainAmountIssue.belowMinimum);
      controller.setAmountText('60000.01');
      expect(controller.state.amountIssue, CrossChainAmountIssue.aboveMaximum);
      controller.setAmountText('1000.01');
      expect(controller.state.amountIssue, CrossChainAmountIssue.aboveBalance);
      controller.setAmountText('1.123456789');
      expect(controller.state.amountIssue, CrossChainAmountIssue.invalid);
      controller.setAmountText('');
      expect(controller.state.amountIssue, isNull);
      expect(controller.state.canQuote, isFalse);
    });

    test('the largest amount is the balance capped at the maximum', () async {
      await fillForm();
      controller.setBalance(123456789012);
      expect(controller.useLargestAmount(), '1234.56789012');
      expect(controller.state.amountUnits, 123456789012);

      controller.setBalance(70000 * 100000000);
      expect(controller.useLargestAmount(), '60000');
    });

    test(
      'limits that fail to load block the quote and can be retried',
      () async {
        repository.limits = const Left(
          CrossChainFailure(CrossChainErrorCode.network),
        );
        await fillForm();
        expect(
          controller.state.limitsFailure?.code,
          CrossChainErrorCode.network,
        );
        expect(controller.state.canQuote, isFalse);

        repository.limits = const Right(
          CrossChainPairLimits(min: '20', max: '60000', rate: '0.962'),
        );
        controller.retryLimits();
        await Future<void>.delayed(Duration.zero);
        expect(controller.state.limitsFailure, isNull);
        expect(controller.state.canQuote, isTrue);
      },
    );

    test('a limits answer of an earlier network is dropped', () async {
      final held = _HeldLimitsRepository();
      repository = held;
      controller.dispose();
      controller = build();
      controller.selectNetwork(CrossChainNetwork.tron);
      controller.selectNetwork(CrossChainNetwork.solana);
      // Solana answers first, then the late TRON answer.
      held.answer(
        CrossChainNetwork.solana,
        const CrossChainPairLimits(min: '3', max: '30000', rate: '0.981'),
      );
      held.answer(
        CrossChainNetwork.tron,
        const CrossChainPairLimits(min: '22.44', max: '60000', rate: '0.96'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.network, solanaInfo);
      expect(controller.state.minUnits, 3 * 100000000);
      expect(controller.state.maxUnits, 30000 * 100000000);
    });
  });

  group('the quote', () {
    test('is asked for the network and the amount of the form', () async {
      await review();
      expect(repository.calls, contains('sendQuote:tron:$_hundred'));
      expect(controller.state.phase, CrossChainSendPhase.review);
      expect(
        controller.state.quoteCutoff,
        now.add(const Duration(minutes: 15) - const Duration(seconds: 30)),
      );
    });

    test('a quote for another amount is never reviewed', () async {
      await fillForm();
      repository.quote = Right(quote(units: _hundred + 1));
      expect(await controller.requestQuote(), isFalse);
      expect(controller.state.phase, CrossChainSendPhase.editing);
      expect(controller.state.quote, isNull);
      expect(controller.state.failure?.code, CrossChainErrorCode.unexpected);
    });

    test('a quote with 30 s or less left is refused', () async {
      await fillForm();
      repository.quote = Right(quote(validFor: const Duration(seconds: 30)));
      expect(await controller.requestQuote(), isFalse);
      expect(controller.state.failure?.code, CrossChainErrorCode.quoteExpired);
    });

    test('a fresh quote of the same form is reused', () async {
      await review();
      final quotes = repository.calls.where((c) => c.startsWith('sendQuote'));
      expect(quotes, hasLength(1));
      expect(await controller.requestQuote(), isTrue);
      expect(
        repository.calls.where((c) => c.startsWith('sendQuote')),
        hasLength(1),
      );
    });

    test('a change of the form drops the quote', () async {
      await review();
      controller.setAmountText('50');
      expect(controller.state.quote, isNull);
      expect(controller.state.phase, CrossChainSendPhase.editing);
    });

    test('a failed quote shows its failure and stays on the form', () async {
      await fillForm();
      repository.quote = const Left(
        CrossChainFailure(CrossChainErrorCode.rateLimited),
      );
      expect(await controller.requestQuote(), isFalse);
      expect(controller.state.phase, CrossChainSendPhase.editing);
      expect(controller.state.failure?.code, CrossChainErrorCode.rateLimited);
    });

    test('a limit in a refusal replaces the one of the form', () async {
      await fillForm();
      repository.quote = const Left(
        CrossChainFailure(CrossChainErrorCode.belowMinimum, limit: '150.5'),
      );
      expect(await controller.requestQuote(), isFalse);
      expect(controller.state.minUnits, 15050000000);
      expect(controller.state.amountIssue, CrossChainAmountIssue.belowMinimum);
      expect(controller.state.canQuote, isFalse);

      controller.setAmountText('200');
      repository.quote = const Left(
        CrossChainFailure(CrossChainErrorCode.aboveMaximum, limit: '180'),
      );
      expect(await controller.requestQuote(), isFalse);
      expect(controller.state.maxUnits, 18000000000);
      expect(controller.state.amountIssue, CrossChainAmountIssue.aboveMaximum);
    });

    test('a refusal without a number keeps the limits of the form', () async {
      await fillForm();
      repository.quote = const Left(
        CrossChainFailure(CrossChainErrorCode.belowMinimum),
      );
      expect(await controller.requestQuote(), isFalse);
      expect(controller.state.minUnits, 20 * 100000000);
      expect(controller.state.amountIssue, isNull);
    });

    test('a route that is off leaves the flow and creates nothing', () async {
      await fillForm();
      repository.quote = const Left(
        CrossChainFailure(CrossChainErrorCode.pairNotAllowed),
      );
      expect(await controller.requestQuote(), isFalse);

      expect(refused, [tronInfo]);
      expect(controller.state.networks, [solanaInfo]);
      // Nothing takes its place: the user picks another network.
      expect(controller.state.network, isNull);
      expect(controller.state.minUnits, isNull);
      expect(controller.state.canQuote, isFalse);
      expect(
        controller.state.failure?.code,
        CrossChainErrorCode.pairNotAllowed,
      );
      expect(repository.sendRequests, isEmpty);
    });
  });

  group('the send', () {
    test('sends the reviewed quote, address and fee cap', () async {
      await review();
      expect(await controller.confirm(), isTrue);

      final request = repository.sendRequests.single;
      expect(request.quoteId, 'q-1');
      expect(request.network, CrossChainNetwork.tron);
      expect(request.destination, tronAddress);
      expect(request.depositUnits, _hundred);
      // 40 sats estimated: 50 sats of margin, the floor.
      expect(request.maxFeeSat, 90);
      expect(controller.state.phase, CrossChainSendPhase.sent);
    });

    test('a quote without L-BTC for the fee is reviewed, never sent', () async {
      await fillForm();
      repository.quote = Right(quote(fee: 42, missingFee: 42));
      expect(await controller.requestQuote(), isTrue);
      expect(controller.state.phase, CrossChainSendPhase.review);
      expect(controller.state.quote!.lacksFee, isTrue);

      expect(await controller.confirm(), isFalse);
      expect(repository.sendRequests, isEmpty);
      expect(
        controller.state.failure?.code,
        CrossChainErrorCode.insufficientFunds,
      );
      expect(controller.state.phase, CrossChainSendPhase.review);
      expect(controller.state.quoteUsed, isFalse);
    });

    test('a quote without L-BTC is asked again, never reused', () async {
      await fillForm();
      repository.quote = Right(quote(fee: 42, missingFee: 42));
      expect(await controller.requestQuote(), isTrue);

      // The wallet may have L-BTC now: the next quote carries the fee.
      repository.quote = Right(quote(id: 'q-2'));
      expect(await controller.requestQuote(), isTrue);
      expect(
        repository.calls.where((c) => c.startsWith('sendQuote')),
        hasLength(2),
      );
      expect(controller.state.quote!.lacksFee, isFalse);
      expect(await controller.confirm(), isTrue);
      expect(repository.sendRequests.single.quoteId, 'q-2');
    });

    test('the fee cap is the estimate plus half, at least 50 sats', () {
      expect(CrossChainSendController.maxFeeFor(0), 50);
      expect(CrossChainSendController.maxFeeFor(40), 90);
      expect(CrossChainSendController.maxFeeFor(300), 450);
    });

    test('a sent transfer reaches the tracker and the wallet syncs', () async {
      await review();
      await controller.confirm();
      expect(tracked, hasLength(1));
      expect(syncs, 1);
      expect(events.map((e) => e.name), [
        'cross_chain_send_started',
        'cross_chain_send_submission_succeeded',
      ]);
      expect(events.first.properties, {'network': 'tron', 'coin': 'usdt'});
    });

    test('a second confirm during a send does nothing', () async {
      await review();
      repository.holdSend = Completer<void>();
      final first = controller.confirm();
      expect(controller.state.phase, CrossChainSendPhase.executing);
      expect(await controller.confirm(), isFalse);
      repository.holdSend!.complete();
      expect(await first, isTrue);
      expect(repository.sendRequests, hasLength(1));
    });

    test('an expired quote is not sent', () async {
      await review();
      now = now.add(const Duration(minutes: 14, seconds: 31));
      expect(await controller.confirm(), isFalse);
      expect(repository.sendRequests, isEmpty);
      expect(controller.state.failure?.code, CrossChainErrorCode.quoteExpired);
    });

    test('an expired quote can be replaced by a new one', () async {
      await review();
      now = now.add(const Duration(minutes: 15));
      repository.quote = Right(quote(id: 'q-2'));
      expect(await controller.refreshQuote(), isTrue);
      expect(controller.state.quote?.quoteId, 'q-2');
      expect(await controller.confirm(), isTrue);
      expect(repository.sendRequests.single.quoteId, 'q-2');
    });

    test('an unknown creation ends the flow and is never sent again', () async {
      await review();
      repository.sendResult = const Left(
        CrossChainFailure(CrossChainErrorCode.outcomeUnknown),
      );
      expect(await controller.confirm(), isTrue);
      expect(controller.state.phase, CrossChainSendPhase.outcomeUnknown);
      expect(controller.state.isFinished, isTrue);

      expect(await controller.confirm(), isFalse);
      expect(await controller.requestQuote(), isFalse);
      expect(await controller.refreshQuote(), isFalse);
      controller.setAmountText('50');
      expect(controller.state.amountText, '100');
      expect(repository.sendRequests, hasLength(1));
      expect(events.last.properties, {
        'network': 'tron',
        'coin': 'usdt',
        'error_code': 'outcome_unknown',
      });
    });

    test('an unclassified failure is treated as an unknown outcome', () async {
      await review();
      repository.sendResult = const Left(
        CrossChainFailure(CrossChainErrorCode.unexpected),
      );
      expect(await controller.confirm(), isTrue);
      expect(controller.state.phase, CrossChainSendPhase.outcomeUnknown);
    });

    test(
      'an unknown broadcast ends the flow with the tracked transfer',
      () async {
        await review();
        repository.sendResult = Right(
          CrossChainSendResult(transfer: fakeTransfer(), outcomeUnknown: true),
        );
        expect(await controller.confirm(), isTrue);
        expect(controller.state.phase, CrossChainSendPhase.outcomeUnknown);
        expect(controller.state.result?.outcomeUnknown, isTrue);
        expect(tracked, hasLength(1));
        expect(await controller.confirm(), isFalse);
        expect(repository.sendRequests, hasLength(1));
      },
    );

    test('a route turned off after the quote ends the review', () async {
      await review();
      repository.sendResult = const Left(
        CrossChainFailure(CrossChainErrorCode.pairNotAllowed),
      );
      expect(await controller.confirm(), isFalse);
      expect(controller.state.phase, CrossChainSendPhase.editing);
      expect(controller.state.quote, isNull);
      expect(controller.state.network, isNull);
      expect(refused, [tronInfo]);
      expect(await controller.confirm(), isFalse);
      expect(repository.sendRequests, hasLength(1));
    });

    test(
      'a refusal that created nothing is never an unknown outcome',
      () async {
        for (final code in [
          CrossChainErrorCode.quoteUsed,
          CrossChainErrorCode.creationInProgress,
          CrossChainErrorCode.tooManyOpenShifts,
          CrossChainErrorCode.pairUnavailable,
          CrossChainErrorCode.temporarilyUnavailable,
          CrossChainErrorCode.unavailable,
        ]) {
          controller.dispose();
          controller = build();
          await review();
          repository.sendResult = Left(CrossChainFailure(code));
          final sent = repository.sendRequests.length;
          expect(await controller.confirm(), isFalse, reason: code.name);
          expect(controller.state.phase, CrossChainSendPhase.review);
          expect(controller.state.quoteUsed, isTrue, reason: code.name);
          expect(await controller.confirm(), isFalse);
          expect(repository.sendRequests, hasLength(sent + 1));
        }
      },
    );

    test('a refused send keeps the review and asks for a new quote', () async {
      await review();
      repository.sendResult = const Left(
        CrossChainFailure(CrossChainErrorCode.feeLimitExceeded),
      );
      expect(await controller.confirm(), isFalse);
      expect(controller.state.phase, CrossChainSendPhase.review);
      expect(controller.state.quoteUsed, isTrue);
      expect(
        controller.state.failure?.code,
        CrossChainErrorCode.feeLimitExceeded,
      );

      // The used quote is never sent again.
      expect(await controller.confirm(), isFalse);
      expect(repository.sendRequests, hasLength(1));

      repository.sendResult = null;
      repository.quote = Right(quote(id: 'q-2'));
      expect(await controller.refreshQuote(), isTrue);
      expect(controller.state.quoteUsed, isFalse);
      expect(await controller.confirm(), isTrue);
      expect(repository.sendRequests.last.quoteId, 'q-2');
      expect(
        events
            .where((e) => e.name == 'cross_chain_send_failed')
            .single
            .properties,
        {'network': 'tron', 'coin': 'usdt', 'error_code': 'unknown'},
      );
    });
  });

  group('the coin', () {
    setUp(() {
      controller.dispose();
      controller = build(networks: _bothCoins);
    });

    test('with routes of both coins, none is chosen at first', () {
      expect(controller.state.coins, [
        CrossChainCoin.usdt,
        CrossChainCoin.usdc,
      ]);
      expect(controller.state.coin, isNull);
      expect(controller.state.network, isNull);
      expect(controller.state.coinNetworks, isEmpty);
      // No coin, no network to pick.
      controller.selectNetwork(CrossChainNetwork.tron);
      expect(controller.state.network, isNull);
    });

    test('a single coin is chosen at once', () {
      controller.dispose();
      controller = build();
      expect(controller.state.coins, [CrossChainCoin.usdt]);
      expect(controller.state.coin, CrossChainCoin.usdt);
      expect(controller.state.coinNetworks, [tronInfo, solanaInfo]);
    });

    test('the choice offers only the networks of that coin', () async {
      controller.selectCoin(CrossChainCoin.usdc);
      expect(controller.state.coinNetworks, [
        usdcBaseInfo,
        _usdcEthereumInfo,
        usdcSolanaInfo,
      ]);
      // TRON carries only USDT.
      controller.selectNetwork(CrossChainNetwork.tron);
      expect(controller.state.network, isNull);

      controller.selectNetwork(CrossChainNetwork.base);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.network, usdcBaseInfo);
      expect(repository.calls, contains('pairLimits:base:usdc'));
      expect(controller.state.minUnits, 20 * 100000000);

      controller.selectCoin(CrossChainCoin.usdt);
      expect(controller.state.coinNetworks, [
        tronInfo,
        solanaInfo,
        avalancheInfo,
        _usdtEthereumInfo,
      ]);
      expect(controller.state.network, isNull);
      expect(controller.state.limits, isNull);
    });

    test('a network both coins have stays chosen', () async {
      controller.selectCoin(CrossChainCoin.usdt);
      controller.selectNetwork(CrossChainNetwork.solana);
      controller.setAddress(solanaAddress);
      expect(controller.state.addressStatus, CrossChainAddressStatus.valid);

      controller.selectCoin(CrossChainCoin.usdc);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.network, usdcSolanaInfo);
      expect(controller.state.addressStatus, CrossChainAddressStatus.valid);
      expect(repository.calls, contains('pairLimits:solana:usdc'));
    });

    test('a coin with a single route chooses it', () async {
      controller.dispose();
      controller = build(networks: const [tronInfo, solanaInfo, usdcBaseInfo]);
      controller.selectCoin(CrossChainCoin.usdc);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.network, usdcBaseInfo);
      expect(repository.calls, contains('pairLimits:base:usdc'));
    });

    test('an EVM address under USDC offers Base among its networks', () {
      controller.selectCoin(CrossChainCoin.usdc);
      controller.setAddress(_evmAddress);
      expect(
        controller.state.addressStatus,
        CrossChainAddressStatus.chooseNetwork,
      );
      expect(controller.state.suggestedNetworks, [
        usdcBaseInfo,
        _usdcEthereumInfo,
      ]);
      // Several fit: the app picks none.
      expect(controller.state.network, isNull);

      controller.selectNetwork(CrossChainNetwork.ethereum);
      expect(controller.state.addressStatus, CrossChainAddressStatus.valid);
      expect(controller.state.suggestedNetworks, isEmpty);
    });

    test('without a coin, an address of both coins asks for the coin', () {
      controller.setAddress(_evmAddress);
      expect(
        controller.state.addressStatus,
        CrossChainAddressStatus.chooseCoin,
      );
      expect(controller.state.suggestedNetworks, isEmpty);
      expect(controller.state.coin, isNull);

      controller.setAddress(solanaAddress);
      expect(
        controller.state.addressStatus,
        CrossChainAddressStatus.chooseCoin,
      );
    });

    test('without a coin, an address of one network suggests its route', () {
      controller.setAddress(tronAddress);
      expect(
        controller.state.addressStatus,
        CrossChainAddressStatus.chooseNetwork,
      );
      expect(controller.state.suggestedNetworks, [tronInfo]);
      expect(controller.state.coin, isNull);

      // The user picks the route; its coin comes with it.
      controller.selectRoute(tronInfo);
      expect(controller.state.coin, CrossChainCoin.usdt);
      expect(controller.state.network, tronInfo);
      expect(controller.state.addressStatus, CrossChainAddressStatus.valid);
    });

    test('an address of a network of the other coin never switches it', () {
      // TRON carries only USDT.
      controller.selectCoin(CrossChainCoin.usdc);
      controller.setAddress(tronAddress);
      expect(controller.state.network, isNull);
      expect(controller.state.addressStatus, CrossChainAddressStatus.otherCoin);

      controller.selectNetwork(CrossChainNetwork.base);
      expect(controller.state.addressStatus, CrossChainAddressStatus.otherCoin);
      expect(controller.state.suggestedNetworks, isEmpty);
      expect(controller.state.coin, CrossChainCoin.usdc);
    });

    test('a USDC send quotes and sends USDC on the chosen network', () async {
      controller.selectCoin(CrossChainCoin.usdc);
      controller.selectNetwork(CrossChainNetwork.base);
      controller.setAddress(_evmAddress);
      controller.setAmountText('100');
      controller.setBalance(1000 * 100000000);
      await Future<void>.delayed(Duration.zero);
      repository.quote = Right(
        quote(network: CrossChainNetwork.base, coin: CrossChainCoin.usdc),
      );
      expect(await controller.requestQuote(), isTrue);
      expect(repository.calls, contains('sendQuote:base:$_hundred:usdc'));
      expect(controller.state.quote?.coin, CrossChainCoin.usdc);

      expect(await controller.confirm(), isTrue);
      final request = repository.sendRequests.single;
      expect(request.coin, CrossChainCoin.usdc);
      expect(request.network, CrossChainNetwork.base);
      expect(request.destination, _evmAddress);
      expect(events.map((e) => e.properties), [
        {'network': 'base', 'coin': 'usdc'},
        {'network': 'base', 'coin': 'usdc'},
      ]);
    });

    test('a quote of the other coin is never reviewed', () async {
      controller.selectCoin(CrossChainCoin.usdc);
      controller.selectNetwork(CrossChainNetwork.ethereum);
      controller.setAddress(_evmAddress);
      controller.setAmountText('100');
      controller.setBalance(1000 * 100000000);
      await Future<void>.delayed(Duration.zero);
      repository.quote = Right(quote(network: CrossChainNetwork.ethereum));
      expect(await controller.requestQuote(), isFalse);
      expect(controller.state.quote, isNull);
      expect(controller.state.failure?.code, CrossChainErrorCode.unexpected);
    });

    test('a fresh quote is reused only for the same coin', () async {
      controller.selectCoin(CrossChainCoin.usdt);
      controller.selectNetwork(CrossChainNetwork.solana);
      controller.setAddress(solanaAddress);
      controller.setAmountText('100');
      controller.setBalance(1000 * 100000000);
      await Future<void>.delayed(Duration.zero);
      repository.quote = Right(quote(network: CrossChainNetwork.solana));
      expect(await controller.requestQuote(), isTrue);
      controller.selectCoin(CrossChainCoin.usdc);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.quote, isNull);
      repository.quote = Right(
        quote(network: CrossChainNetwork.solana, coin: CrossChainCoin.usdc),
      );
      expect(await controller.requestQuote(), isTrue);
      expect(repository.calls.where((c) => c.startsWith('sendQuote')), [
        'sendQuote:solana:$_hundred',
        'sendQuote:solana:$_hundred:usdc',
      ]);
    });
  });
}

/// The fake rules, plus what the core does that they leave out: a Liquid
/// address is `liquid` on any network.
class _TestRules extends FakeCrossChainAddressRules {
  @override
  CrossChainAddressIssue? check(CrossChainNetwork network, String address) {
    if (address.startsWith('lq1')) return CrossChainAddressIssue.liquid;
    return super.check(network, address);
  }
}

/// Holds each limits call until the test answers it.
class _HeldLimitsRepository extends FakeCrossChainRepository {
  final _held = <CrossChainNetwork, Completer<CrossChainPairLimits>>{};

  void answer(CrossChainNetwork network, CrossChainPairLimits limits) =>
      _held[network]!.complete(limits);

  @override
  TaskEither<CrossChainFailure, CrossChainPairLimits> pairLimits({
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? amount,
  }) {
    final held = _held[network] = Completer<CrossChainPairLimits>();
    return TaskEither(() async => Right(await held.future));
  }
}
