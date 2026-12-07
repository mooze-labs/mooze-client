import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/cross_chain/data/core_cross_chain_address_rules.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_address_issue.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';

import '../support/fake_cross_chain.dart';

/// The sync functions of the core, answered by the test.
class _FakeBridge extends SideshiftSyncBridge {
  AddressIssueDto? issue;
  List<StableNetworkDto> candidates = const [];
  BigInt? units;
  final checked = <(StableNetworkDto, String)>[];
  final parsed = <String>[];
  final formatted = <BigInt>[];

  @override
  AddressIssueDto? checkAddress(StableNetworkDto network, String address) {
    checked.add((network, address));
    return issue;
  }

  @override
  List<StableNetworkDto> candidateNetworks(String address) => candidates;

  @override
  BigInt? parseUnits(String text) {
    parsed.add(text);
    return units;
  }

  @override
  String formatUnits(BigInt units) {
    formatted.add(units);
    return '1.5';
  }
}

void main() {
  late _FakeBridge bridge;
  late CoreCrossChainAddressRules rules;

  setUp(() {
    bridge = _FakeBridge();
    rules = CoreCrossChainAddressRules(bridge);
  });

  test('checks the address exactly as given, on the network asked', () {
    expect(rules.check(CrossChainNetwork.solana, ' $tronAddress'), isNull);
    expect(bridge.checked.single, (StableNetworkDto.solana, ' $tronAddress'));
  });

  test('maps every issue', () {
    final issues = {
      AddressIssueDto.empty: CrossChainAddressIssue.empty,
      AddressIssueDto.whitespace: CrossChainAddressIssue.whitespace,
      AddressIssueDto.otherNetwork: CrossChainAddressIssue.otherNetwork,
      AddressIssueDto.malformed: CrossChainAddressIssue.malformed,
      AddressIssueDto.liquid: CrossChainAddressIssue.liquid,
    };
    for (final MapEntry(key: dto, value: issue) in issues.entries) {
      bridge.issue = dto;
      expect(rules.check(CrossChainNetwork.tron, 'x'), issue);
    }
  });

  test('maps every candidate network, in order', () {
    bridge.candidates = StableNetworkDto.values;
    expect(rules.candidates('0x'), CrossChainNetwork.values);
  });

  test('checks Base and Stellar on their own networks', () {
    rules.check(CrossChainNetwork.base, evmAddress);
    rules.check(CrossChainNetwork.stellar, stellarAddress);
    expect(bridge.checked, [
      (StableNetworkDto.base, evmAddress),
      (StableNetworkDto.stellar, stellarAddress),
    ]);
  });

  test('reads units through the core and refuses what an int cannot hold', () {
    bridge.units = BigInt.from(150000000);
    expect(rules.parseUnits('1.5'), 150000000);
    expect(bridge.parsed.single, '1.5');

    bridge.units = null;
    expect(rules.parseUnits('1.123456789'), isNull);

    bridge.units = BigInt.parse('18446744073709551615');
    expect(rules.parseUnits('184467440737.09551615'), isNull);
  });

  test('formats units through the core', () {
    expect(rules.formatUnits(150000000), '1.5');
    expect(bridge.formatted.single, BigInt.from(150000000));
  });
}
