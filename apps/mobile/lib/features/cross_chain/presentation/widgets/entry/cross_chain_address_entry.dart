import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/payment_request_provider.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_network.dart';
import '../../../routes.dart';

/// What the wallet's send hands to the send to another network: the
/// address the user pasted, typed or scanned there.
@immutable
class CrossChainSendEntry {
  const CrossChainSendEntry({required this.address});

  /// The address exactly as given, trimmed.
  final String address;
}

/// Longest text read as an address: anything longer is not one.
const _maxAddressLength = 128;

/// The offered routes on which [text] is a valid destination, or none.
///
/// None for a Bitcoin, Liquid or Lightning request (the wallet's send pays
/// it), for text that is no address of an offered network, and while the
/// networks are unknown: the check never loads them, it reads what the
/// wallet's screens already loaded.
List<CrossChainNetworkInfo> crossChainRoutesForAddress(
  WidgetRef ref,
  String text,
) {
  final address = text.trim();
  if (address.isEmpty || address.length > _maxAddressLength) return const [];
  if (parseSendInput(address) is ValidPaymentRequest) return const [];
  if (!ref.exists(crossChainNetworksProvider)) return const [];
  final routes = ref.read(crossChainNetworksProvider).valueOrNull;
  if (routes == null || routes.isEmpty) return const [];
  final rules = ref.read(crossChainAddressRulesProvider);
  final candidates = rules.candidates(address).toSet();
  if (candidates.isEmpty) return const [];
  return [
    for (final route in routes)
      if (candidates.contains(route.network) &&
          rules.check(route.network, address) == null)
        route,
  ];
}

/// Waits for the networks when the wallet's screens are loading them, so
/// [crossChainRoutesForAddress] then knows them. Starts no load, and a
/// failed load ends the wait: the check then finds none.
Future<void> crossChainNetworksSettled(WidgetRef ref) async {
  if (!ref.exists(crossChainNetworksProvider)) return;
  if (!ref.read(crossChainNetworksProvider).isLoading) return;
  try {
    await ref.read(crossChainNetworksProvider.future);
  } on Object {
    // No networks: the check finds none.
  }
}

/// Opens the send to another network for [text] when it is an address of
/// an offered network, and returns true. Otherwise returns false and does
/// nothing: the wallet's send reads it as usual.
///
/// With [replace], the send replaces the current screen, for example the
/// scanner.
bool openCrossChainSendFor(
  BuildContext context,
  WidgetRef ref,
  String text, {
  bool replace = false,
}) {
  if (crossChainRoutesForAddress(ref, text).isEmpty) return false;
  final entry = CrossChainSendEntry(address: text.trim());
  if (replace) {
    context.pushReplacement(CrossChainPaths.send, extra: entry);
  } else {
    context.push(CrossChainPaths.send, extra: entry);
  }
  return true;
}
