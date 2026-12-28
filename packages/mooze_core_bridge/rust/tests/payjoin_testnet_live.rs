//! PayJoin against SideSwap's testnet, by hand only: every test here is
//! `#[ignore]`, so neither CI nor a plain `cargo test` reaches the network.
//!
//! - `a_live_testnet_order_checks_out` opens an order at
//!   `api-testnet.sideswap.io` and runs it through the wallet's checks. It
//!   moves nothing.
//! - `a_live_testnet_payjoin_sends_to_the_wallet_itself` sends testnet USDt
//!   through a PayJoin as the app does (`MoozeCore`: connect, sync, prepare,
//!   confirm) from the wallet of `PAYJOIN_TESTNET_MNEMONIC` to one of its
//!   own addresses: only SideSwap's fee leaves the wallet. The amount is
//!   `PAYJOIN_TESTNET_UNITS` base units of USDt, 0.1 USDt when unset. The
//!   phrase is read from the environment only, never written anywhere.
//!
//! ```text
//! cargo test --test payjoin_testnet_live -- --ignored --nocapture a_live_testnet_order
//! PAYJOIN_TESTNET_MNEMONIC="..." cargo test --test payjoin_testnet_live -- --ignored --nocapture
//! ```

use std::collections::HashMap;
use std::str::FromStr;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use mooze_core::domain::AppNetwork;
use mooze_core::ports::ReqwestHttpClient;
use mooze_core::sideswap::payjoin::{
    capped_asset_fee, check_order, AssetId, OrderContext, PayjoinClient, PAYJOIN_TESTNET_URL, TESTNET_USDT_ASSET_ID,
};
use mooze_core::wallet::descriptors::LIQUID_TESTNET_POLICY_ASSET;
use mooze_core_bridge::api::core::MoozeCore;
use mooze_core_bridge::api::types::*;

fn now_ms() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as u64
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "reaches SideSwap's testnet"]
async fn a_live_testnet_order_checks_out() {
    let http = ReqwestHttpClient::with_timeouts(10_000, 30_000);
    let client = PayjoinClient::new(http, PAYJOIN_TESTNET_URL, None);
    let usdt = AssetId::from_str(TESTNET_USDT_ASSET_ID).unwrap();

    let accepted = client.accepted_assets().await.expect("accepted assets");
    println!("accepted assets: {accepted:?}");
    assert!(accepted.contains(&usdt), "testnet USDt is not accepted");

    let order = client.start(usdt).await.expect("start");
    println!(
        "order {}: price {}, fixed fee {}, {} coins, expires in {} s",
        order.order_id,
        order.price,
        order.fixed_fee,
        order.utxos.len(),
        order.expires_at.saturating_sub(now_ms()) / 1000
    );
    let not_ours = |_: &_, _: &_| false;
    let ctx = OrderContext {
        network: AppNetwork::Testnet,
        policy_asset: AssetId::from_str(LIQUID_TESTNET_POLICY_ASSET).unwrap(),
        is_ours: &not_ours,
        now_ms: now_ms(),
    };
    let checked = check_order(&order, &ctx).expect("the live order passes the wallet's checks");
    let fee = capped_asset_fee(AppNetwork::Testnet, &usdt, &checked, 46).expect("fee under the cap");
    println!("coin of {} sats; fee for 46 sats of network fee: {fee} base units of USDt", checked.coin.value);
}

/// A secure store in memory, as the Dart callbacks would be.
async fn with_memory_secure_store(core: &MoozeCore) {
    let map: Arc<Mutex<HashMap<String, String>>> = Arc::default();
    let (r, w, d, l) = (map.clone(), map.clone(), map.clone(), map);
    core.set_secure_storage(
        move |key| {
            let v = r.lock().unwrap().get(&key).cloned();
            Box::pin(async move { v })
        },
        move |key, value| {
            w.lock().unwrap().insert(key, value);
            Box::pin(async {})
        },
        move |key| {
            d.lock().unwrap().remove(&key);
            Box::pin(async {})
        },
        move |prefix| {
            let mut keys: Vec<String> = l.lock().unwrap().keys().filter(|k| k.starts_with(&prefix)).cloned().collect();
            keys.sort();
            Box::pin(async move { keys })
        },
    )
    .await;
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "sends testnet USDt through SideSwap's testnet"]
async fn a_live_testnet_payjoin_sends_to_the_wallet_itself() {
    let Ok(mnemonic) = std::env::var("PAYJOIN_TESTNET_MNEMONIC") else {
        println!("PAYJOIN_TESTNET_MNEMONIC is not set: nothing sent");
        return;
    };
    let units: u64 = std::env::var("PAYJOIN_TESTNET_UNITS").ok().and_then(|v| v.parse().ok()).unwrap_or(10_000_000);
    let dir = std::env::temp_dir().join(format!("mooze-payjoin-testnet-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let core = MoozeCore::open(CoreConfig {
        data_dir: dir.to_string_lossy().into_owned(),
        network: NetworkDto::Testnet,
        backend: BackendDto::Esplora,
        bitcoin_node_url: String::new(),
        liquid_node_url: String::new(),
    })
    .await
    .expect("open");
    with_memory_secure_store(&core).await;
    core.secure_put("mnemonic_mainWallet".into(), mnemonic.clone()).await.expect("secure put");
    core.liquid_connect(mnemonic).await.expect("connect");
    core.liquid_sync(Some(120_000)).await.expect("sync");

    let balance = core.liquid_balance().await.expect("balance");
    let of =
        |asset: &str| balance.assets.iter().find(|a| a.asset_id.as_deref() == Some(asset)).map_or(0, |a| a.amount_sat);
    let usdt = of(TESTNET_USDT_ASSET_ID);
    println!("balance: {usdt} base units of testnet USDt, {} sats of L-BTC", of(LIQUID_TESTNET_POLICY_ASSET));
    assert!(usdt > units, "the wallet needs more than {units} base units of testnet USDt");

    let to = core.liquid_receive_address(None, None).await.expect("address").address.expect("an address");
    let request = SendRequestDto {
        destination: to,
        amount_sat: units,
        asset_id: Some(TESTNET_USDT_ASSET_ID.into()),
        fee_priority: FeePriorityDto::Medium,
        label: None,
        subtract_fee_from_amount: false,
        fee_rate_override_sat_per_vbyte: None,
        drain: false,
    };
    let draft = core.liquid_prepare_payjoin_send(request, None).await.expect("prepare");
    println!(
        "draft {}: {} base units to the wallet itself, SideSwap's fee {:?} base units of USDt, network fee {} sats \
         paid by SideSwap",
        draft.draft_id, draft.amount_sat, draft.asset_fee_sat, draft.fee_sat
    );

    let sent = core.liquid_confirm_send(draft.draft_id).await.expect("confirm");
    println!("sent: https://blockstream.info/liquidtestnet/tx/{}", sent.tx_id);
    let _ = std::fs::remove_dir_all(&dir);
}
