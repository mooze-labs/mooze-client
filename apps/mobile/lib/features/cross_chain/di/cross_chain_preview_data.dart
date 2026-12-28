import 'dart:async';

import 'package:fpdart/fpdart.dart';

import '../domain/entities/cross_chain_failure.dart';
import '../domain/entities/cross_chain_network.dart';
import '../domain/entities/cross_chain_quote.dart';
import '../domain/entities/cross_chain_transfer.dart';
import '../domain/entities/sideshift_swap.dart';
import '../domain/repositories/cross_chain_repository.dart';

// The fake data of the cross-chain preview (`cross_chain_preview.dart`) and
// of the demo of the developer screen (`cross_chain_dev_samples.dart`):
// canned routes, rates and limits, and transfers that live in memory.
// Nothing here reaches the core, the backend or the wallet.

const _unitsPerUsdt = 100000000;

/// The USDT the wallet holds in the preview and the demo, in base units:
/// 1,000 USDT, so the send form passes its balance check on any wallet.
const previewUsdtBalanceUnits = 1000 * _unitsPerUsdt;

/// The routes of the core, in its order.
const previewRoutes = [
  CrossChainNetworkInfo(
    network: CrossChainNetwork.tron,
    displayName: 'TRON',
    tokenStandard: 'TRC-20',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.solana,
    displayName: 'Solana',
    tokenStandard: 'SPL',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.ethereum,
    displayName: 'Ethereum',
    tokenStandard: 'ERC-20',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.bsc,
    displayName: 'BNB',
    tokenStandard: 'BEP-20',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.polygon,
    displayName: 'Polygon',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.arbitrum,
    displayName: 'Arbitrum',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.optimism,
    displayName: 'Optimism',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.avalanche,
    displayName: 'Avalanche',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.ton,
    displayName: 'TON',
    tokenStandard: 'Jetton',
    needsMemo: true,
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.base,
    coin: CrossChainCoin.usdc,
    displayName: 'Base',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.ethereum,
    coin: CrossChainCoin.usdc,
    displayName: 'Ethereum',
    tokenStandard: 'ERC-20',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.solana,
    coin: CrossChainCoin.usdc,
    displayName: 'Solana',
    tokenStandard: 'SPL',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.polygon,
    coin: CrossChainCoin.usdc,
    displayName: 'Polygon',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.arbitrum,
    coin: CrossChainCoin.usdc,
    displayName: 'Arbitrum',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.optimism,
    coin: CrossChainCoin.usdc,
    displayName: 'Optimism',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.avalanche,
    coin: CrossChainCoin.usdc,
    displayName: 'Avalanche',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.bsc,
    coin: CrossChainCoin.usdc,
    displayName: 'BNB',
    tokenStandard: 'BEP-20',
  ),
  CrossChainNetworkInfo(
    network: CrossChainNetwork.stellar,
    coin: CrossChainCoin.usdc,
    displayName: 'Stellar',
    needsMemo: true,
  ),
];

/// A deposit address no wallet accepts, so nothing can be sent to it by
/// mistake: it names the preview and is valid on no network.
String previewDepositAddress(CrossChainNetwork network) =>
    'PREVIEW-NAO-ENVIE-${network.name.toUpperCase()}';

/// The transfers of the preview, in memory, most recent first.
class PreviewCrossChainStore {
  final _changes = StreamController<List<CrossChainTransfer>>.broadcast();
  List<CrossChainTransfer> _transfers = const [];
  var _next = 0;

  List<CrossChainTransfer> get transfers => _transfers;
  Stream<List<CrossChainTransfer>> get changes => _changes.stream;

  String newId() => 'preview-${_next++}';

  void put(CrossChainTransfer transfer) {
    _transfers = [transfer, ..._transfers.where((t) => t.id != transfer.id)];
    if (!_changes.isClosed) _changes.add(_transfers);
  }

  CrossChainTransfer? get(String id) =>
      _transfers.where((t) => t.id == id).firstOrNull;

  void close() => _changes.close();
}

/// [CrossChainRepository] of the preview: canned rates and limits, and
/// transfers that only exist in [PreviewCrossChainStore].
class PreviewCrossChainRepository implements CrossChainRepository {
  PreviewCrossChainRepository(this._store);

  final PreviewCrossChainStore _store;

  static const _rate = '0.981';

  @override
  TaskEither<CrossChainFailure, bool> canCreateTransfers() =>
      TaskEither.right(true);

  @override
  TaskEither<CrossChainFailure, List<CrossChainNetworkInfo>> networks() =>
      TaskEither.right(previewRoutes);

  @override
  TaskEither<CrossChainFailure, CrossChainPairLimits> pairLimits({
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? amount,
  }) => TaskEither.right(
    const CrossChainPairLimits(min: '20', max: '60000', rate: _rate),
  );

  @override
  TaskEither<CrossChainFailure, CrossChainQuote> sendQuote({
    required CrossChainNetwork network,
    required int amountUnits,
    CrossChainCoin coin = CrossChainCoin.usdt,
  }) => TaskEither.right(
    CrossChainQuote(
      quoteId: _store.newId(),
      network: network,
      coin: coin,
      depositUnits: amountUnits,
      settleAmount: previewSettleAmount(amountUnits),
      rate: _rate,
      expiresAt: DateTime.now().add(const Duration(minutes: 15)),
      feeEstimateSat: 45,
    ),
  );

  @override
  TaskEither<CrossChainFailure, CrossChainSendResult> executeSend(
    CrossChainSendRequest request,
  ) => TaskEither(() async {
    // Feels like a send without signing anything.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final now = DateTime.now();
    final transfer = CrossChainTransfer(
      id: _store.newId(),
      network: request.network,
      coin: request.coin,
      phase: CrossChainPhase.awaitingDeposit,
      status: 'waiting',
      fixedRate: true,
      createdAt: now,
      updatedAt: now,
      expiresAt: now.add(const Duration(minutes: 15)),
      depositAddress: previewDepositAddress(CrossChainNetwork.liquid),
      depositAmount: _decimal(request.depositUnits),
      settleAmount: previewSettleAmount(request.depositUnits),
      rate: _rate,
      networkFee: '1.2',
      amountUnits: request.depositUnits,
      counterpartyAddress: request.destination,
      refundAddress: 'PREVIEW-LIQUID-REFUND',
      fundingTxid: 'PREVIEW-TX',
    );
    _store.put(transfer);
    return Right(CrossChainSendResult(transfer: transfer, txid: 'PREVIEW-TX'));
  });

  @override
  TaskEither<CrossChainFailure, List<CrossChainTransfer>> list() =>
      TaskEither.right(_store.transfers);

  @override
  TaskEither<CrossChainFailure, CrossChainTransfer?> get(String id) =>
      TaskEither.right(_store.get(id));
}

/// [CrossChainTracker] of the preview: it moves every unfinished transfer
/// one phase forward once it spent its time in the phase it is in, up to
/// "Concluído". A phase lasts [step].
class PreviewCrossChainTracker implements CrossChainTracker {
  PreviewCrossChainTracker(
    this._store, {
    this.step = const Duration(seconds: 8),
  }) {
    // Checks often enough for the shortest phase, at least every second.
    const second = Duration(seconds: 1);
    _timer = Timer.periodic(step < second ? step : second, (_) => _advance());
  }

  final PreviewCrossChainStore _store;
  late final Timer _timer;

  /// Time a transfer spends in each phase.
  final Duration step;

  static const _path = [
    (CrossChainPhase.awaitingDeposit, 'waiting'),
    (CrossChainPhase.depositDetected, 'pending'),
    (CrossChainPhase.processing, 'processing'),
    (CrossChainPhase.sending, 'settling'),
    (CrossChainPhase.completed, 'settled'),
  ];

  void _advance() {
    final now = DateTime.now();
    for (final t in _store.transfers) {
      final at = _path.indexWhere((p) => p.$1 == t.phase);
      if (at < 0 || at == _path.length - 1) continue;
      if (now.difference(t.updatedAt) < step) continue;
      final (phase, status) = _path[at + 1];
      final settled = phase == CrossChainPhase.completed;
      _store.put(
        _copy(
          t,
          phase: phase,
          status: status,
          settleHash: settled ? 'PREVIEW-SETTLE-TX' : t.settleHash,
        ),
      );
    }
  }

  @override
  Stream<List<CrossChainTransfer>> get transfers => _store.changes;

  @override
  List<CrossChainTransfer> get current => _store.transfers;

  @override
  Future<void> restore() async {}

  @override
  Future<void> refreshNow() async {}

  @override
  void upsert(CrossChainTransfer transfer) => _store.put(transfer);

  /// The preview has no swaps.
  @override
  Stream<List<SideshiftSwapTransfer>> get swaps => const Stream.empty();

  @override
  List<SideshiftSwapTransfer> get currentSwaps => const [];

  @override
  void upsertSwap(SideshiftSwapTransfer swap) {}

  @override
  void dispose() => _timer.cancel();
}

/// What arrives for [units] USDT at the preview rate (0.981), as a decimal
/// with 2 places. Integers only.
String previewSettleAmount(int units) {
  final cents = units * 981 ~/ 1000000000;
  return '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
}

String _decimal(int units) {
  final whole = units ~/ _unitsPerUsdt;
  final fraction = (units % _unitsPerUsdt).toString().padLeft(8, '0');
  final trimmed = fraction.replaceFirst(RegExp(r'0+$'), '');
  return trimmed.isEmpty ? '$whole' : '$whole.$trimmed';
}

CrossChainTransfer _copy(
  CrossChainTransfer t, {
  CrossChainPhase? phase,
  String? status,
  String? settleHash,
}) {
  final next = phase ?? t.phase;
  return CrossChainTransfer(
    id: t.id,
    network: t.network,
    coin: t.coin,
    phase: next,
    status: status ?? t.status,
    fixedRate: t.fixedRate,
    createdAt: t.createdAt,
    updatedAt: DateTime.now(),
    expiresAt: t.expiresAt,
    depositAddress: t.depositAddress,
    depositMemo: t.depositMemo,
    depositMin: t.depositMin,
    depositMax: t.depositMax,
    depositAmount: t.depositAmount,
    settleAmount: t.settleAmount,
    rate: t.rate,
    networkFee: t.networkFee,
    amountUnits: t.amountUnits,
    counterpartyAddress: t.counterpartyAddress,
    refundAddress: t.refundAddress,
    fundingTxid: t.fundingTxid,
    depositHash: t.depositHash,
    settleHash: settleHash ?? t.settleHash,
    issue: t.issue,
    isTerminal: next.isTerminal,
  );
}
