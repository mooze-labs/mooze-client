//! PayJoin through SideSwap (`mooze_core::sideswap::payjoin`): a Liquid
//! send of USDt or DePix whose network fee SideSwap pays with its L-BTC,
//! for a fee in the sent asset. For a wallet without L-BTC for the fee.
//!
//! Mobile only, like the `ops_*` and `sideshift_*` methods: not in
//! `for_each_app_method!`.
//!
//! [`App::liquid_prepare_payjoin_send`] builds the draft around a SideSwap
//! order. `liquid_confirm_send` and `liquid_confirm_pix_withdrawal` confirm
//! it as they confirm any draft, through SideSwap's `sign`.
//!
//! The send form builds a draft at each edit for its fee: the order and
//! the list of accepted assets are kept a while, so edits open no order
//! each. An order is dropped once a draft built on it is confirmed.

use std::collections::HashMap;
use std::str::FromStr;

use mooze_core::domain::{BroadcastResult, ChainId, SendDraft, SendRequest};
use mooze_core::ports::Clock;
use mooze_core::sideswap::payjoin::{AssetId, PayjoinClient, PayjoinRejectReason, StartResponse};
use mooze_core::store::operations::SendPurpose;
use tokio::sync::Mutex;

use super::wallets::load_mnemonic;
use super::{App, Inner};
use crate::convert::send_request;
use crate::dto::*;
use crate::{Platform, Result};

/// How long the list of accepted assets is kept.
const ACCEPTED_TTL_MS: u64 = 10 * 60 * 1000;

/// Least time left on a kept order to build another draft on it. Below it
/// a new order is asked for.
const ORDER_REUSE_MS: u64 = 60_000;

/// What PayJoin sends keep between calls.
#[derive(Default)]
pub(crate) struct PayjoinState {
    cache: Mutex<Cache>,
}

#[derive(Default)]
struct Cache {
    /// When the list was read, and the list.
    accepted: Option<(u64, Vec<AssetId>)>,
    orders: HashMap<AssetId, StartResponse>,
}

fn client<P: Platform>(inner: &Inner<P>, api_key: Option<String>) -> CoreResult<PayjoinClient<P::Http>> {
    PayjoinClient::for_network(inner.platform.http(), inner.network, api_key)
        .ok_or_else(|| mooze_core::Error::InvalidState("no PayJoin on this network".into()))
}

fn not_offered() -> mooze_core::Error {
    mooze_core::Error::PayjoinRejected { reason: PayjoinRejectReason::AssetNotOffered }
}

fn liquid_not_connected() -> mooze_core::Error {
    mooze_core::Error::InvalidState(format!("{} wallet not connected", ChainId::Liquid.as_str()))
}

/// SideSwap refused to sign (HTTP 400): an expired order, or a PSET it does
/// not take. Nothing was signed: a new review asks for a new order.
fn sign_error(e: mooze_core::Error) -> mooze_core::Error {
    match e {
        mooze_core::Error::Http { status: 400, body } => {
            mooze_core::Error::DraftStale { reason: format!("SideSwap refused the PayJoin: {body}") }
        }
        other => other,
    }
}

type CoreResult<T> = mooze_core::Result<T>;

/// An order whose fee is paid in `asset`: the kept one while it is fresh,
/// otherwise a new one. Refused when SideSwap takes no fee in `asset`.
async fn order_for<P: Platform>(
    inner: &Inner<P>,
    client: &PayjoinClient<P::Http>,
    asset: AssetId,
) -> CoreResult<StartResponse> {
    let now = inner.platform.clock().now_ms();
    // Held across the calls: two edits at once open one order.
    let mut cache = inner.payjoin.cache.lock().await;
    let accepted = match &cache.accepted {
        Some((at, list)) if now.saturating_sub(*at) < ACCEPTED_TTL_MS => list.clone(),
        _ => {
            let list = client.accepted_assets().await?;
            cache.accepted = Some((now, list.clone()));
            list
        }
    };
    if !accepted.contains(&asset) {
        return Err(not_offered());
    }
    if let Some(order) = cache.orders.get(&asset).filter(|o| o.expires_at >= now.saturating_add(ORDER_REUSE_MS)) {
        return Ok(order.clone());
    }
    let order = client.start(asset).await?;
    cache.orders.insert(asset, order.clone());
    Ok(order)
}

/// Builds `request`, a send of USDt or DePix, for review as a PayJoin (see
/// [`App::liquid_prepare_payjoin_send`]).
pub(crate) async fn prepare_payjoin_draft<P: Platform>(
    inner: &Inner<P>,
    request: &SendRequest,
    sideswap_api_key: Option<String>,
) -> CoreResult<SendDraft> {
    let asset = request.asset_id.as_deref().and_then(|a| AssetId::from_str(a).ok()).ok_or_else(not_offered)?;
    let client = client(inner, sideswap_api_key)?;
    let order = order_for(inner, &client, asset).await?;
    let mut guard = inner.liquid.lock().await;
    let w = guard.as_mut().ok_or_else(liquid_not_connected)?;
    w.prepare_payjoin_draft(request, &order).await
}

/// Confirms the PayJoin draft `draft_id` as a send for `purpose`, signed
/// with `mnemonic` (see [`App::liquid_confirm_payjoin`]).
pub(crate) async fn confirm_payjoin<P: Platform>(
    inner: &Inner<P>,
    draft_id: &str,
    mnemonic: &str,
    purpose: SendPurpose,
) -> CoreResult<BroadcastResult> {
    let pending = {
        let mut guard = inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(liquid_not_connected)?;
        w.begin_payjoin(draft_id).await?
    };
    // The order is spent: the next PayJoin asks for another one.
    if let Ok(asset) = AssetId::from_str(pending.asset_id()) {
        inner.payjoin.cache.lock().await.orders.remove(&asset);
    }
    let signed = client(inner, None)?.sign(pending.order_id(), pending.sideswap_pset()).await.map_err(sign_error)?;
    let mut guard = inner.liquid.lock().await;
    let w = guard.as_mut().ok_or_else(liquid_not_connected)?;
    w.finish_payjoin(pending, &signed, mnemonic, purpose).await
}

impl<P: Platform> App<P> {
    /// Builds `request`, a send of USDt or DePix, for review as a PayJoin:
    /// SideSwap's L-BTC pays the network fee and SideSwap takes a fee in the
    /// sent asset (`asset_fee_sat` of the draft). For a wallet without
    /// L-BTC for the fee. A drain sends the asset balance minus that fee.
    /// `sideswap_api_key` is the app's SideSwap key, if any.
    ///
    /// Confirm it with `liquid_confirm_send` or
    /// `liquid_confirm_pix_withdrawal`. Fails with `payjoin_rejected` when
    /// SideSwap takes no fee in the asset, its order fails the wallet's
    /// checks, its fee is above the cap, or the asset balance does not
    /// cover the amount and the fee.
    pub async fn liquid_prepare_payjoin_send(
        &self,
        request: SendRequestDto,
        sideswap_api_key: Option<String>,
    ) -> Result<SendDraftDto> {
        let request = send_request(&request, ChainId::Liquid);
        Ok((&prepare_payjoin_draft(&self.inner, &request, sideswap_api_key).await?).into())
    }

    /// Confirms the PayJoin draft `draft_id` as a send for `purpose`.
    ///
    /// The wallet is free while SideSwap signs; it checks its coins again
    /// before it signs. SideSwap refusing to sign fails with `draft_stale`:
    /// the user reviews again, on a new order.
    pub(crate) async fn liquid_confirm_payjoin(
        &self,
        draft_id: &str,
        purpose: SendPurpose,
    ) -> Result<BroadcastResultDto> {
        let mnemonic = load_mnemonic(&self.inner).await?;
        Ok((&confirm_payjoin(&self.inner, draft_id, &mnemonic, purpose).await?).into())
    }
}

#[cfg(test)]
mod tests {
    use mooze_core::ports::HttpMethod;
    use mooze_core::sideswap::payjoin::{PAYJOIN_TESTNET_URL, TESTNET_USDT_ASSET_ID};
    use mooze_core::testing::block_on;
    use serde_json::{json, Value};

    use super::*;
    use crate::testing::{test_config, TestPlatform, ABANDON};
    use crate::AppError;
    use crate::ErrorCode;

    /// The `start` reply of SideSwap's documentation, on testnet, with an
    /// expiry ten minutes after the test clock.
    fn documented_order() -> Value {
        json!({"start": {
            "order_id": "LAjQoEHG0vlGoHIXUXnH",
            "expires_at": 1_800_000_000_000u64 + 600_000,
            "price": 98367.0,
            "fixed_fee": 4000000,
            "fee_address": "tlq1qqdwnjna55cxyzvh46awtdzp6af4y7gn058swynwn5jgqa6expavaascw33nhdqc5nscm3rpd9kcy33k0fplgjzgykzj5d8r2w",
            "change_address": "tlq1qqd409fxgut7te3spyyn452xn8gcd90zy7tdkf5gtrt7xkwgkksz4qk3xezpzk2nsjydl5z0pqu8ft7uhp0l4wvfgdl2ewuahu",
            "utxos": [{
                "txid": "f3b3f73a502c3b6eff173e568f618c4f2cffb643b377f13ede0df479ff59b46b",
                "vout": 3,
                "script_pub_key": "0014788a4ebb27ae3fcd89bd754ac1aa90d68320977d",
                "asset_id": "144c654344aa716d6f3abcc1ca90e5641e4e2a7f633bc09fe3baf64585819a49",
                "value": 99442,
                "asset_bf": "4bb35575d219d8db6afcd2998b4f6d5c74cb583289caae2ab92a057215c1ac63",
                "value_bf": "89cc2b059166e72e2bdbdaee2d0e46f134630191e1129e248d1c63c6f950a42e",
                "asset_commitment": "0bd7d9b026878192f215ca3bf4326ca41818abd18d28e9a5958f7955938c0f112a",
                "value_commitment": "085649ac89fe748d90377198609b640421174c77e5a215e5127f84240a92cf87ee"
            }]
        }})
    }

    fn accepted(assets: &[&str]) -> Value {
        let list: Vec<Value> = assets.iter().map(|a| json!({"asset_id": a})).collect();
        json!({"accepted_assets": {"accepted_asset": list}})
    }

    /// A testnet app with its Liquid wallet open, holding no USDt.
    fn testnet_app() -> (App<TestPlatform>, TestPlatform) {
        let (plat, _exec) = TestPlatform::new();
        let config = AppConfig { network: NetworkDto::Testnet, ..test_config() };
        let app = block_on(App::open(config, plat.clone())).unwrap();
        plat.secure_insert("mnemonic_mainWallet", ABANDON);
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        (app, plat)
    }

    fn usdt_send() -> SendRequestDto {
        SendRequestDto {
            destination:
                "tlq1qqdwnjna55cxyzvh46awtdzp6af4y7gn058swynwn5jgqa6expavaascw33nhdqc5nscm3rpd9kcy33k0fplgjzgykzj5d8r2w"
                    .into(),
            amount_sat: 100_000_000,
            asset_id: Some(TESTNET_USDT_ASSET_ID.into()),
            fee_priority: FeePriorityDto::Medium,
            label: None,
            subtract_fee_from_amount: false,
            fee_rate_override_sat_per_vbyte: None,
            drain: false,
        }
    }

    fn payjoin_calls(plat: &TestPlatform) -> Vec<Value> {
        plat.http
            .requests()
            .iter()
            .filter(|r| r.url == PAYJOIN_TESTNET_URL)
            .map(|r| serde_json::from_slice(r.body.as_ref().unwrap()).unwrap())
            .collect()
    }

    #[test]
    fn edits_reuse_one_order_while_it_is_fresh() {
        let (app, plat) = testnet_app();
        plat.http.on_json(HttpMethod::Post, PAYJOIN_TESTNET_URL, 200, documented_order());
        plat.http.once_json(HttpMethod::Post, PAYJOIN_TESTNET_URL, 200, accepted(&[TESTNET_USDT_ASSET_ID]));
        let usdt = AssetId::from_str(TESTNET_USDT_ASSET_ID).unwrap();
        let c = client(&app.inner, Some("key-1".into())).unwrap();

        let first = block_on(order_for(&app.inner, &c, usdt)).unwrap();
        assert_eq!(first.order_id, "LAjQoEHG0vlGoHIXUXnH");
        let calls = payjoin_calls(&plat);
        assert_eq!(calls.len(), 2);
        assert!(calls[0].get("accepted_assets").is_some());
        assert_eq!(calls[1]["start"]["api_key"], "key-1");

        assert_eq!(block_on(order_for(&app.inner, &c, usdt)).unwrap(), first);
        assert_eq!(payjoin_calls(&plat).len(), 2, "the order and the list are kept");

        // A spent order is dropped: the next edit asks for a new one.
        block_on(app.inner.payjoin.cache.lock()).orders.remove(&usdt);
        block_on(order_for(&app.inner, &c, usdt)).unwrap();
        assert_eq!(payjoin_calls(&plat).len(), 3, "a new order, the same list");
    }

    #[test]
    fn an_asset_sideswap_takes_no_fee_in_opens_no_order() {
        let (app, plat) = testnet_app();
        plat.http.on_json(HttpMethod::Post, PAYJOIN_TESTNET_URL, 200, accepted(&[]));
        let e = block_on(app.liquid_prepare_payjoin_send(usdt_send(), None)).unwrap_err();
        assert_eq!(e.details.as_deref(), Some("payjoin_rejected"));
        assert_eq!(payjoin_calls(&plat).len(), 1, "no order for it");

        let mut lbtc = usdt_send();
        lbtc.asset_id = None;
        let e = block_on(app.liquid_prepare_payjoin_send(lbtc, None)).unwrap_err();
        assert_eq!(e.details.as_deref(), Some("payjoin_rejected"));
    }

    #[test]
    fn sideswap_refusing_to_sign_asks_for_a_new_review() {
        let refused = AppError::from(sign_error(mooze_core::Error::Http { status: 400, body: "order expired".into() }));
        assert_eq!((refused.code, refused.details.as_deref()), (ErrorCode::InvalidState, Some("draft_stale")));
        assert!(refused.message.contains("order expired"));
        let offline = AppError::from(sign_error(mooze_core::Error::Network("down".into())));
        assert_eq!(offline.code, ErrorCode::Network);
    }
}
