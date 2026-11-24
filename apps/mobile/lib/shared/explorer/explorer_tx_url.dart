import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';

/// The page of the transaction [txid] on a block explorer of [network].
///
/// On mainnet it is [mainnetUrl], the explorer each screen already links.
/// Testnet uses the Blockstream explorers of the Bitcoin and Liquid
/// testnets. Regtest has no explorer: its link is the local Esplora that
/// the core reaches by default, which answers with the transaction as JSON.
String explorerTxUrl(
  String mainnetUrl, {
  required String txid,
  required bool liquid,
  AppNetwork network = Env.buildNetwork,
}) => switch (network) {
  AppNetwork.mainnet => mainnetUrl,
  AppNetwork.testnet =>
    liquid
        ? 'https://blockstream.info/liquidtestnet/tx/$txid'
        : 'https://blockstream.info/testnet/tx/$txid',
  AppNetwork.regtest => 'http://127.0.0.1:3002/tx/$txid',
};
