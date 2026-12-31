import 'package:mooze_mobile/features/transaction_history/presentation/utils/transaction_display_x.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';

import '../domain/entities/cross_chain_network.dart';

/// The page of a transaction on a public block explorer.
class ExplorerPage {
  const ExplorerPage({required this.name, required this.url});

  /// The name of the explorer, for example "Tronscan".
  final String name;
  final Uri url;
}

/// The page of the transaction [hash] on [network], where SideShift paid.
///
/// No single site covers these networks, so each one opens in its own
/// explorer. Null while there is no [hash], and for one that is not a hash
/// of that network: it came from outside the app, and only a hash may take
/// part in the link.
ExplorerPage? crossChainExplorerPage(CrossChainNetwork network, String? hash) {
  if (hash == null) return null;
  ExplorerPage page(String name, String host, String path) =>
      ExplorerPage(name: name, url: Uri.https(host, path));
  ExplorerPage? evm(String name, String host) {
    if (!_evmHash.hasMatch(hash)) return null;
    final full = hash.startsWith('0x') ? hash : '0x$hash';
    return page(name, host, '/tx/$full');
  }

  return switch (network) {
    CrossChainNetwork.liquid => walletExplorerPage(Blockchain.liquid, hash),
    CrossChainNetwork.tron =>
      _plainHash.hasMatch(hash)
          ? page('Tronscan', 'tronscan.org', '/transaction/$hash')
          : null,
    CrossChainNetwork.solana =>
      _solanaSignature.hasMatch(hash)
          ? page('Solscan', 'solscan.io', '/tx/$hash')
          : null,
    CrossChainNetwork.ethereum => evm('Etherscan', 'etherscan.io'),
    CrossChainNetwork.bsc => evm('BscScan', 'bscscan.com'),
    CrossChainNetwork.optimism => evm(
      'OP Mainnet Etherscan',
      'optimistic.etherscan.io',
    ),
    CrossChainNetwork.avalanche => evm('SnowScan', 'snowscan.xyz'),
    CrossChainNetwork.base => evm('BaseScan', 'basescan.org'),
    CrossChainNetwork.polygon => evm('PolygonScan', 'polygonscan.com'),
    CrossChainNetwork.arbitrum => evm('Arbiscan', 'arbiscan.io'),
  };
}

/// The page of the transaction [txid] on [chain], a chain of the wallet.
/// Null without a [txid], or for a text that is not one.
ExplorerPage? walletExplorerPage(Blockchain chain, String? txid) {
  if (txid == null || !_plainHash.hasMatch(txid)) return null;
  final url = Uri.parse(chain.explorerUrl(txid));
  return ExplorerPage(name: url.host, url: url);
}

final _plainHash = RegExp(r'^[0-9a-fA-F]{64}$');
final _evmHash = RegExp(r'^(0x)?[0-9a-fA-F]{64}$');

/// 64 bytes in base58.
final _solanaSignature = RegExp(r'^[1-9A-HJ-NP-Za-km-z]{64,88}$');
