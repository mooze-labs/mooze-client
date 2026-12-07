import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart' show Left, Right;
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_address_issue.dart';
import '../../../domain/entities/cross_chain_failure.dart';
import '../../../domain/entities/cross_chain_network.dart';
import '../../../domain/entities/cross_chain_transfer.dart';

const _tag = 'CrossChainReceive';

/// The receive screen: the coin and the network chosen, the refund address
/// check, and the transfer created for this visit.
class CrossChainReceiveState {
  const CrossChainReceiveState({
    this.coin,
    this.network,
    this.refundIssue,
    this.generating = false,
    this.failure,
    this.transfer,
  });

  /// The coin the sender pays on the other network. It arrives in the
  /// wallet as USDT-Liquid either way. Null until the user picks one.
  final CrossChainCoin? coin;

  /// The network the coin comes from, one of the routes of [coin]. Null
  /// until the user picks one.
  final CrossChainNetwork? network;

  /// Why the refund address cannot be used, until it changes.
  final CrossChainAddressIssue? refundIssue;

  /// A deposit address is being created.
  final bool generating;

  /// Why the last try created no deposit address.
  final CrossChainFailure? failure;

  /// The transfer created on this screen, with its deposit address. Null
  /// until the user asks for one.
  final CrossChainTransfer? transfer;
}

/// Creates the deposit address of a receive from another network.
///
/// Every request creates a new transfer on SideShift: a deposit address is
/// never reused, because SideShift may give it to another shift later.
class CrossChainReceiveController
    extends AutoDisposeNotifier<CrossChainReceiveState> {
  @override
  CrossChainReceiveState build() => const CrossChainReceiveState();

  /// The coin and network the screen opened with, such as a network the
  /// user picked on the wallet's receive screen. The form still checks the
  /// pair against the offered routes.
  void preselect({required CrossChainCoin coin, CrossChainNetwork? network}) {
    if (state.generating || state.transfer != null) return;
    state = CrossChainReceiveState(coin: coin, network: network);
  }

  /// Picks the coin. A network of the other coin is no route of this one,
  /// so it goes.
  void selectCoin(CrossChainCoin coin) {
    if (state.generating || state.transfer != null) return;
    if (coin == state.coin) return;
    state = CrossChainReceiveState(coin: coin);
  }

  /// Picks the route [info]: its network and its coin.
  void selectNetwork(CrossChainNetworkInfo info) {
    if (state.generating || state.transfer != null) return;
    state = CrossChainReceiveState(coin: info.coin, network: info.network);
  }

  /// Forgets the issue of the refund address once the user edits it.
  void refundAddressChanged() {
    if (state.refundIssue == null && state.failure == null) return;
    state = CrossChainReceiveState(
      coin: state.coin,
      network: state.network,
      generating: state.generating,
      transfer: state.transfer,
    );
  }

  /// Creates the transfer and its deposit address. [refundAddress] is
  /// optional; when given, it must be valid on the chosen network.
  Future<void> generate({required String refundAddress}) async {
    final coin = state.coin;
    final network = state.network;
    if (coin == null || network == null) return;
    if (state.generating || state.transfer != null) return;
    final refund = refundAddress.isEmpty ? null : refundAddress;
    if (refund != null) {
      final issue = ref
          .read(crossChainAddressRulesProvider)
          .check(network, refund);
      if (issue != null) {
        state = CrossChainReceiveState(
          coin: coin,
          network: network,
          refundIssue: issue,
        );
        return;
      }
    }

    final analytics = ref.read(analyticsProvider);
    // The network and the coin are categories; the addresses and ids never
    // leave the app.
    AnalyticsEvent event(String name) =>
        AnalyticsEvent(name, {'network': network.name, 'coin': coin.name});
    analytics.track(event('cross_chain_receive_started'));
    state = CrossChainReceiveState(
      coin: coin,
      network: network,
      generating: true,
    );
    // The new transfer still reaches the tracker when the screen goes first.
    final link = ref.keepAlive();
    try {
      final result = await ref
          .read(crossChainRepositoryProvider)
          .createReceive(network: network, coin: coin, refundAddress: refund)
          .run();
      switch (result) {
        case Left(value: final failure):
          AppLoggerService().warning(
            _tag,
            'No deposit address was created (${failure.code.name})',
          );
          analytics.track(event('cross_chain_receive_failed'));
          state = CrossChainReceiveState(
            coin: coin,
            network: network,
            failure: failure,
          );
        case Right(value: final transfer):
          analytics.track(event('cross_chain_receive_created'));
          state = CrossChainReceiveState(
            coin: coin,
            network: network,
            transfer: transfer,
          );
          await _follow(transfer);
      }
    } finally {
      link.close();
    }
  }

  /// Back to the form, for a new deposit address on the same route.
  void startOver() {
    if (state.generating) return;
    state = CrossChainReceiveState(coin: state.coin, network: state.network);
  }

  /// Hands the new transfer to the tracker, which polls it from now on.
  Future<void> _follow(CrossChainTransfer transfer) async {
    try {
      final tracker = await ref.read(crossChainTrackerProvider.future);
      tracker.upsert(transfer);
    } catch (e) {
      // The next restore of the tracker reads it from the store.
      AppLoggerService().warning(
        _tag,
        'The tracker could not follow the new transfer (${e.runtimeType})',
      );
    }
  }
}

final crossChainReceiveControllerProvider =
    NotifierProvider.autoDispose<
      CrossChainReceiveController,
      CrossChainReceiveState
    >(CrossChainReceiveController.new);
