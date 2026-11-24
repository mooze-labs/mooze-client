import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/domain/entities/asset.dart' as domain;
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/liquid_asset_ids.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

void main() {
  test('each network has its L-BTC, the policy asset of its chain', () {
    expect(liquidAssetIdsOf(AppNetwork.mainnet).lbtc, startsWith('6f0279e9'));
    // mooze-core LIQUID_TESTNET_POLICY_ASSET, and the L-BTC of the
    // recorded SideSwap testnet sessions.
    expect(liquidAssetIdsOf(AppNetwork.testnet).lbtc, startsWith('144c6543'));
    // mooze-core liquid_policy_asset(Regtest).
    expect(liquidAssetIdsOf(AppNetwork.regtest).lbtc, startsWith('5ac9f65c'));
  });

  test('USDt on testnet is the USDt of the SideSwap testnet markets', () {
    expect(liquidAssetIdsOf(AppNetwork.mainnet).usdt, startsWith('ce091c99'));
    expect(liquidAssetIdsOf(AppNetwork.testnet).usdt, startsWith('b612eb46'));
    // Regtest has no fixed USDt: it keeps the mainnet id, which never shows.
    expect(
      liquidAssetIdsOf(AppNetwork.regtest).usdt,
      liquidAssetIdsOf(AppNetwork.mainnet).usdt,
    );
  });

  test('no two networks share an L-BTC id', () {
    final ids = {for (final n in AppNetwork.values) liquidAssetIdsOf(n).lbtc};
    expect(ids, hasLength(AppNetwork.values.length));
  });

  // Run with --dart-define=MOOZE_NETWORK=testnet too: the ids follow it.
  test('both asset enums use the ids of the network of the build', () {
    final build = liquidAssetIdsOf(Env.current.network);

    expect(Asset.lbtc.id, build.lbtc);
    expect(Asset.usdt.id, build.usdt);
    expect(Asset.tryFromId(build.lbtc), Asset.lbtc);
    expect(Asset.tryFromId(build.usdt), Asset.usdt);
    expect(domain.Asset.lbtc.id, build.lbtc);
    expect(domain.Asset.usdt.id, build.usdt);
    expect(domain.Asset.tryFromId(build.lbtc), domain.Asset.lbtc);
    expect(domain.Asset.tryFromId(build.usdt), domain.Asset.usdt);
  });

  test('an L-BTC of another network is an unknown asset', () {
    for (final network in AppNetwork.values) {
      if (network == Env.current.network) continue;
      final theirs = liquidAssetIdsOf(network).lbtc;
      expect(Asset.tryFromId(theirs), isNull, reason: network.name);
      expect(domain.Asset.tryFromId(theirs), isNull, reason: network.name);
    }
  });
}
