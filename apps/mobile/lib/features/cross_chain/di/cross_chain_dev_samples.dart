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
/// whole send can be walked, animations included, without the backend. Nothing leaves the phone and the wallet is never touched. Off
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

/// Adds and removes the examples of the developer screen.
class CrossChainDevSamples extends Notifier<List<CrossChainTransfer>> {
  var _batch = 0;

  @override
  List<CrossChainTransfer> build() => const [];

  /// Adds one send per row of [crossChainDevSendSamples].
  void addSends() => _add(crossChainDevSendSamples);

  /// Removes every example.
  void clear() => state = const [];

  void _add(
    List<CrossChainTransfer> Function(DateTime now, String Function() id) make,
  ) {
    final batch = _batch++;
    var next = 0;
    final now = ref.read(clockProvider).now();
    final added = make(now, () => '$_idPrefix$batch-${next++}');
    state = withCrossChainDevSamples(added, state);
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
      coin: CrossChainCoin.usdc,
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
      network: CrossChainNetwork.arbitrum,
      coin: CrossChainCoin.usdc,
      phase: CrossChainPhase.failed,
      status: 'failed',
      ago: const Duration(days: 2),
      paidUsdt: 20,
      settle: '19.62',
      funded: false,
    ),
    send(
      network: CrossChainNetwork.avalanche,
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
