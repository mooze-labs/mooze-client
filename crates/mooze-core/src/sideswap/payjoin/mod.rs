//! PayJoin through SideSwap: a Liquid send of an asset SideSwap accepts
//! (USDt, DePix) whose network fee SideSwap pays with its own L-BTC, for a
//! fee in the sent asset. The user needs no L-BTC.
//!
//! - [`api`]: wire types of `POST /payjoin`.
//! - [`client`]: [`PayjoinClient`], which calls the route.
//! - [`rules`]: the fee in the asset, its cap, and the checks of
//!   SideSwap's offer.
//!
//! The wallet builds and blinds the transaction itself, sends SideSwap a
//! copy without the values of its own inputs, and keeps from SideSwap's
//! answer only the witnesses of SideSwap's inputs: SideSwap never picks an
//! output. The wallet then signs its own inputs and broadcasts.

pub mod api;
pub mod client;
pub mod rules;

pub use api::{ServerUtxo, StartResponse};
pub use client::{payjoin_url, PayjoinClient, PAYJOIN_TESTNET_URL, PAYJOIN_URL};
pub use lwk_wollet::elements::AssetId;
pub use rules::{
    asset_fee, capped_asset_fee, check_order, fee_cap, CheckedOrder, OrderContext, PayjoinRejectReason,
    MIN_ORDER_WINDOW_MS, TESTNET_USDT_ASSET_ID,
};

#[cfg(all(test, not(target_arch = "wasm32")))]
pub(crate) mod tests {
    use std::str::FromStr;

    use lwk_wollet::elements::bitcoin::PublicKey;
    use lwk_wollet::elements::confidential::{AssetBlindingFactor, ValueBlindingFactor};
    use lwk_wollet::elements::hashes::Hash;
    use lwk_wollet::elements::secp256k1_zkp::{Generator, PedersenCommitment, SecretKey, SECP256K1};
    use lwk_wollet::elements::{Address, AddressParams, AssetId, OutPoint, Script, Txid, WPubkeyHash};
    use serde_json::{json, Value};

    use super::api::Request;
    use super::*;
    use crate::domain::AppNetwork;
    use crate::domain::{DEPIX_ASSET_ID, LBTC_ASSET_ID, USDT_ASSET_ID};
    use crate::ports::HttpMethod;
    use crate::testing::{block_on, MockHttp};
    use crate::Error;

    const NOW: u64 = 1_800_000_000_000;

    pub(crate) fn asset(id: &str) -> AssetId {
        AssetId::from_str(id).unwrap()
    }

    fn key(byte: u8) -> SecretKey {
        SecretKey::from_slice(&[byte; 32]).unwrap()
    }

    /// A confidential P2WPKH address of `params`.
    pub(crate) fn confidential(byte: u8, params: &'static AddressParams) -> Address {
        let pk = PublicKey::new(key(byte).public_key(SECP256K1));
        let blinding = key(byte.wrapping_add(100)).public_key(SECP256K1);
        Address::p2wpkh(&pk, Some(blinding), params)
    }

    fn p2wpkh(byte: u8) -> Script {
        let pk = PublicKey::new(key(byte).public_key(SECP256K1));
        Script::new_v0_wpkh(&WPubkeyHash::hash(&pk.to_bytes()))
    }

    /// An L-BTC coin of SideSwap with commitments that match its blinding
    /// factors.
    pub(crate) fn server_coin(byte: u8, value: u64) -> ServerUtxo {
        let asset_id = asset(LBTC_ASSET_ID);
        let asset_bf = AssetBlindingFactor::from_slice(&[byte; 32]).unwrap();
        let value_bf = ValueBlindingFactor::from_slice(&[byte.wrapping_add(1); 32]).unwrap();
        let generator = Generator::new_blinded(SECP256K1, asset_id.into_tag(), asset_bf.into_inner());
        ServerUtxo {
            txid: Txid::from_byte_array([byte; 32]),
            vout: 1,
            script_pub_key: p2wpkh(byte),
            asset_id,
            value,
            asset_bf,
            value_bf,
            asset_commitment: generator,
            value_commitment: PedersenCommitment::new(SECP256K1, value, value_bf.into_inner(), generator),
        }
    }

    pub(crate) fn order(utxos: Vec<ServerUtxo>) -> StartResponse {
        StartResponse {
            order_id: "LAjQoEHG0vlGoHIXUXnH".into(),
            expires_at: NOW + 60_000,
            price: 98_367.0,
            fixed_fee: 4_000_000,
            fee_address: confidential(1, &AddressParams::LIQUID),
            change_address: confidential(2, &AddressParams::LIQUID),
            utxos,
        }
    }

    fn not_ours(_: &OutPoint, _: &Script) -> bool {
        false
    }

    fn context(is_ours: &dyn Fn(&OutPoint, &Script) -> bool) -> OrderContext<'_> {
        OrderContext { network: AppNetwork::Mainnet, policy_asset: asset(LBTC_ASSET_ID), is_ours, now_ms: NOW }
    }

    #[test]
    fn requests_carry_the_key_of_their_call() {
        let usdt = asset(USDT_ASSET_ID);
        let start = api::StartRequest { asset_id: usdt, user_agent: "MoozeClient".into(), api_key: None };
        assert_eq!(
            serde_json::to_value(Request::Start(start)).unwrap(),
            json!({"start": {"asset_id": USDT_ASSET_ID, "user_agent": "MoozeClient", "api_key": null}})
        );
        let sign = api::SignRequest { order_id: "o-1".into(), pset: "cHNldP8=".into() };
        assert_eq!(
            serde_json::to_value(Request::Sign(sign)).unwrap(),
            json!({"sign": {"order_id": "o-1", "pset": "cHNldP8="}})
        );
        assert_eq!(
            serde_json::to_value(Request::AcceptedAssets(api::AcceptedAssetsRequest {})).unwrap(),
            json!({"accepted_assets": {}})
        );
    }

    #[test]
    fn an_order_reads_back_as_sideswap_writes_it() {
        let o = order(vec![server_coin(7, 5_000)]);
        let raw = json!({"start": serde_json::to_value(&o).unwrap()});
        let back: api::Response = serde_json::from_value(raw.clone()).unwrap();
        assert_eq!(back, api::Response::Start(o));
        // Hex text on the wire, as SideSwap's client writes it.
        assert!(raw["start"]["utxos"][0]["asset_bf"].is_string());
        assert!(raw["start"]["utxos"][0]["value_commitment"].is_string());
    }

    fn client(http: &MockHttp) -> PayjoinClient<MockHttp> {
        PayjoinClient::new(http.clone(), PAYJOIN_URL, Some("key-1".into()))
    }

    fn body(http: &MockHttp) -> Value {
        serde_json::from_slice(http.last_request().unwrap().body.as_ref().unwrap()).unwrap()
    }

    #[test]
    fn the_client_starts_and_signs_an_order_on_one_route() {
        let http = MockHttp::new();
        let c = client(&http);
        let o = order(vec![server_coin(7, 5_000)]);
        http.on_json(HttpMethod::Post, PAYJOIN_URL, 200, json!({"start": serde_json::to_value(&o).unwrap()}));
        assert_eq!(block_on(c.start(asset(USDT_ASSET_ID))).unwrap(), o);
        assert_eq!(body(&http)["start"]["api_key"], "key-1");
        assert_eq!(http.last_request().unwrap().timeout_ms, Some(30_000));

        http.on_json(HttpMethod::Post, PAYJOIN_URL, 200, json!({"sign": {"pset": "signed"}}));
        assert_eq!(block_on(c.sign("o-1", "unsigned")).unwrap(), "signed");
        assert_eq!(body(&http), json!({"sign": {"order_id": "o-1", "pset": "unsigned"}}));

        http.on_json(
            HttpMethod::Post,
            PAYJOIN_URL,
            200,
            json!({"accepted_assets": {"accepted_asset": [
            {"asset_id": USDT_ASSET_ID}, {"asset_id": DEPIX_ASSET_ID}]}}),
        );
        assert_eq!(block_on(c.accepted_assets()).unwrap(), [asset(USDT_ASSET_ID), asset(DEPIX_ASSET_ID)]);
        assert!(http.requests().iter().all(|r| r.url == PAYJOIN_URL));
    }

    #[test]
    fn a_refusal_keeps_sideswap_text_and_a_wrong_reply_is_a_protocol_error() {
        let http = MockHttp::new();
        let c = PayjoinClient::new(http.clone(), PAYJOIN_URL, Some(String::new()));
        http.on_json(HttpMethod::Post, PAYJOIN_URL, 400, json!({"error": "asset b612 is not allowed"}));
        let e = block_on(c.start(asset(USDT_ASSET_ID))).unwrap_err();
        assert!(matches!(e, Error::Http { status: 400, ref body } if body == "asset b612 is not allowed"), "{e:?}");
        assert!(body(&http)["start"]["api_key"].is_null(), "an empty key is no key");

        http.on_json(HttpMethod::Post, PAYJOIN_URL, 200, json!({"sign": {"pset": "x"}}));
        assert!(matches!(block_on(c.start(asset(USDT_ASSET_ID))), Err(Error::Protocol(_))));
        assert!(PayjoinClient::for_network(http.clone(), AppNetwork::Regtest, None).is_none());
        assert_eq!(payjoin_url(AppNetwork::Testnet), Some(PAYJOIN_TESTNET_URL));
    }

    #[test]
    fn the_fee_is_rounded_up_and_refused_above_its_cap() {
        // 53 sats at 98 367 USDt per L-BTC, plus 0.04 USDt.
        assert_eq!(asset_fee(53, 98_367.0, 4_000_000), Some(5_213_451 + 4_000_000));
        assert_eq!(asset_fee(1, 0.5, 0), Some(1), "never below SideSwap's minimum");
        for price in [0.0, -1.0, f64::NAN, f64::INFINITY] {
            assert_eq!(asset_fee(53, price, 0), None, "{price}");
        }
        assert_eq!(asset_fee(u64::MAX, 1e30, 0), None);

        let usdt = asset(USDT_ASSET_ID);
        let depix = asset(DEPIX_ASSET_ID);
        assert_eq!(fee_cap(AppNetwork::Mainnet, &usdt), Some(100_000_000));
        assert_eq!(fee_cap(AppNetwork::Mainnet, &depix), Some(600_000_000));
        assert_eq!(fee_cap(AppNetwork::Testnet, &usdt), None, "mainnet USDt off its network");
        assert_eq!(fee_cap(AppNetwork::Testnet, &asset(TESTNET_USDT_ASSET_ID)), Some(100_000_000));
        assert_eq!(fee_cap(AppNetwork::Mainnet, &asset(LBTC_ASSET_ID)), None);

        let checked = check_order(&order(vec![server_coin(7, 5_000)]), &context(&not_ours)).unwrap();
        assert_eq!(capped_asset_fee(AppNetwork::Mainnet, &usdt, &checked, 53), Ok(9_213_451));
        let pricey = CheckedOrder { price: 2e7, ..checked.clone() };
        assert_eq!(
            capped_asset_fee(AppNetwork::Mainnet, &usdt, &pricey, 53),
            Err(PayjoinRejectReason::FeeAboveCap { fee: 1_064_000_000, cap: 100_000_000 })
        );
        assert_eq!(
            capped_asset_fee(AppNetwork::Mainnet, &usdt, &checked, 5_000),
            Err(PayjoinRejectReason::ServerCoinTooSmall)
        );
        assert_eq!(
            capped_asset_fee(AppNetwork::Mainnet, &asset(LBTC_ASSET_ID), &checked, 53),
            Err(PayjoinRejectReason::AssetNotOffered)
        );
    }

    /// The `start` reply printed in SideSwap's documentation, on testnet.
    const DOCUMENTED_START: &str = r#"{
      "start": {
        "order_id": "LAjQoEHG0vlGoHIXUXnH",
        "expires_at": 1738845699823,
        "price": 98367.0,
        "fixed_fee": 4000000,
        "fee_address": "tlq1qqdwnjna55cxyzvh46awtdzp6af4y7gn058swynwn5jgqa6expavaascw33nhdqc5nscm3rpd9kcy33k0fplgjzgykzj5d8r2w",
        "change_address": "tlq1qqd409fxgut7te3spyyn452xn8gcd90zy7tdkf5gtrt7xkwgkksz4qk3xezpzk2nsjydl5z0pqu8ft7uhp0l4wvfgdl2ewuahu",
        "utxos": [
          {
            "txid": "f3b3f73a502c3b6eff173e568f618c4f2cffb643b377f13ede0df479ff59b46b",
            "vout": 3,
            "script_pub_key": "0014788a4ebb27ae3fcd89bd754ac1aa90d68320977d",
            "asset_id": "144c654344aa716d6f3abcc1ca90e5641e4e2a7f633bc09fe3baf64585819a49",
            "value": 99442,
            "asset_bf": "4bb35575d219d8db6afcd2998b4f6d5c74cb583289caae2ab92a057215c1ac63",
            "value_bf": "89cc2b059166e72e2bdbdaee2d0e46f134630191e1129e248d1c63c6f950a42e",
            "asset_commitment": "0bd7d9b026878192f215ca3bf4326ca41818abd18d28e9a5958f7955938c0f112a",
            "value_commitment": "085649ac89fe748d90377198609b640421174c77e5a215e5127f84240a92cf87ee"
          }
        ]
      }
    }"#;

    #[test]
    fn the_documented_order_reads_and_its_blinding_data_matches_its_commitments() {
        let api::Response::Start(o) = serde_json::from_str(DOCUMENTED_START).unwrap() else { panic!("not a start") };
        assert_eq!(
            (o.order_id.as_str(), o.expires_at, o.fixed_fee),
            ("LAjQoEHG0vlGoHIXUXnH", 1_738_845_699_823, 4_000_000)
        );
        assert_eq!(o.utxos[0].value, 99_442);
        // The blinding factors read in SideSwap's byte order: the
        // commitments rebuilt from them are the printed ones.
        let ctx = OrderContext {
            network: AppNetwork::Testnet,
            policy_asset: asset(crate::wallet::descriptors::LIQUID_TESTNET_POLICY_ASSET),
            is_ours: &not_ours,
            now_ms: 1_738_845_600_000,
        };
        let checked = check_order(&o, &ctx).unwrap();
        assert_eq!(checked.coin, o.utxos[0]);
        // A documented order fee for 53 sats at its price.
        let usdt = asset(TESTNET_USDT_ASSET_ID);
        assert_eq!(capped_asset_fee(AppNetwork::Testnet, &usdt, &checked, 53), Ok(9_213_451));
    }

    #[test]
    fn a_bare_sign_reply_reads_as_the_documentation_prints_it() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Post, PAYJOIN_URL, 200, json!({"pset": "signed"}));
        assert_eq!(block_on(client(&http).sign("o-1", "unsigned")).unwrap(), "signed");
        http.on_json(HttpMethod::Post, PAYJOIN_URL, 200, json!({"other": 1}));
        assert!(matches!(block_on(client(&http).sign("o-1", "unsigned")), Err(Error::Protocol(_))));
    }

    #[test]
    fn a_refusal_ends_with_a_code_the_hosts_read() {
        use PayjoinRejectReason as R;
        let refused = Error::PayjoinRejected { reason: R::InsufficientAsset };
        assert_eq!(refused.to_string(), "payjoin refused: insufficient_asset");
        let all = [
            R::AssetNotOffered,
            R::OrderExpired,
            R::InvalidOrderAddress,
            R::UnreadablePrice,
            R::NoServerCoin,
            R::ServerCoinNotLbtc,
            R::ServerCoinNotP2wpkh,
            R::ServerCoinCommitmentMismatch,
            R::ServerCoinIsOurs,
            R::ServerCoinTooSmall,
            R::FeeAboveCap { fee: 2, cap: 1 },
            R::InsufficientAsset,
            R::UnexpectedBalanceChange,
            R::ServerPsetUnreadable,
            R::ServerPsetChanged,
            R::ServerSignatureMissing,
            R::ServerSignatureInvalid,
            R::WalletSignatureMissing,
        ];
        let codes: std::collections::BTreeSet<_> = all.iter().map(|r| r.code()).collect();
        assert_eq!(codes.len(), all.len(), "one code each");
        // The code is the serde tag the reason already has.
        for r in &all {
            assert_eq!(serde_json::to_value(r).unwrap()["reason"], r.code(), "{r:?}");
            assert!(r.code().chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_'));
        }
    }

    #[test]
    fn a_sound_order_gives_its_largest_coin() {
        let o = order(vec![server_coin(7, 5_000), server_coin(8, 9_000), server_coin(9, 6_000)]);
        let checked = check_order(&o, &context(&not_ours)).unwrap();
        assert_eq!(checked.coin, server_coin(8, 9_000));
        assert_eq!((checked.price, checked.fixed_fee, checked.expires_at_ms), (98_367.0, 4_000_000, NOW + 60_000));
    }

    #[test]
    fn every_unsound_order_is_refused() {
        use PayjoinRejectReason as R;
        let ok = || order(vec![server_coin(7, 5_000)]);
        let mut cases: Vec<(StartResponse, R)> = Vec::new();

        let mut o = ok();
        o.expires_at = NOW + MIN_ORDER_WINDOW_MS - 1;
        cases.push((o, R::OrderExpired));
        let mut o = ok();
        o.fee_address = o.fee_address.to_unconfidential();
        cases.push((o, R::InvalidOrderAddress));
        let mut o = ok();
        o.change_address = confidential(2, &AddressParams::LIQUID_TESTNET);
        cases.push((o, R::InvalidOrderAddress));
        let mut o = ok();
        o.price = f64::NAN;
        cases.push((o, R::UnreadablePrice));
        cases.push((order(Vec::new()), R::NoServerCoin));
        let mut o = ok();
        o.utxos[0].asset_id = asset(USDT_ASSET_ID);
        cases.push((o, R::ServerCoinNotLbtc));
        let mut o = ok();
        o.utxos[0].script_pub_key = Script::new_v0_wsh(&lwk_wollet::elements::WScriptHash::all_zeros());
        cases.push((o, R::ServerCoinNotP2wpkh));
        let mut o = ok();
        o.utxos[0].value = 5_001;
        cases.push((o, R::ServerCoinCommitmentMismatch));
        let mut o = ok();
        o.utxos[0].asset_bf = AssetBlindingFactor::from_slice(&[9; 32]).unwrap();
        cases.push((o, R::ServerCoinCommitmentMismatch));
        // A sound coin among them does not save the order.
        let mut o = order(vec![server_coin(8, 9_000), server_coin(7, 5_000)]);
        o.utxos[1].value = 1;
        cases.push((o, R::ServerCoinCommitmentMismatch));

        for (o, want) in cases {
            assert_eq!(check_order(&o, &context(&not_ours)), Err(want.clone()), "{want:?}");
        }
    }

    #[test]
    fn a_coin_of_the_wallet_is_never_taken_as_sideswap_coin() {
        let ours = server_coin(7, 5_000);
        let outpoint = OutPoint::new(ours.txid, ours.vout);
        let by_outpoint = move |o: &OutPoint, _: &Script| *o == outpoint;
        let script = ours.script_pub_key.clone();
        let by_script = move |_: &OutPoint, s: &Script| *s == script;
        let o = order(vec![server_coin(8, 9_000), ours.clone()]);
        assert_eq!(check_order(&o, &context(&by_outpoint)), Err(PayjoinRejectReason::ServerCoinIsOurs));
        assert_eq!(check_order(&o, &context(&by_script)), Err(PayjoinRejectReason::ServerCoinIsOurs));
    }
}
