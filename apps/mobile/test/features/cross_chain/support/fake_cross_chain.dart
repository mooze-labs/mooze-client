import 'dart:async';

import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_address_issue.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_quote.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/domain/repositories/cross_chain_repository.dart';

/// Public, well-known addresses for tests (token contracts).
const tronAddress = 'TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t';
const solanaAddress = 'Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB';
const liquidAddress =
    'lq1qqvxk052kf3qtkxmrakx50a9gc3smqad2ync54hzntjt980kfej9kkfe0247rp5h4yzmdftsahhw64uy8pzfe7cpg4fgykm7cv';

const tronInfo = CrossChainNetworkInfo(
  network: CrossChainNetwork.tron,
  displayName: 'TRON',
  tokenStandard: 'TRC-20',
);
const solanaInfo = CrossChainNetworkInfo(
  network: CrossChainNetwork.solana,
  displayName: 'Solana',
  tokenStandard: 'SPL',
);
const tonInfo = CrossChainNetworkInfo(
  network: CrossChainNetwork.ton,
  displayName: 'TON',
  tokenStandard: 'Jetton',
  needsMemo: true,
);
const usdcBaseInfo = CrossChainNetworkInfo(
  network: CrossChainNetwork.base,
  coin: CrossChainCoin.usdc,
  displayName: 'Base',
);
const usdcStellarInfo = CrossChainNetworkInfo(
  network: CrossChainNetwork.stellar,
  coin: CrossChainCoin.usdc,
  displayName: 'Stellar',
  needsMemo: true,
);

/// Public addresses for tests: an EVM token contract and a Stellar account.
const evmAddress = '0xdAC17F958D2ee523a2206206994597C13D831ec7';
const stellarAddress =
    'GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN';

/// A transfer with sensible defaults; override what the test needs.
CrossChainTransfer fakeTransfer({
  String id = '6f1c3a4e-1b2c-4d5e-8f90-123456789abc',
  CrossChainDirection direction = CrossChainDirection.send,
  CrossChainNetwork network = CrossChainNetwork.tron,
  CrossChainCoin coin = CrossChainCoin.usdt,
  CrossChainPhase phase = CrossChainPhase.awaitingDeposit,
  String status = 'waiting',
  bool fixedRate = true,
  DateTime? createdAt,
  DateTime? expiresAt,
  String? depositAddress = liquidAddress,
  String? depositMemo,
  String? depositMin = '20',
  String? depositMax = '60000',
  String? depositAmount = '100',
  String? settleAmount = '96.2',
  int? amountUnits = 10000000000,
  String counterpartyAddress = tronAddress,
  String? refundAddress = liquidAddress,
  String? fundingTxid,
  String? settleHash,
  String? issue,
  bool needsRefundAddress = false,
}) {
  final created = createdAt ?? DateTime.utc(2026, 12, 5, 2);
  return CrossChainTransfer(
    id: id,
    direction: direction,
    network: network,
    coin: coin,
    phase: phase,
    status: status,
    fixedRate: fixedRate,
    createdAt: created,
    updatedAt: created,
    expiresAt: expiresAt ?? created.add(const Duration(minutes: 15)),
    depositAddress: depositAddress,
    depositMemo: depositMemo,
    depositMin: depositMin,
    depositMax: depositMax,
    depositAmount: depositAmount,
    settleAmount: settleAmount,
    rate: '0.962',
    networkFee: '1.2',
    amountUnits: amountUnits,
    counterpartyAddress: counterpartyAddress,
    refundAddress: refundAddress,
    fundingTxid: fundingTxid,
    settleHash: settleHash,
    issue: issue,
    needsRefundAddress: needsRefundAddress,
    isTerminal: phase.isTerminal,
  );
}

/// [CrossChainRepository] that answers from fields and records calls.
/// Each answer is an `Either`; set the field to make a call fail.
class FakeCrossChainRepository implements CrossChainRepository {
  Either<CrossChainFailure, bool> permission = const Right(true);
  Either<CrossChainFailure, List<CrossChainNetworkInfo>> networkList =
      const Right([tronInfo, solanaInfo]);
  Either<CrossChainFailure, CrossChainPairLimits> limits = const Right(
    CrossChainPairLimits(min: '20', max: '60000', rate: '0.962'),
  );
  Either<CrossChainFailure, CrossChainQuote>? quote;
  Either<CrossChainFailure, CrossChainSendResult>? sendResult;
  Either<CrossChainFailure, CrossChainTransfer>? receiveResult;
  Either<CrossChainFailure, CrossChainTransfer>? refundResult;
  Either<CrossChainFailure, CrossChainTransfer>? cancelResult;
  List<CrossChainTransfer> stored = [];

  /// Completes [executeSend] only when the test completes it, to hold the
  /// call open.
  Completer<void>? holdSend;

  final List<String> calls = [];
  final List<CrossChainSendRequest> sendRequests = [];

  @override
  TaskEither<CrossChainFailure, bool> canCreateTransfers() =>
      _answer('canCreateTransfers', permission);

  @override
  TaskEither<CrossChainFailure, List<CrossChainNetworkInfo>> networks() =>
      _answer('networks', networkList);

  @override
  TaskEither<CrossChainFailure, CrossChainPairLimits> pairLimits({
    required CrossChainDirection direction,
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? amount,
  }) => _answer(
    'pairLimits:${direction.name}:${network.name}${_coin(coin)}',
    limits,
  );

  /// Suffix of a call for USDC; USDT calls keep their plain names.
  static String _coin(CrossChainCoin coin) =>
      coin == CrossChainCoin.usdt ? '' : ':${coin.name}';

  @override
  TaskEither<CrossChainFailure, CrossChainQuote> sendQuote({
    required CrossChainNetwork network,
    required int amountUnits,
    CrossChainCoin coin = CrossChainCoin.usdt,
  }) => _answer(
    'sendQuote:${network.name}:$amountUnits${_coin(coin)}',
    quote ??
        Right(
          CrossChainQuote(
            quoteId: 'q-1',
            network: network,
            coin: coin,
            depositUnits: amountUnits,
            settleAmount: '96.2',
            rate: '0.962',
            expiresAt: DateTime.now().add(const Duration(minutes: 15)),
            feeEstimateSat: 40,
          ),
        ),
  );

  @override
  TaskEither<CrossChainFailure, CrossChainSendResult> executeSend(
    CrossChainSendRequest request,
  ) {
    return TaskEither(() async {
      calls.add('executeSend');
      sendRequests.add(request);
      final hold = holdSend;
      if (hold != null) await hold.future;
      return sendResult ??
          Right(
            CrossChainSendResult(
              transfer: fakeTransfer(
                network: request.network,
                coin: request.coin,
              ),
              txid: 'ab' * 32,
            ),
          );
    });
  }

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer> createReceive({
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? refundAddress,
  }) => _answer(
    'createReceive:${network.name}${_coin(coin)}',
    receiveResult ??
        Right(
          fakeTransfer(
            direction: CrossChainDirection.receive,
            network: network,
            coin: coin,
            fixedRate: false,
            depositAddress: tronAddress,
            depositAmount: null,
            counterpartyAddress: liquidAddress,
            refundAddress: refundAddress,
            amountUnits: null,
          ),
        ),
  );

  @override
  TaskEither<CrossChainFailure, List<CrossChainTransfer>> list() =>
      _answer('list', Right(stored));

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer?> get(String id) =>
      _answer('get:$id', Right(stored.where((t) => t.id == id).firstOrNull));

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer> setRefundAddress({
    required String id,
    required String address,
    String? memo,
  }) => _answer(
    'setRefundAddress:$id',
    refundResult ?? Right(fakeTransfer(id: id, refundAddress: address)),
  );

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer> cancel(String id) =>
      _answer(
        'cancel:$id',
        cancelResult ??
            Right(
              fakeTransfer(
                id: id,
                phase: CrossChainPhase.expired,
                status: 'expired',
              ),
            ),
      );

  TaskEither<CrossChainFailure, T> _answer<T>(
    String call,
    Either<CrossChainFailure, T> answer,
  ) => TaskEither(() async {
    calls.add(call);
    return answer;
  });
}

/// [CrossChainAddressRules] with the format rules of the core, simplified
/// (no checksums).
class FakeCrossChainAddressRules implements CrossChainAddressRules {
  @override
  CrossChainAddressIssue? check(CrossChainNetwork network, String address) {
    if (address.isEmpty) return CrossChainAddressIssue.empty;
    if (address.contains(RegExp(r'\s'))) {
      return CrossChainAddressIssue.whitespace;
    }
    if (network == CrossChainNetwork.liquid) {
      return CrossChainAddressIssue.liquid;
    }
    final found = candidates(address);
    if (found.contains(network)) return null;
    return found.isEmpty
        ? CrossChainAddressIssue.malformed
        : CrossChainAddressIssue.otherNetwork;
  }

  @override
  List<CrossChainNetwork> candidates(String address) {
    if (RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(address)) {
      return const [
        CrossChainNetwork.ethereum,
        CrossChainNetwork.bsc,
        CrossChainNetwork.polygon,
        CrossChainNetwork.arbitrum,
        CrossChainNetwork.optimism,
        CrossChainNetwork.avalanche,
        CrossChainNetwork.base,
      ];
    }
    if (RegExp(r'^G[A-Z2-7]{55}$').hasMatch(address)) {
      return const [CrossChainNetwork.stellar];
    }
    if (RegExp(r'^T[1-9A-HJ-NP-Za-km-z]{33}$').hasMatch(address)) {
      return const [CrossChainNetwork.tron];
    }
    if (RegExp(r'^[1-9A-HJ-NP-Za-km-z]{32,44}$').hasMatch(address)) {
      return const [CrossChainNetwork.solana];
    }
    return const [];
  }

  @override
  int? parseUnits(String text) {
    final match = RegExp(r'^(\d+)(?:\.(\d+))?$').firstMatch(text);
    if (match == null) return null;
    final fraction = (match.group(2) ?? '').replaceFirst(RegExp(r'0+$'), '');
    if (fraction.length > 8) return null;
    return int.parse(match.group(1)!) * 100000000 +
        int.parse(fraction.padRight(8, '0'));
  }

  @override
  String formatUnits(int units) {
    final whole = units ~/ 100000000;
    final fraction = (units % 100000000).toString().padLeft(8, '0');
    final trimmed = fraction.replaceFirst(RegExp(r'0+$'), '');
    return trimmed.isEmpty ? '$whole' : '$whole.$trimmed';
  }
}

/// [CrossChainTracker] driven by the test.
class FakeCrossChainTracker implements CrossChainTracker {
  FakeCrossChainTracker([List<CrossChainTransfer> initial = const []])
    : _current = [...initial];

  final _controller = StreamController<List<CrossChainTransfer>>.broadcast();
  List<CrossChainTransfer> _current;
  int restores = 0;
  int refreshes = 0;

  @override
  Stream<List<CrossChainTransfer>> get transfers async* {
    yield _current;
    yield* _controller.stream;
  }

  @override
  List<CrossChainTransfer> get current => _current;

  /// Replaces the live view, as a refresh would.
  void emit(List<CrossChainTransfer> transfers) {
    _current = [...transfers];
    _controller.add(_current);
  }

  @override
  Future<void> restore() async => restores++;

  @override
  Future<void> refreshNow() async => refreshes++;

  @override
  void upsert(CrossChainTransfer transfer) {
    emit([transfer, ..._current.where((t) => t.id != transfer.id)]);
  }

  @override
  void dispose() => _controller.close();
}
