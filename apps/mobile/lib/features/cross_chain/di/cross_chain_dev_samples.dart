import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;

import '../domain/entities/cross_chain_network.dart';
import '../domain/entities/cross_chain_transfer.dart';
import 'cross_chain_preview_data.dart';

/// Debug and profile builds only: the developer screen adds example
/// cross-chain transfers, so the transaction lists and the details show
/// every network, coin and phase without moving money.
///
/// The examples live in memory until the app restarts or the wallet is
/// deleted. They never reach the core, the backend or SideShift, and their
/// addresses are valid on no network.
const bool crossChainDevSamplesEnabled = !kReleaseMode;

const _idPrefix = 'dev-sample-';

/// True for the id of an example of the developer screen.
bool isCrossChainDevSample(String id) =>
    crossChainDevSamplesEnabled && id.startsWith(_idPrefix);

/// The examples of the developer screen, most recent first.
final crossChainDevSamplesProvider =
    NotifierProvider<CrossChainDevSamples, List<CrossChainTransfer>>(
      CrossChainDevSamples.new,
    );

/// On while the demo of the developer screen runs: the cross-chain screens
/// then work on the fake data of the preview ([PreviewCrossChainRepository]
/// and [PreviewCrossChainTracker]) on any network, with 1,000 USDT, so the
/// whole send and receive can be walked, animations included, without the
/// backend. Nothing leaves the phone and the wallet is never touched. Off
/// at every start; the app shows the "PRÉVIA" ribbon while it is on.
final crossChainDemoProvider = StateProvider<bool>((ref) => false);

/// True while the demo of the developer screen runs. Always false in a
/// release build, where it watches nothing.
bool crossChainDemoOn(Ref<Object?> ref) =>
    crossChainDevSamplesEnabled && ref.watch(crossChainDemoProvider);

/// The transfers made in the demo. They stay when the demo is turned off and
/// on again, and go with the wallet.
final crossChainDemoStoreProvider = Provider<PreviewCrossChainStore>((ref) {
  final store = PreviewCrossChainStore();
  ref.onDispose(store.close);
  return store;
});

/// [samples] with the [tracked] transfers, most recent first.
List<CrossChainTransfer> withCrossChainDevSamples(
  List<CrossChainTransfer> samples,
  List<CrossChainTransfer> tracked,
) {
  if (samples.isEmpty) return tracked;
  return [...samples, ...tracked]
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
}

/// Adds, changes and removes the examples of the developer screen.
class CrossChainDevSamples extends Notifier<List<CrossChainTransfer>> {
  var _batch = 0;

  @override
  List<CrossChainTransfer> build() => const [];

  /// Adds one send per row of [crossChainDevSendSamples].
  void addSends() => _add(crossChainDevSendSamples);

  /// Adds one receive per row of [crossChainDevReceiveSamples].
  void addReceives() => _add(crossChainDevReceiveSamples);

  /// Removes every example.
  void clear() => state = const [];

  /// Expires the example [id], as SideShift does with a cancelled
  /// receive. Null when there is no such example.
  CrossChainTransfer? cancel(String id) => _change(
    id,
    (t, now) => _sampleWith(
      t,
      now: now,
      phase: CrossChainPhase.expired,
      status: 'expired',
    ),
  );

  /// Starts the refund of the example [id] to [address]. Null when there is
  /// no such example.
  CrossChainTransfer? setRefundAddress(String id, String address) => _change(
    id,
    (t, now) => _sampleWith(
      t,
      now: now,
      phase: CrossChainPhase.refunding,
      status: 'refunding',
      refundAddress: address,
      needsRefundAddress: false,
    ),
  );

  void _add(
    List<CrossChainTransfer> Function(DateTime now, String Function() id) make,
  ) {
    final batch = _batch++;
    var next = 0;
    final now = ref.read(clockProvider).now();
    final added = make(now, () => '$_idPrefix$batch-${next++}');
    state = withCrossChainDevSamples(added, state);
  }

  CrossChainTransfer? _change(
    String id,
    CrossChainTransfer Function(CrossChainTransfer, DateTime now) change,
  ) {
    final current = state.where((t) => t.id == id).firstOrNull;
    if (current == null) return null;
    final changed = change(current, ref.read(clockProvider).now());
    state = [
      for (final t in state)
        if (t.id == id) changed else t,
    ];
    return changed;
  }
}

const _unitsPerUsdt = 100000000;

String _fake(String what, CrossChainNetwork network) =>
    'EXEMPLO-$what-${network.name.toUpperCase()}';

/// Sends of USDT-Liquid to USDT and USDC on other networks, one per phase
/// the lists show, created before [now].
@visibleForTesting
List<CrossChainTransfer> crossChainDevSendSamples(
  DateTime now,
  String Function() id,
) {
  CrossChainTransfer send({
    required CrossChainNetwork network,
    required CrossChainCoin coin,
    required CrossChainPhase phase,
    required String status,
    required Duration ago,
    required int paidUsdt,
    required String settle,
    String? issue,
    bool funded = true,
    bool settled = false,
  }) {
    final createdAt = now.subtract(ago);
    return CrossChainTransfer(
      id: id(),
      direction: CrossChainDirection.send,
      network: network,
      coin: coin,
      phase: phase,
      status: status,
      fixedRate: true,
      createdAt: createdAt,
      updatedAt: createdAt.add(const Duration(minutes: 2)),
      expiresAt: createdAt.add(const Duration(minutes: 15)),
      depositAddress: _fake('NAO-ENVIE', CrossChainNetwork.liquid),
      depositAmount: '$paidUsdt',
      settleAmount: settle,
      rate: '0.981',
      networkFee: '1.2',
      amountUnits: paidUsdt * _unitsPerUsdt,
      counterpartyAddress: _fake('DESTINO', network),
      refundAddress: _fake('REEMBOLSO', CrossChainNetwork.liquid),
      fundingTxid: funded ? _fake('TX-ENVIO', CrossChainNetwork.liquid) : null,
      settleHash: settled ? _fake('TX-FINAL', network) : null,
      issue: issue,
      isTerminal: phase.isTerminal,
    );
  }

  return [
    send(
      network: CrossChainNetwork.solana,
      coin: CrossChainCoin.usdt,
      phase: CrossChainPhase.processing,
      status: 'processing',
      ago: const Duration(minutes: 3),
      paidUsdt: 40,
      settle: '39.24',
    ),
    send(
      network: CrossChainNetwork.base,
      coin: CrossChainCoin.usdc,
      phase: CrossChainPhase.sending,
      status: 'settling',
      ago: const Duration(minutes: 7),
      paidUsdt: 100,
      settle: '98.10',
    ),
    send(
      network: CrossChainNetwork.polygon,
      coin: CrossChainCoin.usdt,
      phase: CrossChainPhase.needsAttention,
      status: 'review',
      ago: const Duration(minutes: 40),
      paidUsdt: 60,
      settle: '58.86',
      issue: 'review',
    ),
    send(
      network: CrossChainNetwork.tron,
      coin: CrossChainCoin.usdt,
      phase: CrossChainPhase.completed,
      status: 'settled',
      ago: const Duration(hours: 2),
      paidUsdt: 250,
      settle: '245.25',
      settled: true,
    ),
    send(
      network: CrossChainNetwork.ethereum,
      coin: CrossChainCoin.usdc,
      phase: CrossChainPhase.refunded,
      status: 'refunded',
      ago: const Duration(days: 1, hours: 4),
      paidUsdt: 500,
      settle: '490.50',
      settled: true,
    ),
    send(
      network: CrossChainNetwork.stellar,
      coin: CrossChainCoin.usdc,
      phase: CrossChainPhase.failed,
      status: 'failed',
      ago: const Duration(days: 2),
      paidUsdt: 20,
      settle: '19.62',
      funded: false,
    ),
    send(
      network: CrossChainNetwork.ton,
      coin: CrossChainCoin.usdt,
      phase: CrossChainPhase.completed,
      status: 'settled',
      ago: const Duration(days: 3),
      paidUsdt: 75,
      settle: '73.57',
      settled: true,
    ),
  ];
}

/// Receives of USDT and USDC from other networks into USDT-Liquid, one per
/// phase the lists show, created before [now].
@visibleForTesting
List<CrossChainTransfer> crossChainDevReceiveSamples(
  DateTime now,
  String Function() id,
) {
  CrossChainTransfer receive({
    required CrossChainNetwork network,
    required CrossChainCoin coin,
    required CrossChainPhase phase,
    required String status,
    required Duration ago,
    String? deposited,
    String? estimate,
    int? settledUsdt,
    String? memo,
    String? refundAddress,
    String? issue,
    bool needsRefundAddress = false,
  }) {
    final createdAt = now.subtract(ago);
    return CrossChainTransfer(
      id: id(),
      direction: CrossChainDirection.receive,
      network: network,
      coin: coin,
      phase: phase,
      status: status,
      fixedRate: false,
      createdAt: createdAt,
      updatedAt: createdAt.add(const Duration(minutes: 2)),
      expiresAt: createdAt.add(const Duration(days: 7)),
      depositAddress: _fake('NAO-ENVIE', network),
      depositMemo: memo,
      depositMin: '3',
      depositMax: '30000',
      depositAmount: deposited,
      settleAmount: estimate,
      rate: '0.981',
      networkFee: deposited == null ? null : '0.8',
      amountUnits: settledUsdt == null ? null : settledUsdt * _unitsPerUsdt,
      counterpartyAddress: _fake('CARTEIRA', CrossChainNetwork.liquid),
      refundAddress: refundAddress,
      depositHash: deposited == null ? null : _fake('TX-DEPOSITO', network),
      settleHash: settledUsdt == null ? null : _fake('TX-FINAL', network),
      issue: issue,
      needsRefundAddress: needsRefundAddress,
      isTerminal: phase.isTerminal,
    );
  }

  return [
    receive(
      network: CrossChainNetwork.tron,
      coin: CrossChainCoin.usdt,
      phase: CrossChainPhase.awaitingDeposit,
      status: 'waiting',
      ago: const Duration(minutes: 1),
    ),
    receive(
      network: CrossChainNetwork.solana,
      coin: CrossChainCoin.usdc,
      phase: CrossChainPhase.depositDetected,
      status: 'pending',
      ago: const Duration(minutes: 5),
      deposited: '80',
      estimate: '78.48',
    ),
    receive(
      network: CrossChainNetwork.arbitrum,
      coin: CrossChainCoin.usdc,
      phase: CrossChainPhase.sending,
      status: 'settling',
      ago: const Duration(minutes: 9),
      deposited: '150',
      estimate: '147.15',
    ),
    receive(
      network: CrossChainNetwork.stellar,
      coin: CrossChainCoin.usdc,
      phase: CrossChainPhase.awaitingDeposit,
      status: 'waiting',
      ago: const Duration(minutes: 20),
      memo: '4815162342',
    ),
    receive(
      network: CrossChainNetwork.bsc,
      coin: CrossChainCoin.usdt,
      phase: CrossChainPhase.needsAttention,
      status: 'refund',
      ago: const Duration(minutes: 50),
      deposited: '2',
      issue: 'under min',
      needsRefundAddress: true,
    ),
    receive(
      network: CrossChainNetwork.optimism,
      coin: CrossChainCoin.usdc,
      phase: CrossChainPhase.refunding,
      status: 'refunding',
      ago: const Duration(hours: 3),
      deposited: '45000',
      issue: 'over max',
      refundAddress: _fake('REEMBOLSO', CrossChainNetwork.optimism),
    ),
    receive(
      network: CrossChainNetwork.ethereum,
      coin: CrossChainCoin.usdt,
      phase: CrossChainPhase.completed,
      status: 'settled',
      ago: const Duration(days: 1, hours: 3),
      deposited: '1000',
      estimate: '981',
      settledUsdt: 981,
    ),
    receive(
      network: CrossChainNetwork.polygon,
      coin: CrossChainCoin.usdc,
      phase: CrossChainPhase.expired,
      status: 'expired',
      ago: const Duration(days: 2),
    ),
  ];
}

/// [t] with what an action of the details screen changes, at [now].
CrossChainTransfer _sampleWith(
  CrossChainTransfer t, {
  required DateTime now,
  required CrossChainPhase phase,
  required String status,
  String? refundAddress,
  bool? needsRefundAddress,
}) => CrossChainTransfer(
  id: t.id,
  direction: t.direction,
  network: t.network,
  coin: t.coin,
  phase: phase,
  status: status,
  fixedRate: t.fixedRate,
  createdAt: t.createdAt,
  updatedAt: now,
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
  refundAddress: refundAddress ?? t.refundAddress,
  fundingTxid: t.fundingTxid,
  depositHash: t.depositHash,
  settleHash: t.settleHash,
  issue: t.issue,
  needsRefundAddress: needsRefundAddress ?? t.needsRefundAddress,
  isTerminal: phase.isTerminal,
);
