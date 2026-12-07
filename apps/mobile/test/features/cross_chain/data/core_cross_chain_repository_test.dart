import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/cross_chain/data/mappers/core_cross_chain_mapper.dart';
import 'package:mooze_mobile/features/cross_chain/data/repositories/core_cross_chain_repository.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_quote.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';

import '../../../support/fake_mooze_core.dart';
import '../support/fake_cross_chain.dart';

const _walletId = 'wallet-1';

/// 2026-12-05 02:00 UTC.
final _createdMs = BigInt.from(
  DateTime.utc(2026, 12, 5, 2).millisecondsSinceEpoch,
);

CrossChainTransferDto transferDto({
  String id = 't-1',
  TransferPhaseDto phase = TransferPhaseDto.awaitingDeposit,
  BigInt? createdAtMs,
  bool isTerminal = false,
  StableCoinDto coin = StableCoinDto.usdt,
  StableNetworkDto network = StableNetworkDto.tron,
}) => CrossChainTransferDto(
  id: id,
  direction: TransferDirectionDto.send,
  coin: coin,
  network: network,
  phase: phase,
  status: 'waiting',
  fixedRate: true,
  createdAtMs: createdAtMs ?? _createdMs,
  updatedAtMs: (createdAtMs ?? _createdMs) + BigInt.from(1000),
  expiresAtMs: _createdMs + BigInt.from(900000),
  depositAddress: liquidAddress,
  depositMemo: 'memo',
  depositMin: '20',
  depositMax: '60000',
  depositAmount: '100',
  settleAmount: '96.2',
  rate: '0.962',
  networkFee: '1.2',
  amountUnits: BigInt.from(10000000000),
  counterpartyAddress: tronAddress,
  refundAddress: liquidAddress,
  fundingTxid: 'ab' * 32,
  depositHash: 'cd' * 32,
  settleHash: null,
  issue: 'incorrect amount',
  needsRefundAddress: false,
  isTerminal: isTerminal,
);

void main() {
  late FakeMoozeCore core;
  late CoreCrossChainRepository repository;

  setUp(() {
    core = FakeMoozeCore();
    repository = CoreCrossChainRepository(
      core: Future.value(core),
      walletId: Future.value(_walletId),
    );
  });

  Future<CrossChainFailure> failureOf<T>(
    TaskEither<CrossChainFailure, T> task,
  ) async => (await task.run()).getLeft().toNullable()!;

  group('maps the answers of the core', () {
    test('permission and networks', () async {
      core.returns<bool>(#sideshiftPermissions, true);
      core.returns<List<CrossChainNetworkDto>>(#sideshiftNetworks, const [
        CrossChainNetworkDto(
          coin: StableCoinDto.usdt,
          network: StableNetworkDto.tron,
          displayName: 'TRON',
          tokenStandard: 'TRC-20',
          needsMemo: false,
        ),
        CrossChainNetworkDto(
          coin: StableCoinDto.usdt,
          network: StableNetworkDto.ton,
          displayName: 'TON',
          tokenStandard: 'Jetton',
          needsMemo: true,
        ),
        CrossChainNetworkDto(
          coin: StableCoinDto.usdc,
          network: StableNetworkDto.base,
          displayName: 'Base',
          needsMemo: false,
        ),
        CrossChainNetworkDto(
          coin: StableCoinDto.usdc,
          network: StableNetworkDto.stellar,
          displayName: 'Stellar',
          needsMemo: true,
        ),
      ]);

      expect((await repository.canCreateTransfers().run()).toNullable(), true);
      final networks = (await repository.networks().run()).toNullable();
      expect(networks, const [
        tronInfo,
        tonInfo,
        usdcBaseInfo,
        usdcStellarInfo,
      ]);
    });

    test('the limits of a pair', () async {
      core.returns<CrossChainPairDto>(
        #sideshiftPair,
        const CrossChainPairDto(min: '22.44', max: '60000', rate: '0.9623'),
      );
      final limits =
          (await repository
                  .pairLimits(
                    direction: CrossChainDirection.receive,
                    network: CrossChainNetwork.solana,
                    amount: '100',
                  )
                  .run())
              .toNullable()!;

      final call = core.callsTo(#sideshiftPair).single;
      expect(
        call.arg<TransferDirectionDto>('direction'),
        TransferDirectionDto.receive,
      );
      expect(call.arg<StableCoinDto>('coin'), StableCoinDto.usdt);
      expect(call.arg<StableNetworkDto>('network'), StableNetworkDto.solana);
      expect(call.arg<String?>('amount'), '100');
      expect(
        (limits.min, limits.max, limits.rate),
        ('22.44', '60000', '0.9623'),
      );
    });

    test('the limits of a USDC pair carry the coin', () async {
      core.returns<CrossChainPairDto>(
        #sideshiftPair,
        const CrossChainPairDto(min: '20', max: '50000', rate: '0.9991'),
      );
      await repository
          .pairLimits(
            direction: CrossChainDirection.send,
            network: CrossChainNetwork.base,
            coin: CrossChainCoin.usdc,
          )
          .run();

      final call = core.callsTo(#sideshiftPair).single;
      expect(call.arg<StableCoinDto>('coin'), StableCoinDto.usdc);
      expect(call.arg<StableNetworkDto>('network'), StableNetworkDto.base);
      expect(call.arg<String?>('amount'), isNull);
    });

    test('a quote, in integers and UTC', () async {
      core.returns<CrossChainQuoteDto>(
        #sideshiftSendQuote,
        CrossChainQuoteDto(
          quoteId: 'q-1',
          coin: StableCoinDto.usdt,
          network: StableNetworkDto.tron,
          depositUnits: BigInt.from(10000000000),
          settleAmount: '96.23',
          rate: '0.9623',
          expiresAtMs: _createdMs,
          feeEstimateSat: BigInt.from(41),
        ),
      );
      final quote =
          (await repository
                  .sendQuote(
                    network: CrossChainNetwork.tron,
                    amountUnits: 10000000000,
                  )
                  .run())
              .toNullable()!;

      final call = core.callsTo(#sideshiftSendQuote).single;
      expect(call.arg<StableCoinDto>('coin'), StableCoinDto.usdt);
      expect(call.arg<StableNetworkDto>('network'), StableNetworkDto.tron);
      expect(call.arg<BigInt>('amountUnits'), BigInt.from(10000000000));
      expect(quote.quoteId, 'q-1');
      expect(quote.network, CrossChainNetwork.tron);
      expect(quote.coin, CrossChainCoin.usdt);
      expect(quote.depositUnits, 10000000000);
      expect(quote.settleAmount, '96.23');
      expect(quote.expiresAt, DateTime.utc(2026, 12, 5, 2));
      expect(quote.feeEstimateSat, 41);
      expect(quote.missingFeeSat, isNull);
      expect(quote.lacksFee, isFalse);
    });

    test('a quote without L-BTC for the fee keeps what is missing', () async {
      core.returns<CrossChainQuoteDto>(
        #sideshiftSendQuote,
        CrossChainQuoteDto(
          quoteId: 'q-1',
          coin: StableCoinDto.usdt,
          network: StableNetworkDto.tron,
          depositUnits: BigInt.from(10000000000),
          settleAmount: '96.23',
          rate: '0.9623',
          expiresAtMs: _createdMs,
          feeEstimateSat: BigInt.from(42),
          missingFeeSat: BigInt.from(42),
        ),
      );
      final quote =
          (await repository
                  .sendQuote(
                    network: CrossChainNetwork.tron,
                    amountUnits: 10000000000,
                  )
                  .run())
              .toNullable()!;

      expect(quote.missingFeeSat, 42);
      expect(quote.lacksFee, isTrue);
      expect(quote.settleAmount, '96.23');
    });

    test('a USDC quote asks for USDC and keeps the coin', () async {
      core.returns<CrossChainQuoteDto>(
        #sideshiftSendQuote,
        CrossChainQuoteDto(
          quoteId: 'q-2',
          coin: StableCoinDto.usdc,
          network: StableNetworkDto.stellar,
          depositUnits: BigInt.from(2500000000),
          settleAmount: '24.97',
          rate: '0.9988',
          expiresAtMs: _createdMs,
          feeEstimateSat: BigInt.from(41),
        ),
      );
      final quote =
          (await repository
                  .sendQuote(
                    network: CrossChainNetwork.stellar,
                    amountUnits: 2500000000,
                    coin: CrossChainCoin.usdc,
                  )
                  .run())
              .toNullable()!;

      final call = core.callsTo(#sideshiftSendQuote).single;
      expect(call.arg<StableCoinDto>('coin'), StableCoinDto.usdc);
      expect(call.arg<StableNetworkDto>('network'), StableNetworkDto.stellar);
      expect(quote.coin, CrossChainCoin.usdc);
      expect(quote.network, CrossChainNetwork.stellar);
    });

    test('a transfer, field by field', () async {
      core.returns<CrossChainTransferDto?>(#sideshiftGet, transferDto());
      final t = (await repository.get('t-1').run()).toNullable()!;

      final call = core.callsTo(#sideshiftGet).single;
      expect(call.arg<String>('walletId'), _walletId);
      expect(call.arg<String>('transferId'), 't-1');
      expect(t.id, 't-1');
      expect(t.direction, CrossChainDirection.send);
      expect(t.network, CrossChainNetwork.tron);
      expect(t.coin, CrossChainCoin.usdt);
      expect(t.phase, CrossChainPhase.awaitingDeposit);
      expect(t.status, 'waiting');
      expect(t.fixedRate, isTrue);
      expect(t.createdAt, DateTime.utc(2026, 12, 5, 2));
      expect(t.updatedAt, DateTime.utc(2026, 12, 5, 2, 0, 1));
      expect(t.expiresAt, DateTime.utc(2026, 12, 5, 2, 15));
      expect(t.depositAddress, liquidAddress);
      expect(t.depositMemo, 'memo');
      expect((t.depositMin, t.depositMax), ('20', '60000'));
      expect((t.depositAmount, t.settleAmount), ('100', '96.2'));
      expect((t.rate, t.networkFee), ('0.962', '1.2'));
      expect(t.amountUnits, 10000000000);
      expect(t.counterpartyAddress, tronAddress);
      expect(t.refundAddress, liquidAddress);
      expect(t.fundingTxid, 'ab' * 32);
      expect(t.depositHash, 'cd' * 32);
      expect(t.settleHash, isNull);
      expect(t.issue, 'incorrect amount');
      expect(t.needsRefundAddress, isFalse);
      expect(t.isTerminal, isFalse);
    });

    test('every phase', () async {
      final phases = {
        TransferPhaseDto.awaitingDeposit: CrossChainPhase.awaitingDeposit,
        TransferPhaseDto.depositDetected: CrossChainPhase.depositDetected,
        TransferPhaseDto.processing: CrossChainPhase.processing,
        TransferPhaseDto.sending: CrossChainPhase.sending,
        TransferPhaseDto.completed: CrossChainPhase.completed,
        TransferPhaseDto.refunding: CrossChainPhase.refunding,
        TransferPhaseDto.refunded: CrossChainPhase.refunded,
        TransferPhaseDto.expired: CrossChainPhase.expired,
        TransferPhaseDto.needsAttention: CrossChainPhase.needsAttention,
        TransferPhaseDto.failed: CrossChainPhase.failed,
      };
      core.returns<List<CrossChainTransferDto>>(#sideshiftList, [
        for (final dto in phases.keys) transferDto(phase: dto),
      ]);
      final list = (await repository.list().run()).toNullable()!;
      expect(list.map((t) => t.phase), phases.values);
      expect(
        core.callsTo(#sideshiftList).single.arg<String>('walletId'),
        _walletId,
      );
    });

    test('a USDC transfer keeps its coin and network', () async {
      core.returns<CrossChainTransferDto?>(
        #sideshiftGet,
        transferDto(coin: StableCoinDto.usdc, network: StableNetworkDto.base),
      );
      final t = (await repository.get('t-1').run()).toNullable()!;
      expect(
        (t.coin, t.network),
        (CrossChainCoin.usdc, CrossChainNetwork.base),
      );
    });

    test('every network and coin maps both ways', () async {
      for (final network in CrossChainNetwork.values) {
        final dto = crossChainNetworkToDto(network);
        expect(dto.name, network.name);
        expect(crossChainNetworkFromDto(dto), network);
      }
      expect(
        StableNetworkDto.values,
        hasLength(CrossChainNetwork.values.length),
      );
      for (final coin in CrossChainCoin.values) {
        final dto = crossChainCoinToDto(coin);
        expect(dto.name, coin.name);
        expect(crossChainCoinFromDto(dto), coin);
      }
      expect(StableCoinDto.values, hasLength(CrossChainCoin.values.length));
    });

    test('a missing transfer is null', () async {
      core.returns<CrossChainTransferDto?>(#sideshiftGet, null);
      expect((await repository.get('x').run()).toNullable(), isNull);
    });

    test('receive, refund address and cancel go with the wallet id', () async {
      core.returns<CrossChainTransferDto>(
        #sideshiftReceiveCreate,
        transferDto(),
      );
      core.returns<CrossChainTransferDto>(
        #sideshiftSetRefundAddress,
        transferDto(),
      );
      core.returns<CrossChainTransferDto>(#sideshiftCancel, transferDto());

      await repository
          .createReceive(network: CrossChainNetwork.solana, refundAddress: 'r')
          .run();
      await repository
          .setRefundAddress(id: 't-1', address: 'a', memo: 'm')
          .run();
      await repository.cancel('t-1').run();

      final receive = core.callsTo(#sideshiftReceiveCreate).single;
      expect(receive.arg<String>('walletId'), _walletId);
      expect(receive.arg<StableCoinDto>('coin'), StableCoinDto.usdt);
      expect(receive.arg<StableNetworkDto>('network'), StableNetworkDto.solana);
      expect(receive.arg<String?>('refundAddress'), 'r');
      final refund = core.callsTo(#sideshiftSetRefundAddress).single;
      expect(refund.named, {
        'walletId': _walletId,
        'transferId': 't-1',
        'address': 'a',
        'memo': 'm',
      });
      expect(core.callsTo(#sideshiftCancel).single.named, {
        'walletId': _walletId,
        'transferId': 't-1',
      });
    });
  });

  group('the send', () {
    const request = CrossChainSendRequest(
      quoteId: 'q-1',
      network: CrossChainNetwork.tron,
      destination: ' $tronAddress',
      destinationMemo: '42',
      depositUnits: 10000000000,
      maxFeeSat: 90,
    );

    test('goes to the core exactly as confirmed', () async {
      core.returns<CrossChainSendResultDto>(
        #sideshiftSendExecute,
        CrossChainSendResultDto(
          transfer: transferDto(),
          txid: 'ab' * 32,
          outcomeUnknown: false,
        ),
      );
      final result = (await repository.executeSend(request).run())
          .toNullable()!;

      final call = core.callsTo(#sideshiftSendExecute).single;
      expect(call.arg<String>('walletId'), _walletId);
      expect(
        call.arg<CrossChainSendRequestDto>('request'),
        CrossChainSendRequestDto(
          quoteId: 'q-1',
          coin: StableCoinDto.usdt,
          network: StableNetworkDto.tron,
          destination: ' $tronAddress',
          destinationMemo: '42',
          depositUnits: BigInt.from(10000000000),
          maxFeeSat: BigInt.from(90),
        ),
      );
      expect(result.txid, 'ab' * 32);
      expect(result.outcomeUnknown, isFalse);
      expect(result.transfer.id, 't-1');
    });

    test('an unknown broadcast is a result, not a failure', () async {
      core.returns<CrossChainSendResultDto>(
        #sideshiftSendExecute,
        CrossChainSendResultDto(transfer: transferDto(), outcomeUnknown: true),
      );
      final result = (await repository.executeSend(request).run())
          .toNullable()!;
      expect(result.outcomeUnknown, isTrue);
    });

    test('waits for the other Liquid spends, and sends nothing when the wait '
        'runs out', () async {
      final coordinator = LiquidSpendCoordinator(
        acquireTimeout: const Duration(milliseconds: 20),
      );
      repository = CoreCrossChainRepository(
        core: Future.value(core),
        walletId: Future.value(_walletId),
        coordinator: coordinator,
      );
      final busy = Completer<void>();
      unawaited(coordinator.protect('other send', () => busy.future));

      final failure = await failureOf(repository.executeSend(request));
      expect(failure.code, CrossChainErrorCode.timeout);
      expect(core.count(#sideshiftSendExecute), 0);
      busy.complete();
    });

    test('a timeout without a code may have paid: outcome unknown', () async {
      core.fails(
        #sideshiftSendExecute,
        CoreErrorKind.timeout,
        message: 'request timed out',
      );
      expect(
        (await failureOf(repository.executeSend(request))).code,
        CrossChainErrorCode.outcomeUnknown,
      );
    });

    test('a Dart timeout may have paid: outcome unknown', () async {
      core.throws(#sideshiftSendExecute, TimeoutException('slow'));
      expect(
        (await failureOf(repository.executeSend(request))).code,
        CrossChainErrorCode.outcomeUnknown,
      );
    });
  });

  group('maps the errors of the core', () {
    Future<CrossChainFailure> quoteFailure(Object error) async {
      core.throws(#sideshiftSendQuote, error);
      return failureOf(
        repository.sendQuote(network: CrossChainNetwork.tron, amountUnits: 1),
      );
    }

    test('by the code at the start of the message', () async {
      final cases = {
        'sideshift region_blocked: 203.0.113.1':
            CrossChainErrorCode.regionBlocked,
        'sideshift outcome_unknown': CrossChainErrorCode.outcomeUnknown,
        'sideshift quote_expired: 59 s left': CrossChainErrorCode.quoteExpired,
        'sideshift not_configured': CrossChainErrorCode.notConfigured,
        'sideshift timeout: backend': CrossChainErrorCode.timeout,
        'sideshift something_new: x': CrossChainErrorCode.unexpected,
      };
      for (final MapEntry(key: message, value: code) in cases.entries) {
        final failure = await quoteFailure(
          CoreError(kind: CoreErrorKind.service, message: message),
        );
        expect(failure.code, code, reason: message);
        expect(failure.rawMessage, message, reason: message);
      }
    });

    test('by the kind when the message has no code', () async {
      final cases = {
        CoreErrorKind.session: CrossChainErrorCode.session,
        CoreErrorKind.network: CrossChainErrorCode.network,
        CoreErrorKind.timeout: CrossChainErrorCode.timeout,
        CoreErrorKind.submissionUnknown: CrossChainErrorCode.outcomeUnknown,
        CoreErrorKind.feeLimitExceeded: CrossChainErrorCode.feeLimitExceeded,
        CoreErrorKind.storage: CrossChainErrorCode.unexpected,
        CoreErrorKind.service: CrossChainErrorCode.unexpected,
      };
      for (final MapEntry(key: kind, value: code) in cases.entries) {
        final failure = await quoteFailure(coreError(kind, 'no code here'));
        expect(failure.code, code, reason: kind.name);
      }
    });

    test('a code the core sends with another kind still wins', () async {
      final failure = await quoteFailure(
        coreError(CoreErrorKind.network, 'sideshift rate_limited: 429'),
      );
      expect(failure.code, CrossChainErrorCode.rateLimited);
    });

    test('anything else is unexpected', () async {
      final failure = await quoteFailure(StateError('boom'));
      expect(failure.code, CrossChainErrorCode.unexpected);
    });

    test('a core that failed to open fails each call', () async {
      repository = CoreCrossChainRepository(
        core: Future.error(StateError('no core')),
        walletId: Future.value(_walletId),
      );
      final failure = await failureOf(repository.networks());
      expect(failure.code, CrossChainErrorCode.unexpected);
    });
  });
}
