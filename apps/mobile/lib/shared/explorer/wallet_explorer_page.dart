import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/utils/transaction_display_x.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';

import 'explorer_page.dart';

/// The page of the transaction [txid] on [chain], a chain of the wallet.
/// Null without a [txid], or for a text that is not one: only a hash may
/// take part in the link.
ExplorerPage? walletExplorerPage(
  Blockchain chain,
  String? txid, {
  AppNetwork network = Env.buildNetwork,
}) {
  if (txid == null || !_txid.hasMatch(txid)) return null;
  // A Lightning payment of the older versions settled on Liquid.
  final liquid = chain != Blockchain.bitcoin;
  final [first, ...others] = [
    for (final (pages, api) in _explorers(network, liquid: liquid))
      ExplorerPage(
        name: chain.networkLabel,
        url: Uri.parse('$pages/tx/$txid'),
        check: api == null ? null : Uri.parse('$api/blocks/tip/height'),
      ),
  ];
  return ExplorerPage(
    name: first.name,
    url: first.url,
    check: first.check,
    alternatives: others,
  );
}

final _txid = RegExp(r'^[0-9a-fA-F]{64}$');

/// The explorers of a chain, the preferred first: where the pages of each
/// one start, and its API. A test network has one, so nothing to choose.
List<(String pages, String? api)> _explorers(
  AppNetwork network, {
  required bool liquid,
}) => switch ((network, liquid)) {
  (AppNetwork.mainnet, false) => const [
    ('https://mempool.bitaroo.net/pt', 'https://mempool.bitaroo.net/api'),
    ('https://mempool.space/pt', 'https://mempool.space/api'),
    ('https://blockstream.info', 'https://blockstream.info/api'),
  ],
  (AppNetwork.mainnet, true) => const [
    ('https://liquid.network/pt', 'https://liquid.network/api'),
    ('https://blockstream.info/liquid', 'https://blockstream.info/liquid/api'),
  ],
  (AppNetwork.testnet, false) => const [
    ('https://blockstream.info/testnet', null),
  ],
  (AppNetwork.testnet, true) => const [
    ('https://blockstream.info/liquidtestnet', null),
  ],
  // Regtest has no explorer: the local Esplora that the core reaches by
  // default answers with the transaction as JSON.
  (AppNetwork.regtest, _) => const [('http://127.0.0.1:3002', null)],
};
