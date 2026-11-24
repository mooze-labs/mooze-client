import '../../app/env.dart';
import 'chain.dart';

/// The ids of the Liquid assets that change with the network: L-BTC, the
/// policy asset of each Liquid chain, and USDt.
///
/// DePix has no test-network asset: its mainnet id never shows on a test
/// network, so DePix stays empty there. Nor does USDt on regtest, where an
/// issued asset gets a new id on every chain.
const mainnetLbtcAssetId =
    '6f0279e9ed041c3d710a9f57d0c02928416460c4b722ae3457a11eec381c526d';
const testnetLbtcAssetId =
    '144c654344aa716d6f3abcc1ca90e5641e4e2a7f633bc09fe3baf64585819a49';

/// The policy asset of a local Elements regtest chain (mooze-core
/// `liquid_policy_asset`).
const regtestLbtcAssetId =
    '5ac9f65c0efcc4775e0baec4ec03abdde22473cd3cf33c0419ca290e0751b225';

const mainnetUsdtAssetId =
    'ce091c998b83c78bb71a632313ba3760f1763d9cfcffae02258ffa9865a37bd2';

/// PEGx USDt Testnet, the USDt of the SideSwap testnet markets.
const testnetUsdtAssetId =
    'b612eb46313a2cd6ebabd8b7a8eed5696e29898b87a43bff41c94f51acef9d73';

/// L-BTC on the network of this build. A constant, so the asset ids keep
/// working as `switch` cases.
const buildLbtcAssetId = Env.buildNetwork == AppNetwork.testnet
    ? testnetLbtcAssetId
    : Env.buildNetwork == AppNetwork.regtest
    ? regtestLbtcAssetId
    : mainnetLbtcAssetId;

/// USDt on the network of this build.
const buildUsdtAssetId = Env.buildNetwork == AppNetwork.testnet
    ? testnetUsdtAssetId
    : mainnetUsdtAssetId;

/// L-BTC and USDt on [network].
({String lbtc, String usdt}) liquidAssetIdsOf(
  AppNetwork network,
) => switch (network) {
  AppNetwork.mainnet => (lbtc: mainnetLbtcAssetId, usdt: mainnetUsdtAssetId),
  AppNetwork.testnet => (lbtc: testnetLbtcAssetId, usdt: testnetUsdtAssetId),
  AppNetwork.regtest => (lbtc: regtestLbtcAssetId, usdt: mainnetUsdtAssetId),
};
