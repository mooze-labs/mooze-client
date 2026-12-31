import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/cross_chain_explorer.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';

/// 32 bytes, as Bitcoin, Liquid, TRON and the EVM networks write a hash.
final _hash = 'a1' * 32;

/// 64 bytes in base58, as Solana writes a signature.
const _signature =
    '4bfpCL2fyWAtaEFJFoVfDLq2UwY2UwCUUjgcVm34umNLmybA8zpry1yHFQ4d9mU7c2LCc'
    'FUStVF47ZjehYi97FB2';

void main() {
  String? url(CrossChainNetwork network, String? hash) =>
      crossChainExplorerPage(network, hash)?.url.toString();

  test('each network opens the transaction in its own explorer', () {
    final evm = '0x$_hash';
    final expected = {
      CrossChainNetwork.tron: 'https://tronscan.org/transaction/$_hash',
      CrossChainNetwork.ethereum: 'https://etherscan.io/tx/$evm',
      CrossChainNetwork.bsc: 'https://bscscan.com/tx/$evm',
      CrossChainNetwork.optimism: 'https://optimistic.etherscan.io/tx/$evm',
      CrossChainNetwork.avalanche: 'https://snowscan.xyz/tx/$evm',
      CrossChainNetwork.base: 'https://basescan.org/tx/$evm',
      CrossChainNetwork.polygon: 'https://polygonscan.com/tx/$evm',
      CrossChainNetwork.arbitrum: 'https://arbiscan.io/tx/$evm',
    };
    for (final MapEntry(key: network, value: page) in expected.entries) {
      final hash = network == CrossChainNetwork.tron ? _hash : evm;
      expect(url(network, hash), page, reason: '$network');
    }
    expect(
      url(CrossChainNetwork.solana, _signature),
      'https://solscan.io/tx/$_signature',
    );
    expect(
      url(CrossChainNetwork.liquid, _hash),
      walletExplorerPage(Blockchain.liquid, _hash)!.url.toString(),
    );
  });

  test('every network of a send has an explorer', () {
    for (final network in CrossChainNetwork.values) {
      final hash = network == CrossChainNetwork.solana ? _signature : _hash;
      final page = crossChainExplorerPage(network, hash);
      expect(page, isNotNull, reason: '$network');
      expect(page!.name, isNotEmpty);
      expect(page.url.scheme, 'https');
    }
  });

  test('an EVM hash without its prefix still opens', () {
    expect(
      url(CrossChainNetwork.base, _hash),
      'https://basescan.org/tx/0x$_hash',
    );
  });

  test('only a hash of the network takes part in the link', () {
    for (final network in CrossChainNetwork.values) {
      for (final text in [
        null,
        '',
        'abc',
        '../address/$_hash',
        '$_hash?next=https://evil.example',
        '$_hash\n',
        // A signature is not a hash of the others, nor the other way round.
        network == CrossChainNetwork.solana ? '0x$_hash' : _signature,
      ]) {
        expect(url(network, text), isNull, reason: '$network $text');
      }
    }
    expect(url(CrossChainNetwork.tron, '0x$_hash'), isNull);
    expect(walletExplorerPage(Blockchain.bitcoin, 'tx-deposit'), isNull);
    expect(walletExplorerPage(Blockchain.liquid, null), isNull);
  });

  test('the wallet chains open the explorers the app already links', () {
    expect(
      walletExplorerPage(Blockchain.bitcoin, _hash)!.url.path,
      contains(_hash),
    );
    expect(
      walletExplorerPage(Blockchain.liquid, _hash)!.name,
      'liquid.network',
    );
  });
}
