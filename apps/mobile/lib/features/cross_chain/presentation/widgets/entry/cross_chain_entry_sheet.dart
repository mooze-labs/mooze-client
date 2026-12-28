import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../../domain/entities/cross_chain_network.dart';

/// Path of the Liquid send form, unchanged by the cross-chain feature.
const liquidSendPath = '/send-asset';

/// Runs the Send action of the wallet: the send screen, always. A send to
/// another network starts from its card on that screen, under the asset
/// when it is USDT, so the action opens no choice first.
///
/// [networks] is kept for the callers; the choice it used to drive moved
/// into the send screen.
Future<void> openSendEntry(
  BuildContext context,
  List<CrossChainNetworkInfo> networks,
) async {
  await context.push(liquidSendPath);
}
