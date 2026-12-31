import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/shared/explorer/explorer_page.dart';
import 'package:mooze_mobile/shared/explorer/wallet_explorer_page.dart';

void main() {
  const txid =
      'fe1a6ffb00000000000000000000000000000000000000000000000000cbd7aa';

  List<ExplorerPage> pages(
    Blockchain chain, {
    AppNetwork network = AppNetwork.mainnet,
    String? unblinding,
  }) {
    final page = walletExplorerPage(
      chain,
      txid,
      network: network,
      unblinding: unblinding,
    )!;
    return [page, ...page.alternatives];
  }

  List<String> urls(List<ExplorerPage> pages) => [
    for (final page in pages) '${page.url}',
  ];

  test('mainnet has more than one explorer for each chain, in order', () {
    expect(urls(pages(Blockchain.bitcoin)), [
      'https://mempool.bitaroo.net/pt/tx/$txid',
      'https://mempool.space/pt/tx/$txid',
      'https://blockstream.info/tx/$txid',
    ]);
    final liquid = [
      'https://liquid.network/pt/tx/$txid',
      'https://blockstream.info/liquid/tx/$txid',
    ];
    expect(urls(pages(Blockchain.liquid)), liquid);
    // A Lightning payment of the older versions settled on Liquid.
    expect(urls(pages(Blockchain.lightning)), liquid);
  });

  test('the link names the network, as any of its explorers may open', () {
    expect(pages(Blockchain.bitcoin).first.name, 'Bitcoin');
    expect(pages(Blockchain.liquid).first.name, 'Liquid Network');
  });

  test('the check goes to the explorer that opens, and names no '
      'transaction', () {
    for (final chain in [Blockchain.bitcoin, Blockchain.liquid]) {
      for (final page in pages(chain, unblinding: '1,a,b,c')) {
        expect(page.check!.scheme, 'https');
        expect(page.check!.host, page.url.host);
        expect(page.check!.path, endsWith('/api/blocks/tip/height'));
        expect('${page.check}', isNot(contains(txid)));
        expect(page.check!.hasFragment, isFalse);
        expect(page.check!.hasQuery, isFalse);
      }
    }
  });

  test('a test network opens its one explorer, unchecked', () {
    final expected = {
      (AppNetwork.testnet, Blockchain.bitcoin):
          'https://blockstream.info/testnet/tx/$txid',
      (AppNetwork.testnet, Blockchain.liquid):
          'https://blockstream.info/liquidtestnet/tx/$txid',
      (AppNetwork.regtest, Blockchain.bitcoin):
          'http://127.0.0.1:3002/tx/$txid',
      (AppNetwork.regtest, Blockchain.liquid): 'http://127.0.0.1:3002/tx/$txid',
    };
    for (final MapEntry(key: (network, chain), value: url)
        in expected.entries) {
      final page = pages(chain, network: network).single;
      expect('${page.url}', url);
      expect(page.check, isNull);
    }
  });

  test('every Liquid explorer opens the amounts, and no Bitcoin one', () {
    final opened = pages(Blockchain.liquid, unblinding: '1,a,b,c');
    for (final page in opened) {
      expect('${page.url}', endsWith('/tx/$txid#blinded=1,a,b,c'));
    }
    // Only when asked.
    for (final page in [
      ...pages(Blockchain.liquid),
      ...pages(Blockchain.bitcoin, unblinding: '1,a,b,c'),
    ]) {
      expect(page.url.hasFragment, isFalse);
    }
  });

  test('only a transaction id takes part in the link', () {
    for (final text in [
      null,
      '',
      'tx-deposit',
      '../address/$txid',
      '$txid?next=https://evil.example',
      '$txid\n',
      '0x$txid',
      '${txid}_${txid}_refund',
    ]) {
      expect(walletExplorerPage(Blockchain.liquid, text), isNull);
      expect(walletExplorerPage(Blockchain.bitcoin, text), isNull);
    }
  });
}
