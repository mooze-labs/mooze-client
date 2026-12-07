import 'package:mooze_core_bridge/mooze_core_bridge.dart' as bridge;

import '../domain/entities/cross_chain_address_issue.dart';
import '../domain/entities/cross_chain_network.dart';
import '../domain/repositories/cross_chain_repository.dart';
import 'mappers/core_cross_chain_mapper.dart';

/// The synchronous SideShift rules of mooze-core, as free functions of the
/// native library.
///
/// Like `CoreSyncHelpers`, this class only forwards to the bridge, so a
/// test can replace the native calls with a subclass. The native library
/// must be initialized first: the app opens it when `moozeCoreProvider`
/// opens the core during boot, before any cross-chain screen.
class SideshiftSyncBridge {
  const SideshiftSyncBridge();

  bridge.AddressIssueDto? checkAddress(
    bridge.StableNetworkDto network,
    String address,
  ) => bridge.sideshiftCheckAddress(network: network, address: address);

  List<bridge.StableNetworkDto> candidateNetworks(String address) =>
      bridge.sideshiftCandidateNetworks(address: address);

  BigInt? parseUnits(String text) => bridge.sideshiftParseUnits(text: text);

  String formatUnits(BigInt units) => bridge.sideshiftFormatUnits(units: units);
}

/// [CrossChainAddressRules] of mooze-core.
///
/// The address goes to the core exactly as given: a space or a line break
/// is an issue the user sees, never trimmed here.
class CoreCrossChainAddressRules implements CrossChainAddressRules {
  const CoreCrossChainAddressRules([
    this._bridge = const SideshiftSyncBridge(),
  ]);

  final SideshiftSyncBridge _bridge;

  @override
  CrossChainAddressIssue? check(CrossChainNetwork network, String address) {
    final issue = _bridge.checkAddress(
      crossChainNetworkToDto(network),
      address,
    );
    return issue == null ? null : crossChainAddressIssueFromDto(issue);
  }

  @override
  List<CrossChainNetwork> candidates(String address) => _bridge
      .candidateNetworks(address)
      .map(crossChainNetworkFromDto)
      .toList(growable: false);

  @override
  int? parseUnits(String text) {
    final units = _bridge.parseUnits(text);
    // A `u64` above the range of a Dart `int` is no amount the wallet holds.
    if (units == null || !units.isValidInt) return null;
    return units.toInt();
  }

  @override
  String formatUnits(int units) => _bridge.formatUnits(BigInt.from(units));
}
