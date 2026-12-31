//! SideShift, reached through the Mooze backend: cross-chain sends and
//! swaps between the wallet's own chains. Only the live status of a
//! transfer is read from SideShift itself (`mooze_core::sideshift::live`).
//!
//! - Send: USDT-Liquid out, to one of the routes of
//!   `mooze_core::sideshift::ROUTES`, USDT or USDC. USDT is received on
//!   Liquid, never from another network.
//! - Swap: BTC on Bitcoin against USDT or DePix on Liquid, both ways, each
//!   side a wallet of the user (`mooze_core::sideshift::SwapPair`).
//!
//! Both share the store and the tracker: `sideshift_list`, `_restore` and
//! `_refresh_due` return sends and swaps.
//!
//! Mobile only, like the `ops_*` methods: not in `for_each_app_method!`.
//! Every error message starts with `sideshift <code>`, then `: detail` for
//! the logs; the hosts read the code and show their own text (see
//! `docs/SIDESHIFT_APP_CONTRACT.md`).
//!
//! The facade runs no timer: after `sideshift_restore`, the host calls
//! `sideshift_refresh_due` at `next_wakeup_ms`.

use std::sync::Arc;

use mooze_core::adapters::SessionTokens;
use mooze_core::domain::AppNetwork;
use mooze_core::ports::Clock;
use mooze_core::sideshift::{
    CrossChainError, CrossChainSend, LiveReader, OrderRefStore, ShiftReserve, SideshiftClient, SideshiftOrchestrator,
    SideshiftShift, SideshiftStore, SideshiftSwapper, SideshiftTracker, StableAsset, SwapOrder, SwapPair,
    TransferRecord, ROUTES,
};
use tokio::sync::Mutex;

use super::{auth, ApiClock, ApiHttp, App, Inner, SerializedSession};
use crate::dto::*;
use crate::glue::{CrossChainWalletPort, SwapWalletPort};
use crate::{AppError, ErrorCode, Platform, Result};

type Tokens<P> = SessionTokens<SerializedSession<P>>;
type Client<P> = SideshiftClient<ApiHttp<P>, Tokens<P>>;
type Orchestrator<P> = SideshiftOrchestrator<
    ApiHttp<P>,
    Tokens<P>,
    CrossChainWalletPort<P>,
    <P as Platform>::Kv,
    <P as Platform>::Secure,
    ApiClock<P>,
>;

type Swapper<P> = SideshiftSwapper<
    ApiHttp<P>,
    Tokens<P>,
    SwapWalletPort<P>,
    <P as Platform>::Kv,
    <P as Platform>::Secure,
    ApiClock<P>,
>;

/// Tracker of the unfinished transfers, and the lock that runs one send or
/// swap at a time.
#[derive(Default)]
pub(crate) struct SideshiftState {
    pub(crate) tracker: Mutex<SideshiftTracker>,
    send: Mutex<()>,
}

/// The facade error of a code: the message starts with `sideshift <code>`.
fn coded(code: &str, detail: &str) -> AppError {
    let kind = match code {
        // The only code after which the user must not try again.
        "outcome_unknown" => ErrorCode::Timeout,
        "invalid_address" | "invalid_input" | "pair_not_allowed" | "insufficient_funds" | "below_min" | "above_max" => {
            ErrorCode::InvalidInput
        }
        // Transport failures; a creation that timed out is `outcome_unknown`.
        "network" | "timeout" => ErrorCode::Network,
        "session" => ErrorCode::Session,
        _ => ErrorCode::Service,
    };
    let message = if detail.is_empty() { format!("sideshift {code}") } else { format!("sideshift {code}: {detail}") };
    AppError::new(kind, message)
}

fn sideshift_error(e: CrossChainError) -> AppError {
    coded(e.code(), &e.to_string())
}

/// A storage failure, or a wallet id that cannot be a key.
fn storage_error(e: mooze_core::Error) -> AppError {
    match e {
        mooze_core::Error::InvalidInput(detail) => coded("invalid_input", &detail),
        other => AppError { code: ErrorCode::Storage, ..coded("unexpected", &other.to_string()) },
    }
}

fn store<P: Platform>(inner: &Inner<P>, wallet_id: &str) -> SideshiftStore<P::Kv> {
    SideshiftStore::new(inner.platform.kv(), wallet_id)
}

/// Order references of the transfers of `wallet_id`, in the secure store.
fn orders<P: Platform>(inner: &Inner<P>, wallet_id: &str) -> OrderRefStore<P::Secure> {
    OrderRefStore::new(inner.platform.secure(), wallet_id)
}

/// The backend as reserve of the live status. The session is only needed
/// when it is asked: without one, a transfer is still followed at SideShift.
struct Reserve<'a, P: Platform>(&'a Arc<Inner<P>>);

impl<P: Platform> ShiftReserve for Reserve<'_, P> {
    async fn last_seen(&self, ids: &[String]) -> mooze_core::Result<Vec<SideshiftShift>> {
        let client = client(self.0).await.map_err(|e| mooze_core::Error::InvalidState(e.message))?;
        client.shifts(ids).await
    }
}

/// Client with the current session and base URL.
async fn client<P: Platform>(inner: &Arc<Inner<P>>) -> Result<Client<P>> {
    let auth = auth(inner).await.map_err(|e| coded("session", &e.message))?;
    Ok(SideshiftClient::new(inner.api_http(), SessionTokens(auth.session.clone()), inner.api_base_url()))
}

async fn orchestrator<P: Platform>(inner: &Arc<Inner<P>>) -> Result<Orchestrator<P>> {
    let client = client(inner).await?;
    let wallet = CrossChainWalletPort::new(inner);
    Ok(SideshiftOrchestrator::new(
        client,
        wallet,
        inner.platform.kv(),
        inner.platform.secure(),
        inner.api_clock(),
        inner.network,
    ))
}

async fn swapper<P: Platform>(inner: &Arc<Inner<P>>, sideswap_api_key: Option<String>) -> Result<Swapper<P>> {
    let client = client(inner).await?;
    let wallet = SwapWalletPort::new(inner, sideswap_api_key);
    Ok(SideshiftSwapper::new(
        client,
        wallet,
        inner.platform.kv(),
        inner.platform.secure(),
        inner.api_clock(),
        inner.network,
    ))
}

/// The pair of two swap assets, if the app offers it.
fn swap_pair(pair: SwapPairDto) -> Result<SwapPair> {
    SwapPair::new(pair.from.into(), pair.to.into()).ok_or_else(|| coded("not_available", "this swap is not offered"))
}

/// A transfer for a host, which counts down to its deadline on the clock
/// of the device.
fn dto<P: Platform>(inner: &Inner<P>, record: &TransferRecord) -> CrossChainTransferDto {
    let dto = CrossChainTransferDto::from(record);
    CrossChainTransferDto { expires_at_ms: dto.expires_at_ms.map(|ms| inner.server_time.on_device(ms)), ..dto }
}

fn dtos<P: Platform>(inner: &Inner<P>, records: &[TransferRecord]) -> Vec<CrossChainTransferDto> {
    records.iter().map(|r| dto(inner, r)).collect()
}

/// The asset of a coin and a network.
fn stable_asset(coin: StableCoinDto, network: StableNetworkDto) -> StableAsset {
    StableAsset::new(coin.into(), network.into())
}

impl<P: Platform> App<P> {
    /// Whether SideShift lets the user create transfers from where they are.
    /// False off mainnet, without asking.
    pub async fn sideshift_permissions(&self) -> Result<bool> {
        if self.inner.network != AppNetwork::Mainnet {
            return Ok(false);
        }
        orchestrator(&self.inner).await?.permissions().await.map_err(sideshift_error)
    }

    /// The routes the app offers, in display order: USDT on TRON, Solana,
    /// Ethereum, BNB Smart Chain, Optimism and Avalanche, then USDC on Base, Ethereum, Solana, Polygon, Arbitrum,
    /// Optimism, Avalanche and BNB Smart Chain.
    pub async fn sideshift_networks(&self) -> Result<Vec<CrossChainNetworkDto>> {
        Ok(ROUTES
            .into_iter()
            .map(|a| CrossChainNetworkDto {
                coin: a.coin.into(),
                network: a.network.into(),
                display_name: a.network.display_name().to_owned(),
                token_standard: a.token_standard().map(str::to_owned),
            })
            .collect())
    }

    /// Limits and rate of a send of USDT-Liquid as `coin` on `network`, in
    /// decimal USDT. `amount` is a decimal deposit amount; without it
    /// SideShift assumes 500 USD.
    pub async fn sideshift_pair(
        &self,
        coin: StableCoinDto,
        network: StableNetworkDto,
        amount: Option<String>,
    ) -> Result<CrossChainPairDto> {
        let orchestrator = orchestrator(&self.inner).await?;
        let pair = orchestrator.pair(stable_asset(coin, network), amount.as_deref()).await;
        let pair = pair.map_err(sideshift_error)?;
        Ok(CrossChainPairDto { min: pair.min, max: pair.max, rate: pair.rate })
    }

    /// A fixed-rate quote to send `amount_units` of USDT-Liquid as `coin`
    /// on `network`, with the estimated L-BTC fee of the Liquid send.
    /// Creates nothing.
    pub async fn sideshift_send_quote(
        &self,
        coin: StableCoinDto,
        network: StableNetworkDto,
        amount_units: u64,
    ) -> Result<CrossChainQuoteDto> {
        let orchestrator = orchestrator(&self.inner).await?;
        let q = orchestrator.quote(stable_asset(coin, network), amount_units).await.map_err(sideshift_error)?;
        Ok(CrossChainQuoteDto {
            quote_id: q.quote_id,
            coin: q.asset.coin.into(),
            network: q.asset.network.into(),
            deposit_units: q.deposit_units,
            settle_amount: q.settle_amount,
            rate: q.rate,
            expires_at_ms: self.inner.server_time.on_device(q.expires_at_ms),
            fee_estimate_sat: q.fee_estimate_sat,
            missing_fee_sat: q.missing_fee_sat,
        })
    }

    /// Creates the fixed shift of a confirmed quote, checks it, records it
    /// and pays its deposit from the Liquid wallet, then tracks it.
    ///
    /// A broadcast without an answer is `Ok` with `outcome_unknown`: the
    /// transfer is tracked as funded and must never be paid again. A shift
    /// creation without an answer fails with `sideshift outcome_unknown`;
    /// nothing was paid. A failure after the shift was recorded leaves it
    /// unfunded: it waits for a deposit, then expires.
    pub async fn sideshift_send_execute(
        &self,
        wallet_id: String,
        request: CrossChainSendRequestDto,
    ) -> Result<CrossChainSendResultDto> {
        let inner = &self.inner;
        let orchestrator = orchestrator(inner).await?;
        let send = CrossChainSend {
            quote_id: request.quote_id,
            asset: stable_asset(request.coin, request.network),
            destination: request.destination,
            deposit_units: request.deposit_units,
            max_fee_sat: request.max_fee_sat,
        };
        let executed = {
            // A second confirmation waits for the first: the journal then
            // sees its deposit.
            let _one_at_a_time = inner.sideshift.send.lock().await;
            orchestrator.execute(&wallet_id, &send).await
        };
        let now = inner.api_clock().now_ms();
        let mut tracker = inner.sideshift.tracker.lock().await;
        // Whatever happened, a recorded shift is followed until it ends.
        let _ = tracker.restore_from(&store(inner, &wallet_id), now).await;
        let ex = executed.map_err(sideshift_error)?;
        tracker.track(&ex.record.shift, now);
        Ok(CrossChainSendResultDto {
            transfer: dto(inner, &ex.record),
            txid: ex.txid,
            outcome_unknown: ex.outcome_unknown,
        })
    }

    /// Limits and rate of a swap pair, in base units of the asset given.
    pub async fn sideshift_swap_limits(&self, pair: SwapPairDto) -> Result<SwapLimitsDto> {
        let pair = swap_pair(pair)?;
        let limits = swapper(&self.inner, None).await?.limits(pair).await.map_err(sideshift_error)?;
        Ok(SwapLimitsDto { min_units: limits.min_units, max_units: limits.max_units, rate: limits.rate })
    }

    /// The largest amount the wallet can give in `pair`, the deposit's fees
    /// aside: the Bitcoin fee at the deposit rate, or the PayJoin fee of a
    /// Liquid wallet without L-BTC. `sideswap_api_key` is the app's SideSwap
    /// key, for a PayJoin.
    pub async fn sideshift_swap_max(&self, pair: SwapPairDto, sideswap_api_key: Option<String>) -> Result<u64> {
        let pair = swap_pair(pair)?;
        swapper(&self.inner, sideswap_api_key).await?.max_deposit(pair).await.map_err(sideshift_error)
    }

    /// A fixed-rate quote to give `deposit_units` in `pair`, with what the
    /// deposit costs. Creates nothing.
    pub async fn sideshift_swap_quote(
        &self,
        pair: SwapPairDto,
        deposit_units: u64,
        sideswap_api_key: Option<String>,
    ) -> Result<SwapQuoteDto> {
        let swap = swap_pair(pair)?;
        let q =
            swapper(&self.inner, sideswap_api_key).await?.quote(swap, deposit_units).await.map_err(sideshift_error)?;
        let mut dto = SwapQuoteDto {
            quote_id: q.quote_id,
            pair: q.pair.into(),
            deposit_units: q.deposit_units,
            settle_units: q.settle_units,
            rate: q.rate,
            expires_at_ms: self.inner.server_time.on_device(q.expires_at_ms),
            network_fee_sat: 0,
            asset_fee_units: None,
            fee_rate_sat_per_vbyte: None,
        };
        dto.fee(q.fee);
        Ok(dto)
    }

    /// Creates the fixed shift of a confirmed swap quote, checks it, records
    /// it and pays its deposit from the wallet of departure, then tracks it.
    ///
    /// Same outcomes as `sideshift_send_execute`: a broadcast without an
    /// answer is `Ok` with `outcome_unknown`; a shift creation without an
    /// answer fails with `sideshift outcome_unknown`, nothing paid.
    pub async fn sideshift_swap_execute(
        &self,
        wallet_id: String,
        order: SwapOrderDto,
        sideswap_api_key: Option<String>,
    ) -> Result<SwapExecutionDto> {
        let inner = &self.inner;
        let swapper = swapper(inner, sideswap_api_key).await?;
        let order = SwapOrder {
            quote_id: order.quote_id,
            pair: swap_pair(order.pair)?,
            deposit_units: order.deposit_units,
            settle_units: order.settle_units,
            fee_rate_sat_per_vbyte: order.fee_rate_sat_per_vbyte,
            max_network_fee_sat: order.max_network_fee_sat,
            max_asset_fee_units: order.max_asset_fee_units,
        };
        let executed = {
            // One deposit at a time: the journal then sees the first one.
            let _one_at_a_time = inner.sideshift.send.lock().await;
            swapper.execute(&wallet_id, &order).await
        };
        let now = inner.api_clock().now_ms();
        let mut tracker = inner.sideshift.tracker.lock().await;
        // Whatever happened, a recorded shift is followed until it ends.
        let _ = tracker.restore_from(&store(inner, &wallet_id), now).await;
        let ex = executed.map_err(sideshift_error)?;
        tracker.track(&ex.record.shift, now);
        Ok(SwapExecutionDto {
            transfer: dto(inner, &ex.record),
            txid: ex.txid,
            outcome_unknown: ex.outcome_unknown,
            network_fee_sat: ex.fee.network_fee_sat,
            asset_fee_units: ex.fee.asset_fee_units,
        })
    }

    /// Stored transfers of `wallet_id`, most recent first.
    pub async fn sideshift_list(&self, wallet_id: String) -> Result<Vec<CrossChainTransferDto>> {
        let records = store(&self.inner, &wallet_id).list().await.map_err(storage_error)?;
        Ok(dtos(&self.inner, &records))
    }

    /// One stored transfer.
    pub async fn sideshift_get(&self, wallet_id: String, transfer_id: String) -> Result<Option<CrossChainTransferDto>> {
        let record = store(&self.inner, &wallet_id).get(&transfer_id).await.map_err(storage_error)?;
        Ok(record.as_ref().map(|r| dto(&self.inner, r)))
    }

    /// Resumes tracking of the unfinished transfers of `wallet_id`; they are
    /// due at once. Idempotent. Returns every stored transfer, most recent
    /// first.
    pub async fn sideshift_restore(&self, wallet_id: String) -> Result<Vec<CrossChainTransferDto>> {
        let inner = &self.inner;
        let store = store(inner, &wallet_id);
        let now = inner.api_clock().now_ms();
        inner.sideshift.tracker.lock().await.restore_from(&store, now).await.map_err(storage_error)?;
        // What ended while the app was closed needs its order no more.
        let _ = orders(inner, &wallet_id).prune(&store, now).await;
        Ok(dtos(inner, &store.list().await.map_err(storage_error)?))
    }

    /// Reads the live status of the tracked transfers whose time has come
    /// and stores what changed. A phase never goes back. When neither
    /// SideShift nor the backend answers, they only wait longer.
    pub async fn sideshift_refresh_due(&self, wallet_id: String) -> Result<CrossChainRefreshDto> {
        let inner = &self.inner;
        let store = store(inner, &wallet_id);
        let now = inner.api_clock().now_ms();
        let (changed, next_wakeup_ms) = {
            let mut tracker = inner.sideshift.tracker.lock().await;
            let live = LiveReader::new(inner.platform.http());
            let orders = orders(inner, &wallet_id);
            let changed = tracker.refresh(&live, &Reserve(inner), &orders, &store, now).await.changed;
            (changed, tracker.next_wakeup_ms())
        };
        let transfers = store.list().await.map_err(storage_error)?;
        Ok(CrossChainRefreshDto {
            transfers: dtos(inner, &transfers),
            changed: changed.iter().map(|r| r.id.clone()).collect(),
            finished: changed.iter().filter(|r| r.phase.is_terminal()).map(|r| dto(inner, r)).collect(),
            next_wakeup_ms: next_wakeup_ms.map(|ms| inner.server_time.on_device(ms)),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::glue::cross_chain_op;
    use crate::testing::{open_test_app, TestPlatform, ABANDON, JWT_1};
    use mooze_core::api::DEFAULT_BASE_URL;
    use mooze_core::ports::{HttpMethod, KvStore};
    use mooze_core::sideshift::{OrderRef, StableNetwork, ORDER_REF_PREFIX, PUBLIC_SHIFTS_URL};
    use mooze_core::store::operations::{OperationJournal, OperationSummary, SendPurpose};
    use mooze_core::testing::block_on;
    use serde_json::{json, Value};

    const TRON: &str = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t";
    const ID: &str = "6f1c3a4e-1b2c-4d5e-8f90-123456789abc";

    fn url(path: &str) -> String {
        format!("{DEFAULT_BASE_URL}{path}")
    }

    fn ok(data: Value) -> Value {
        json!({"data": data, "error": null})
    }

    /// An app with a session and the Liquid wallet open.
    fn signed_in() -> (App<TestPlatform>, TestPlatform) {
        let (app, plat) = open_test_app();
        plat.secure_insert("mnemonic_mainWallet", ABANDON);
        plat.secure_insert("jwt", JWT_1);
        plat.secure_insert("refresh_token", "rt");
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        (app, plat)
    }

    /// A fixed shift of 100.5 USDT-Liquid to TRON as the backend returns it.
    fn send_shift(status: &str) -> Value {
        json!({
            "id": ID, "provider_id": "c3a4e1b2c4d5", "type": "fixed", "status": status, "quote_id": "q-1",
            "deposit_coin": "USDT", "deposit_network": "liquid", "settle_coin": "USDT", "settle_network": "tron",
            "settle_address": TRON, "refund_address": "lq1-own", "deposit_address": "lq1-deposit",
            "deposit_memo": null, "deposit_amount": "100.5", "settle_amount": "96.2",
            "expires_at": "2027-01-15T08:15:00Z", "order_url": "https://sideshift.ai/orders/c3a4e1b2c4d5",
            "created_at": "2027-01-15T08:00:00Z", "updated_at": "2027-01-15T08:00:00Z"
        })
    }

    /// SideShift id of [`send_shift`].
    const ORDER: &str = "c3a4e1b2c4d5";

    /// SideShift answers `status` for the send, live: camelCase, no envelope,
    /// and an address that is not the one that was paid.
    fn live(plat: &TestPlatform, status: &str) {
        plat.http.on_json(
            HttpMethod::Get,
            &format!("{PUBLIC_SHIFTS_URL}/{ORDER}"),
            200,
            json!({"id": ORDER, "type": "fixed", "status": status, "depositAddress": "lq1-other",
                   "settleAddress": TRON, "depositAmount": "100.5", "settleAmount": "96.2", "settleHash": "settle-1"}),
        );
    }

    /// The backend answers `status` for the send.
    fn backend(plat: &TestPlatform, status: &str) {
        let list = url(&format!("/sideshift/shifts?ids={ID}"));
        plat.http.on_json(HttpMethod::Get, &list, 200, ok(json!([send_shift(status)])));
    }

    fn stored_order(plat: &TestPlatform) -> Option<String> {
        plat.secure_get(&format!("{ORDER_REF_PREFIX}w1/{ID}"))
    }

    /// A send to TRON recorded in the store of `w1` with its order
    /// reference, as the orchestrator records it before the wallet pays: the
    /// facade follows it from there.
    fn stored_send(plat: &TestPlatform) -> TransferRecord {
        let shift: SideshiftShift = serde_json::from_value(send_shift("waiting")).unwrap();
        let record = TransferRecord::new(
            "w1",
            StableAsset::usdt(StableNetwork::Tron),
            TRON,
            Some("lq1-own".into()),
            Some(10_050_000_000),
            shift,
            plat.clock.now_ms(),
        );
        let orders = OrderRefStore::new(plat.secure.clone(), "w1");
        block_on(orders.save(ID, &OrderRef::new(ORDER).unwrap())).unwrap();
        block_on(SideshiftStore::new(plat.kv.clone(), "w1").create(record)).unwrap()
    }

    fn code(e: &AppError) -> &str {
        let rest = e.message.strip_prefix("sideshift ").unwrap_or_else(|| panic!("{}", e.message));
        rest.split(':').next().unwrap()
    }

    #[test]
    fn the_routes_are_usdt_then_usdc_in_display_order() {
        use StableCoinDto::{Usdc, Usdt};
        use StableNetworkDto as N;
        let (app, _plat) = open_test_app();
        let networks = block_on(app.sideshift_networks()).unwrap();
        let view: Vec<_> = networks
            .iter()
            .map(|n| (n.coin, n.network, n.display_name.as_str(), n.token_standard.as_deref()))
            .collect();
        assert_eq!(
            view,
            [
                (Usdt, N::Tron, "TRON", Some("TRC-20")),
                (Usdt, N::Solana, "Solana", Some("SPL")),
                (Usdt, N::Ethereum, "Ethereum", Some("ERC-20")),
                (Usdt, N::Bsc, "BNB", Some("BEP-20")),
                (Usdt, N::Optimism, "Optimism", None),
                (Usdt, N::Avalanche, "Avalanche", None),
                (Usdc, N::Base, "Base", None),
                (Usdc, N::Ethereum, "Ethereum", Some("ERC-20")),
                (Usdc, N::Solana, "Solana", Some("SPL")),
                (Usdc, N::Polygon, "Polygon", None),
                (Usdc, N::Arbitrum, "Arbitrum", None),
                (Usdc, N::Optimism, "Optimism", None),
                (Usdc, N::Avalanche, "Avalanche", None),
                (Usdc, N::Bsc, "BNB", Some("BEP-20")),
            ]
        );
    }

    #[test]
    fn a_route_outside_the_list_asks_nothing() {
        let (app, plat) = signed_in();
        let e = block_on(app.sideshift_send_quote(StableCoinDto::Usdt, StableNetworkDto::Base, 1)).unwrap_err();
        assert_eq!(code(&e), "not_available");
        let e = block_on(app.sideshift_pair(StableCoinDto::Usdc, StableNetworkDto::Liquid, None)).unwrap_err();
        assert_eq!(code(&e), "not_available");
        let e = block_on(app.sideshift_pair(StableCoinDto::Usdc, StableNetworkDto::Tron, None)).unwrap_err();
        assert_eq!(code(&e), "not_available");
        assert!(plat.http.requests().is_empty(), "nothing asked");
    }

    #[test]
    fn the_pair_asks_for_a_send_from_usdt_liquid() {
        let (app, plat) = signed_in();
        let pair = json!({"min": "20", "max": "60000", "rate": "0.99", "depositCoin": "USDT", "settleCoin": "USDC",
                          "depositNetwork": "liquid", "settleNetwork": "base"});
        plat.http.on_json(HttpMethod::Get, &url("/sideshift/pair/usdt-liquid/usdc-base?amount=50"), 200, ok(pair));
        let got = block_on(app.sideshift_pair(StableCoinDto::Usdc, StableNetworkDto::Base, Some("50".into()))).unwrap();
        assert_eq!((got.min.as_str(), got.max.as_str(), got.rate.as_str()), ("20", "60000", "0.99"));
    }

    #[test]
    fn a_swap_pair_outside_the_four_asks_nothing() {
        let (app, plat) = signed_in();
        let usdt_depix = SwapPairDto { from: SwapAssetDto::Usdt, to: SwapAssetDto::Depix };
        let e = block_on(app.sideshift_swap_limits(usdt_depix)).unwrap_err();
        assert_eq!(code(&e), "not_available");
        let btc_btc = SwapPairDto { from: SwapAssetDto::Btc, to: SwapAssetDto::Btc };
        let e = block_on(app.sideshift_swap_quote(btc_btc, 1, None)).unwrap_err();
        assert_eq!(code(&e), "not_available");
        assert!(plat.http.requests().is_empty(), "nothing asked");
    }

    #[test]
    fn swap_limits_ask_for_the_pair_of_the_two_chains() {
        let (app, plat) = signed_in();
        let pair = json!({"min": "5", "max": "60000", "rate": "0.0000203", "depositCoin": "USDT", "settleCoin": "BTC",
                          "depositNetwork": "liquid", "settleNetwork": "bitcoin"});
        plat.http.on_json(HttpMethod::Get, &url("/sideshift/pair/usdt-liquid/btc-bitcoin"), 200, ok(pair));
        let usdt_btc = SwapPairDto { from: SwapAssetDto::Usdt, to: SwapAssetDto::Btc };
        let got = block_on(app.sideshift_swap_limits(usdt_btc)).unwrap();
        assert_eq!((got.min_units, got.max_units), (500_000_000, 6_000_000_000_000));
    }

    #[test]
    fn a_send_is_followed_until_it_ends() {
        let (app, plat) = signed_in();
        stored_send(&plat);

        let restored = block_on(app.sideshift_restore("w1".into())).unwrap();
        let created = &restored[0];
        assert_eq!(created.id, ID);
        assert_eq!(
            (created.coin, created.network, created.swap),
            (Some(StableCoinDto::Usdt), Some(StableNetworkDto::Tron), None)
        );
        assert_eq!((created.phase, created.is_terminal), (TransferPhaseDto::AwaitingDeposit, false));
        assert_eq!(created.counterparty_address, TRON);
        assert_eq!(created.refund_address.as_deref(), Some("lq1-own"));
        assert_eq!(created.amount_units, Some(10_050_000_000), "what the wallet pays");
        assert_eq!(created.expires_at_ms, Some(1_800_000_000_000 + 15 * 60_000));

        // Due at once. The backend saw the shift at its creation only.
        backend(&plat, "waiting");
        live(&plat, "settled");
        let refresh = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert_eq!(refresh.changed, [ID]);
        assert_eq!(refresh.finished.len(), 1);
        let done = &refresh.finished[0];
        assert_eq!(
            (done.phase, done.is_terminal, done.status.as_str()),
            (TransferPhaseDto::Completed, true, "settled")
        );
        assert_eq!(done.amount_units, Some(10_050_000_000));
        assert_eq!(refresh.next_wakeup_ms, None);
        assert_eq!(refresh.transfers, std::slice::from_ref(done));

        // Nothing left to poll: no request.
        let sent = plat.http.requests().len();
        let again = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert!(again.changed.is_empty());
        assert_eq!(plat.http.requests().len(), sent);
        assert_eq!(block_on(app.sideshift_get("w1".into(), ID.into())).unwrap().as_ref(), Some(done));
        assert_eq!(block_on(app.sideshift_list("w2".into())).unwrap(), []);

        // The backend was not asked, and SideShift was told nothing of the user.
        let read = plat.http.last_request().unwrap();
        assert_eq!((sent, read.url), (1, format!("{PUBLIC_SHIFTS_URL}/{ORDER}")));
        assert_eq!(read.headers.keys().collect::<Vec<_>>(), ["Accept"]);

        // The order reference never reaches the plain store, and leaves the
        // secure one with the end of the transfer.
        assert_eq!(stored_order(&plat), None);
        let keys = block_on(plat.kv.list_keys("sideshift/")).unwrap();
        assert_eq!(keys, [format!("sideshift/w1/{ID}")]);
        let raw = String::from_utf8(block_on(plat.kv.get(&keys[0])).unwrap().unwrap()).unwrap();
        assert!(!raw.contains("c3a4e1b2c4d5"), "{raw}");
    }

    #[test]
    fn restore_resumes_unfinished_transfers_once() {
        let (_app, plat) = signed_in();
        stored_send(&plat);

        // A new app over the same storage: nothing tracked until restored.
        let app2 = block_on(App::open(crate::testing::test_config(), plat.clone())).unwrap();
        live(&plat, "pending");
        assert_eq!(block_on(app2.sideshift_refresh_due("w1".into())).unwrap().next_wakeup_ms, None);
        let restored = block_on(app2.sideshift_restore("w1".into())).unwrap();
        assert_eq!(restored.len(), 1);
        block_on(app2.sideshift_restore("w1".into())).unwrap();
        let refresh = block_on(app2.sideshift_refresh_due("w1".into())).unwrap();
        assert_eq!(refresh.transfers[0].phase, TransferPhaseDto::DepositDetected);
        assert_eq!(refresh.next_wakeup_ms, Some(1_800_000_000_000 + 15_000));
        assert_eq!(plat.http.requests().len(), 1, "restored once, polled once");
        assert!(stored_order(&plat).is_some());
    }

    #[test]
    fn a_transfer_is_followed_without_a_session() {
        // No mnemonic and no token: the backend cannot be asked.
        let (app, plat) = open_test_app();
        stored_send(&plat);
        block_on(app.sideshift_restore("w1".into())).unwrap();
        live(&plat, "processing");
        let refresh = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert_eq!(refresh.transfers[0].phase, TransferPhaseDto::Processing);

        // SideShift is down too: the last status stays, and it is asked again.
        plat.http.on_error(
            HttpMethod::Get,
            &format!("{PUBLIC_SHIFTS_URL}/{ORDER}"),
            mooze_core::Error::Network("down".into()),
        );
        plat.clock.advance(15_000);
        let refresh = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert!(refresh.changed.is_empty());
        assert_eq!(refresh.transfers[0].phase, TransferPhaseDto::Processing);
        assert_eq!(refresh.next_wakeup_ms, Some(plat.clock.now_ms() + 30_000));
    }

    #[test]
    fn the_backend_answers_when_sideshift_does_not() {
        let (app, plat) = signed_in();
        stored_send(&plat);
        block_on(app.sideshift_restore("w1".into())).unwrap();
        // SideShift has no route here: 404. The backend knows more.
        backend(&plat, "pending");
        let refresh = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert_eq!(refresh.changed, [ID]);
        assert_eq!(refresh.transfers[0].phase, TransferPhaseDto::DepositDetected);
        assert_eq!(refresh.next_wakeup_ms, Some(plat.clock.now_ms() + 30_000), "twice the interval");
    }

    /// 2027-01-15T08:00:00Z, the hour of the backend in these tests.
    const NOW: u64 = 1_800_000_000_000;
    const NOW_HEADER: (&str, &str) = ("date", "Fri, 15 Jan 2027 08:00:00 GMT");
    const HOUR: u64 = 60 * 60_000;

    #[test]
    fn a_device_clock_ahead_does_not_expire_a_new_quote() {
        // A session and no Liquid wallet, which is asked after the deadline.
        let (app, plat) = open_test_app();
        plat.secure_insert("mnemonic_mainWallet", ABANDON);
        plat.secure_insert("jwt", JWT_1);
        plat.secure_insert("refresh_token", "rt");
        plat.clock.set(NOW + HOUR);
        let quote = json!({"id": "q-1", "createdAt": "2027-01-15T08:00:00Z", "expiresAt": "2027-01-15T08:15:00Z",
                           "depositCoin": "USDT", "settleCoin": "USDT", "depositNetwork": "liquid",
                           "settleNetwork": "tron", "depositAmount": "100.5", "settleAmount": "96.2",
                           "rate": "0.957"});
        let quoted = |headers: &[(&str, &str)]| {
            plat.http.once_response(HttpMethod::Post, &url("/sideshift/quotes"), 200, headers, ok(quote.clone()));
            let quote = app.sideshift_send_quote(StableCoinDto::Usdt, StableNetworkDto::Tron, 10_050_000_000);
            code(&block_on(quote).unwrap_err()).to_owned()
        };
        assert_eq!(quoted(&[]), "quote_expired", "nothing tells the right time");
        assert_eq!(quoted(&[NOW_HEADER]), "not_connected", "the quote is good");
    }

    #[test]
    fn a_device_clock_ahead_gets_its_deadlines_on_its_own_time() {
        let (app, plat) = signed_in();
        plat.clock.set(NOW + HOUR);
        plat.http.once_response(HttpMethod::Get, &url("/users/me"), 200, &[NOW_HEADER], ok(json!({})));
        block_on(app.api_request(HttpMethodDto::Get, "/users/me".into(), None)).unwrap();
        stored_send(&plat);

        let on_time = |ms: u64, expected: u64| assert!(ms.abs_diff(expected) <= 600, "{ms} is not {expected}");
        let restored = block_on(app.sideshift_restore("w1".into())).unwrap();
        on_time(restored[0].expires_at_ms.unwrap(), NOW + HOUR + 15 * 60_000);
        let one = block_on(app.sideshift_get("w1".into(), ID.into())).unwrap().unwrap();
        assert_eq!(one.expires_at_ms, restored[0].expires_at_ms);

        // Waiting for the deposit, an hour after its deadline by the device
        // clock: still followed, and asked again in 30 s of the device clock.
        live(&plat, "waiting");
        let refresh = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert_eq!(refresh.transfers[0].expires_at_ms, restored[0].expires_at_ms);
        assert_eq!(refresh.next_wakeup_ms, Some(plat.clock.now_ms() + 30_000));
    }

    #[test]
    fn restore_forgets_the_order_of_a_transfer_that_ended() {
        let (app, plat) = open_test_app();
        stored_send(&plat);
        let store = SideshiftStore::new(plat.kv.clone(), "w1");
        let settled: SideshiftShift = serde_json::from_value(send_shift("settled")).unwrap();
        block_on(store.apply(settled, plat.clock.now_ms())).unwrap();
        assert!(stored_order(&plat).is_some());
        block_on(app.sideshift_restore("w1".into())).unwrap();
        assert_eq!(stored_order(&plat), None);
    }

    #[test]
    fn errors_carry_the_code_the_hosts_read() {
        // Off mainnet: no permission, nothing asked; a send is not available.
        let (plat, _exec) = TestPlatform::new();
        let config = AppConfig { network: NetworkDto::Testnet, ..crate::testing::test_config() };
        let testnet = block_on(App::open(config, plat.clone())).unwrap();
        assert!(!block_on(testnet.sideshift_permissions()).unwrap());
        let request = CrossChainSendRequestDto {
            quote_id: "q-1".into(),
            coin: StableCoinDto::Usdt,
            network: StableNetworkDto::Tron,
            destination: TRON.into(),
            deposit_units: 10_050_000_000,
            max_fee_sat: 400,
        };
        let e = block_on(testnet.sideshift_send_execute("w1".into(), request.clone())).unwrap_err();
        assert_eq!(code(&e), "not_available");
        let order = SwapOrderDto {
            quote_id: "q-1".into(),
            pair: SwapPairDto { from: SwapAssetDto::Btc, to: SwapAssetDto::Usdt },
            deposit_units: 100_000,
            settle_units: 9_512_000_000,
            fee_rate_sat_per_vbyte: Some(10),
            max_network_fee_sat: 1_500,
            max_asset_fee_units: 0,
        };
        let e = block_on(testnet.sideshift_swap_execute("w1".into(), order, None)).unwrap_err();
        assert_eq!(code(&e), "not_available");
        assert!(plat.http.requests().is_empty());

        // No Liquid wallet: nothing is created.
        let (app, plat) = open_test_app();
        plat.secure_insert("jwt", JWT_1);
        let e = block_on(app.sideshift_send_execute("w1".into(), request.clone())).unwrap_err();
        assert_eq!(code(&e), "not_connected");
        assert!(plat.http.requests().is_empty());

        // An unknown cross-chain deposit blocks the next one.
        let journal = OperationJournal::new(plat.kv.clone(), plat.clock.clone());
        let summary = OperationSummary { destination: "lq1".into(), asset_id: None, amount_sat: 1, fee_sat: 1 };
        let op = block_on(journal.begin_liquid_send(SendPurpose::CrossChain, summary)).unwrap();
        block_on(journal.record_signed(&op.local_id, "tx", vec!["p:0".into()], "00".into())).unwrap();
        let e = block_on(app.sideshift_send_execute("w1".into(), request.clone())).unwrap_err();
        assert_eq!(code(&e), "operation_pending");
        let blocking = block_on(app.ops_blocking(ChainDto::Liquid, SpendKindDto::CrossChain)).unwrap().unwrap();
        assert_eq!(blocking.blocks, [SpendKindDto::CrossChain]);
        assert!(block_on(app.ops_blocking(ChainDto::Liquid, SpendKindDto::Send)).unwrap().is_none());

        // Backend refusals keep their family; an unknown creation is a timeout.
        let (app, plat) = signed_in();
        plat.http.on_json(
            HttpMethod::Post,
            &url("/sideshift/shifts"),
            503,
            json!({"data": null, "error": "Shift outcome is unknown; do not send funds and try again later"}),
        );
        let e = block_on(app.sideshift_send_execute("w1".into(), request)).unwrap_err();
        assert_eq!((code(&e), e.code), ("outcome_unknown", ErrorCode::Timeout));
        assert!(block_on(app.sideshift_list("w1".into())).unwrap().is_empty(), "nothing recorded");
        plat.http.on_json(
            HttpMethod::Get,
            &url("/sideshift/permissions"),
            403,
            json!({"data": null, "error": "SideShift does not allow shifts from this location"}),
        );
        let e = block_on(app.sideshift_permissions()).unwrap_err();
        assert_eq!(code(&e), "region_blocked");

        // A refusal with a code: the hosts read the number in the message.
        plat.http.on_json(
            HttpMethod::Get,
            &url("/sideshift/pair/usdt-liquid/usdt-tron"),
            400,
            json!({"data": null, "error": "Amount below the minimum deposit", "code": "below_min", "limit": "24.12"}),
        );
        let e = block_on(app.sideshift_pair(StableCoinDto::Usdt, StableNetworkDto::Tron, None)).unwrap_err();
        assert_eq!((code(&e), e.code), ("below_min", ErrorCode::InvalidInput));
        assert!(e.message.starts_with("sideshift below_min: limit=24.12; "), "{}", e.message);
        let e = block_on(app.sideshift_list("a/b".into())).unwrap_err();
        assert_eq!((code(&e), e.code), ("invalid_input", ErrorCode::InvalidInput));
    }

    #[test]
    fn the_journal_names_the_deposit_of_its_shift() {
        let (app, plat) = open_test_app();
        let journal = OperationJournal::new(plat.kv.clone(), plat.clock.clone());
        let summary = |destination: &str| OperationSummary {
            destination: destination.into(),
            asset_id: None,
            amount_sat: 1,
            fee_sat: 1,
        };
        block_on(journal.begin_liquid_send(SendPurpose::Payment, summary("lq1-a"))).unwrap();
        block_on(journal.begin_liquid_send(SendPurpose::CrossChain, summary("lq1-b"))).unwrap();
        let ours = block_on(journal.begin_liquid_send(SendPurpose::CrossChain, summary("lq1-a"))).unwrap();
        let now = plat.clock.now_ms();
        let found = block_on(cross_chain_op(&app.inner, "lq1-a", now)).unwrap();
        assert_eq!(found.local_id, ours.local_id);
        assert!(block_on(cross_chain_op(&app.inner, "lq1-a", now + 1)).is_none(), "an older send is not this one");
        assert!(block_on(cross_chain_op(&app.inner, "lq1-c", 0)).is_none());
    }

    #[test]
    fn forgetting_the_wallet_stops_the_tracking_and_deletes_the_transfers() {
        let (app, plat) = signed_in();
        stored_send(&plat);
        block_on(app.sideshift_restore("w1".into())).unwrap();
        block_on(app.secure_delete("mnemonic_mainWallet".into())).unwrap();
        assert!(stored_order(&plat).is_some());

        block_on(app.wallet_forget()).unwrap();

        assert_eq!(stored_order(&plat), None);

        assert!(block_on(app.sideshift_list("w1".into())).unwrap().is_empty());
        let refresh = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert_eq!(refresh.next_wakeup_ms, None, "nothing tracked");
    }
}
