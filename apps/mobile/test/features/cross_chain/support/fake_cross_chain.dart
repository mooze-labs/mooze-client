import 'dart:async';

import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_address_issue.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_quote.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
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
}) {
  final created = createdAt ?? DateTime.utc(2026, 12, 5, 2);
  return CrossChainTransfer(
    id: id,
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
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? amount,
  }) => _answer('pairLimits:${network.name}${_coin(coin)}', limits);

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
  TaskEither<CrossChainFailure, List<CrossChainTransfer>> list() =>
      _answer('list', Right(stored));

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer?> get(String id) =>
      _answer('get:$id', Right(stored.where((t) => t.id == id).firstOrNull));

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

  final _swapController =
      StreamController<List<SideshiftSwapTransfer>>.broadcast();
  List<SideshiftSwapTransfer> _swaps = [];

  @override
  Stream<List<SideshiftSwapTransfer>> get swaps async* {
    yield _swaps;
    yield* _swapController.stream;
  }

  @override
  List<SideshiftSwapTransfer> get currentSwaps => _swaps;

  /// Replaces the live view of the swaps, as a refresh would.
  void emitSwaps(List<SideshiftSwapTransfer> swaps) {
    _swaps = [...swaps];
    _swapController.add(_swaps);
  }

  @override
  void upsertSwap(SideshiftSwapTransfer swap) {
    emitSwaps([swap, ..._swaps.where((s) => s.id != swap.id)]);
  }

  @override
  void dispose() {
    _controller.close();
    _swapController.close();
  }
}

/// [SideshiftSwapRepository] whose answers the test sets. It records every
/// call.
class FakeSideshiftSwapRepository implements SideshiftSwapRepository {
  FakeSideshiftSwapRepository({
    this.canSwapResult = const Right(true),
    this.limitsResult,
    this.maxResult = const Right(0),
    this.quoteResult,
    this.executeResult,
  });

  Either<CrossChainFailure, bool> canSwapResult;

  /// Null: 0.00006206 BTC to 1.24 BTC, or 5 to 60 000 of USDt or DePix.
  Either<CrossChainFailure, SideshiftSwapLimits>? limitsResult;
  Either<CrossChainFailure, int> maxResult;

  /// When set, Max answers once it completes.
  Completer<void>? maxHold;

  /// Null: [sideshiftSwapQuote] of the asked pair and amount.
  Either<CrossChainFailure, SideshiftSwapQuote>? quoteResult;

  /// Null: [sideshiftSwapResult] of the order.
  Either<CrossChainFailure, SideshiftSwapResult>? executeResult;

  final calls = <String>[];
  final orders = <SideshiftSwapOrder>[];

  @override
  TaskEither<CrossChainFailure, bool> canSwap() {
    calls.add('canSwap');
    return TaskEither.fromEither(canSwapResult);
  }

  @override
  TaskEither<CrossChainFailure, SideshiftSwapLimits> limits(
    SideshiftSwapPair pair,
  ) {
    calls.add('limits ${pair.from.name}->${pair.to.name}');
    return TaskEither.fromEither(
      limitsResult ??
          Right(
            pair.depositsBitcoin
                ? const SideshiftSwapLimits(
                    minUnits: 6206,
                    maxUnits: 124000000,
                    rate: '47410.1',
                  )
                : const SideshiftSwapLimits(
                    minUnits: 500000000,
                    maxUnits: 6000000000000,
                    rate: '0.0000203',
                  ),
          ),
    );
  }

  @override
  TaskEither<CrossChainFailure, int> maxDeposit(SideshiftSwapPair pair) {
    calls.add('max ${pair.from.name}->${pair.to.name}');
    final hold = maxHold;
    if (hold == null) return TaskEither.fromEither(maxResult);
    return TaskEither(() async {
      await hold.future;
      return maxResult;
    });
  }

  @override
  TaskEither<CrossChainFailure, SideshiftSwapQuote> quote(
    SideshiftSwapPair pair,
    int depositUnits,
  ) {
    calls.add('quote ${pair.from.name}->${pair.to.name} $depositUnits');
    return TaskEither.fromEither(
      quoteResult ?? Right(sideshiftSwapQuote(pair, depositUnits)),
    );
  }

  @override
  TaskEither<CrossChainFailure, SideshiftSwapResult> execute(
    SideshiftSwapOrder order,
  ) {
    calls.add('execute ${order.quote.quoteId}');
    orders.add(order);
    return TaskEither.fromEither(
      executeResult ?? Right(sideshiftSwapResult(order.quote)),
    );
  }
}

/// A quote of [pair] for [depositUnits]: 1 BTC is 95 120 USDt or 500 000
/// DePix; a Bitcoin deposit costs 1 410 sats at 10 sat/vB, a Liquid one 46
/// sats of L-BTC. Expires 15 minutes after [now].
SideshiftSwapQuote sideshiftSwapQuote(
  SideshiftSwapPair pair,
  int depositUnits, {
  DateTime? now,
  int? assetFeeUnits,
}) {
  const btcPrice = {Asset.usdt: 95120, Asset.depix: 500000};
  final settle = pair.depositsBitcoin
      ? depositUnits * btcPrice[pair.to]!
      : depositUnits ~/ btcPrice[pair.from]!;
  return SideshiftSwapQuote(
    quoteId: 'q-${pair.from.name}-${pair.to.name}-$depositUnits',
    pair: pair,
    depositUnits: depositUnits,
    settleUnits: settle,
    rate: pair.depositsBitcoin
        ? '${btcPrice[pair.to]}'
        : '${1 / btcPrice[pair.from]!}',
    expiresAt: (now ?? DateTime.now()).add(const Duration(minutes: 15)),
    networkFeeSat: assetFeeUnits != null
        ? 0
        : (pair.depositsBitcoin ? 1410 : 46),
    assetFeeUnits: assetFeeUnits,
    feeRateSatPerVByte: pair.depositsBitcoin ? 10 : null,
  );
}

/// A swap of [pair], waiting for its deposit. It expires 15 minutes after
/// [createdAt] and was last updated then, unless the test says otherwise.
SideshiftSwapTransfer sideshiftSwapTransfer({
  String id = '6f1c3a4e-1b2c-4d5e-8f90-123456789abc',
  SideshiftSwapPair? pair,
  CrossChainPhase phase = CrossChainPhase.awaitingDeposit,
  DateTime? createdAt,
  DateTime? updatedAt,
  DateTime? expiresAt,
  int? depositUnits = 100000,
  String settleAmount = '95.12',
  String? fundingTxid = 'tx-deposit',
  String? depositHash,
  String? settleHash,
  String? issue,
}) {
  final at = createdAt ?? DateTime.utc(2026, 12, 28, 12);
  final swap = pair ?? SideshiftSwapPair.of(Asset.btc, Asset.usdt)!;
  return SideshiftSwapTransfer(
    id: id,
    pair: swap,
    phase: phase,
    status: switch (phase) {
      CrossChainPhase.completed => 'settled',
      CrossChainPhase.depositDetected => 'pending',
      CrossChainPhase.processing => 'processing',
      CrossChainPhase.sending => 'settling',
      CrossChainPhase.refunded => 'refunded',
      CrossChainPhase.refunding => 'refunding',
      CrossChainPhase.expired => 'expired',
      _ => 'waiting',
    },
    createdAt: at,
    updatedAt: updatedAt ?? at,
    expiresAt: expiresAt ?? at.add(const Duration(minutes: 15)),
    depositAddress: swap.depositsBitcoin
        ? 'bc1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3qccfmv3'
        : 'lq1qqvp9g33gw9y05xava3dvcpq8pnkv82yj3tdnzp547eyp9yrztz2lkyxrhscd55ev4p7lj2n72jtkn5u4xnj4v577c42jhf3ww',
    depositAmount: '0.001',
    settleAmount: settleAmount,
    depositUnits: depositUnits,
    settleAddress: swap.depositsBitcoin
        ? 'lq1qqvp9g33gw9y05xava3dvcpq8pnkv82yj3tdnzp547eyp9yrztz2lkyxrhscd55ev4p7lj2n72jtkn5u4xnj4v577c42jhf3ww'
        : 'bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4',
    refundAddress: swap.depositsBitcoin
        ? 'bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4'
        : 'lq1qqvp9g33gw9y05xava3dvcpq8pnkv82yj3tdnzp547eyp9yrztz2lkyxrhscd55ev4p7lj2n72jtkn5u4xnj4v577c42jhf3ww',
    fundingTxid: fundingTxid,
    depositHash: depositHash,
    settleHash: settleHash,
    issue: issue,
    isTerminal: phase.isTerminal,
  );
}

/// What a confirmed [quote] gives: a swap waiting for SideShift to see its
/// deposit.
SideshiftSwapResult sideshiftSwapResult(SideshiftSwapQuote quote) =>
    SideshiftSwapResult(
      transfer: sideshiftSwapTransfer(
        pair: quote.pair,
        depositUnits: quote.depositUnits,
      ),
      txid: 'tx-deposit',
      outcomeUnknown: false,
      networkFeeSat: quote.networkFeeSat,
      assetFeeUnits: quote.assetFeeUnits,
    );
