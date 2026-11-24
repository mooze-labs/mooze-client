import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/shared/explorer/explorer_tx_url.dart';

void main() {
  const txid =
      'fe1a6ffb00000000000000000000000000000000000000000000000000cbd7aa';

  String url(AppNetwork network, {required bool liquid}) => explorerTxUrl(
    'https://mainnet.example/tx/$txid',
    txid: txid,
    liquid: liquid,
    network: network,
  );

  test('mainnet keeps the explorer each screen links', () {
    for (final liquid in [false, true]) {
      expect(
        url(AppNetwork.mainnet, liquid: liquid),
        'https://mainnet.example/tx/$txid',
      );
    }
  });

  test('testnet opens the Blockstream explorers of the test chains', () {
    expect(
      url(AppNetwork.testnet, liquid: false),
      'https://blockstream.info/testnet/tx/$txid',
    );
    expect(
      url(AppNetwork.testnet, liquid: true),
      'https://blockstream.info/liquidtestnet/tx/$txid',
    );
  });

  test('regtest opens the local Esplora of the core', () {
    for (final liquid in [false, true]) {
      expect(
        url(AppNetwork.regtest, liquid: liquid),
        'http://127.0.0.1:3002/tx/$txid',
      );
    }
  });
}
