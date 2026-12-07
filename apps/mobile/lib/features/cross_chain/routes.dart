import 'presentation/widgets/entry/cross_chain_address_entry.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/themes/motion.dart';

import 'domain/entities/cross_chain_network.dart';
import 'presentation/screens/receive/cross_chain_receive_screen.dart';
import 'presentation/screens/send/cross_chain_send_result_screen.dart';
import 'presentation/screens/send/cross_chain_send_review_screen.dart';
import 'presentation/screens/send/cross_chain_send_scan_screen.dart';
import 'presentation/screens/send/cross_chain_send_screen.dart';
import 'presentation/screens/transfer/cross_chain_transfer_screen.dart';

/// Paths of the cross-chain USDT screens.
///
/// None of them is named in the route policy, so each one opens only after
/// the PIN (`RouteClass.authenticated`, the default of `route_policy.dart`).
/// No route takes a `Map` as `extra`: the send flow keeps its state in its
/// controller, and the transfer details read the transfer by its id.
abstract final class CrossChainPaths {
  /// Send USDT from the wallet on Liquid to another network.
  static const send = '/cross-chain/send';

  /// Camera step of the send flow. It pops with the text of the code.
  static const sendScan = '/cross-chain/send/scan';

  /// Review of the quote and the confirm slide.
  static const sendReview = '/cross-chain/send/review';

  /// Outcome of a confirmed send.
  static const sendResult = '/cross-chain/send/result';

  /// Receive USDT from another network into the wallet on Liquid.
  static const receive = '/cross-chain/receive';

  /// [receive] with the coin, and the network, already chosen. Unknown or
  /// absent values leave the choice to the user.
  static String receiveFor({
    required CrossChainCoin coin,
    CrossChainNetwork? network,
  }) => Uri(
    path: receive,
    queryParameters: {'coin': coin.name, 'network': ?network?.name},
  ).toString();

  /// Details of one transfer. The parameter is the Mooze id of the transfer,
  /// never the SideShift id.
  static const transfer = '/cross-chain/transfer/:id';

  /// The details path of the transfer [id].
  static String transferOf(String id) =>
      '/cross-chain/transfer/${Uri.encodeComponent(id)}';
}

/// Routes of the cross-chain screens, registered in `lib/routes.dart`.
///
/// The send front owns the send routes. The receive front adds
/// [CrossChainPaths.receive] and [CrossChainPaths.transfer] here.
final List<RouteBase> crossChainRoutes = [
  GoRoute(
    path: CrossChainPaths.send,
    // The wallet's send hands over an address of another network.
    builder: (context, state) => CrossChainSendScreen(
      entryAddress: switch (state.extra) {
        CrossChainSendEntry(:final address) => address,
        _ => null,
      },
    ),
  ),
  GoRoute(
    path: CrossChainPaths.sendScan,
    builder: (context, state) => const CrossChainSendScanScreen(),
  ),
  GoRoute(
    path: CrossChainPaths.sendReview,
    builder: (context, state) => const CrossChainSendReviewScreen(),
  ),
  GoRoute(
    path: CrossChainPaths.sendResult,
    // A fade, as the wallet's send opens its end: the scene starts once
    // the page is in place.
    pageBuilder: (context, state) {
      final duration = Motion.of(context, Motion.durationBase);
      return CustomTransitionPage<void>(
        key: state.pageKey,
        transitionDuration: duration,
        reverseTransitionDuration: duration,
        child: const CrossChainSendResultScreen(),
        transitionsBuilder: (context, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Motion.curveEnter,
            reverseCurve: Motion.curveExit,
          ),
          child: child,
        ),
      );
    },
  ),
  GoRoute(
    path: CrossChainPaths.receive,
    builder: (context, state) {
      final query = state.uri.queryParameters;
      return CrossChainReceiveScreen(
        initialCoin: CrossChainCoin.values.asNameMap()[query['coin']],
        initialNetwork: CrossChainNetwork.values.asNameMap()[query['network']],
      );
    },
  ),
  GoRoute(
    path: CrossChainPaths.transfer,
    builder: (context, state) =>
        CrossChainTransferScreen(transferId: state.pathParameters['id']!),
  ),
];
