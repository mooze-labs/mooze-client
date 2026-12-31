// The build of this test run, end to end: the network that MOOZE_NETWORK
// names reaches every part of the app that depends on it. The suite runs it
// on mainnet; run it on the test networks too:
//
//   fvm flutter test --dart-define=MOOZE_NETWORK=testnet test/app/network/test_network_build_test.dart
//   fvm flutter test --dart-define=MOOZE_NETWORK=regtest test/app/network/test_network_build_test.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/liquid_asset_ids.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access.dart';
import 'package:mooze_mobile/features/swap/di/providers/peg_providers.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/payment_request_provider.dart';
import 'package:mooze_mobile/infra/storage/secure_credential_store_impl.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/explorer/wallet_explorer_page.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/device_check_fakes.dart';

/// A Bitcoin and a Liquid address of each network, valid checksums.
const _addresses = {
  AppNetwork.mainnet: (
    bitcoin: 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh',
    liquid:
        'lq1qqw0j4k82lz2eek432qgm59v9ru4qz436rrlkc7j0hd69nfujhz5z2d4nv620upes7u949hhw2r97vcsvp7e3kkvm9tx0edq6t',
  ),
  AppNetwork.testnet: (
    bitcoin: 'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx',
    liquid:
        'tlq1qqwtkjl78rdjv7w3l6y5nvgc4w45f0txnx3kytfqwnpt5pgveruuh98j7x0yw77k2pfa3ggrz6j6vkpzz0grs75zc9ku97z6p6',
  ),
  AppNetwork.regtest: (
    bitcoin: 'bcrt1qqypqxpq9qcrsszg2pvxq6rs0zqg3yyc5phstwt',
    liquid:
        'CTEnytPypSwkVb1CE3wn4qVFmo674KWFneuNuETAVYSALbLfY1o7vQY8bzTVRET4sNN3PX5cu4hYBUwV',
  ),
};

void main() {
  final network = Env.current.network;

  test('the network is the one MOOZE_NETWORK names, and the constant of '
      'the build agrees', () {
    final named = Env.current.networkDefines['MOOZE_NETWORK'];
    expect(
      network,
      named == null ? AppNetwork.mainnet : AppNetwork.values.byName(named),
    );
    expect(Env.buildNetwork, network);
    expect(Env.current.networkProblem, isNull);
  });

  test('the send form takes the addresses of this network and refuses the '
      'others', () {
    for (final MapEntry(key: other, value: addresses) in _addresses.entries) {
      for (final address in [addresses.bitcoin, addresses.liquid]) {
        expect(
          parseSendInput(address),
          other == network
              ? isA<ValidPaymentRequest>()
              : isA<InvalidPaymentRequest>(),
          reason: '${other.name} $address',
        );
      }
    }
  });

  test('the Liquid assets are those of this network', () {
    final ids = liquidAssetIdsOf(network);

    expect(Asset.lbtc.id, ids.lbtc);
    expect(Asset.usdt.id, ids.usdt);
  });

  test('the app, the wallet store and the core take this network', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(appNetworkProvider), network);
    final store = container.read(secureCredentialStoreProvider);
    expect((store as FlutterSecureCredentialStore).network, network);
  });

  test('the wallet store follows the network of the app', () {
    for (final other in AppNetwork.values) {
      final container = ProviderContainer(
        overrides: [appNetworkProvider.overrideWithValue(other)],
      );
      addTearDown(container.dispose);

      final store = container.read(secureCredentialStoreProvider);
      expect((store as FlutterSecureCredentialStore).network, other);
    }
  });

  test('Pix and pegs are closed on a test network only', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        deviceCheckOverride(fakeDeviceCheck()),
      ],
    );
    addTearDown(container.dispose);

    final pix = await container.read(pixAccessProvider.future);
    expect(pix.allowed, !network.isTest);
    expect(pix.testNetwork, network.isTest);
    expect(container.read(pegsAvailableProvider), !network.isTest);
  });

  test('the explorer links open the explorer of this network', () {
    const txid =
        '56022cc8aa00000000000000000000000000000000000000000000000000ab01';
    final liquid = walletExplorerPage(Blockchain.liquid, txid)!.url.toString();
    final bitcoin = walletExplorerPage(
      Blockchain.bitcoin,
      txid,
    )!.url.toString();

    switch (network) {
      case AppNetwork.mainnet:
        expect(liquid, 'https://liquid.network/pt/tx/$txid');
        expect(bitcoin, 'https://mempool.bitaroo.net/pt/tx/$txid');
      case AppNetwork.testnet:
        expect(liquid, 'https://blockstream.info/liquidtestnet/tx/$txid');
        expect(bitcoin, 'https://blockstream.info/testnet/tx/$txid');
      case AppNetwork.regtest:
        expect(liquid, endsWith('/tx/$txid'));
        expect(liquid, startsWith('http://127.0.0.1:'));
    }
  });
}
