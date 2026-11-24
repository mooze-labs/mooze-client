//! SideSwap asset swaps and Bitcoin <-> Liquid pegs.
//!
//! One WebSocket serves swaps and pegs. Server pushes reach the hosts as
//! `AppEvent::SideSwap` while the driver runs (`sideswap_start_events`).
//! Peg status is polled: call `peg_refresh_due` at `next_wakeup_ms`, or
//! let the runtime do it.

use std::sync::Arc;

use mooze_core::peg::{KvPegStore, PegError, PegOrchestrator, PegRepository};
use mooze_core::ports::Clock;
use mooze_core::sideswap::protocol::sideswap_default_url;
use mooze_core::sideswap::swap::StartQuoteOutcome;
use mooze_core::sideswap::{SideSwapClient, SwapService};

use super::{App, Inner};
use crate::dto::*;
use crate::events::AppEvent;
use crate::glue::{Emit, LiquidPort, Swap, WalletPegPort};
use crate::{AppError, ErrorCode, Platform, Result};

fn not_connected() -> AppError {
    AppError::invalid_state("sideswap not connected; call sideswap_connect first")
}

fn session<P: Platform>(guard: &mut Option<Swap<P>>) -> Result<&mut Swap<P>> {
    guard.as_mut().ok_or_else(not_connected)
}

fn peg_store<P: Platform>(inner: &Inner<P>, wallet_id: &str) -> KvPegStore<P::Kv, P::Clock> {
    KvPegStore::new(inner.platform.kv(), inner.platform.clock(), wallet_id)
}

/// Peg failure as a facade error. The message starts with the stable code
/// of the failure, `peg <code>`, then a detail for the logs: the hosts show
/// their own text for the code, never the message. An order that SideSwap
/// reports with other addresses also carries the `peg_address_mismatch`
/// tag, so the hosts can tell it apart.
fn peg_app_error(e: PegError) -> AppError {
    let code = match &e {
        PegError::BelowMinimum { .. } | PegError::InsufficientFunds(_) | PegError::InvalidPayoutAddress => {
            ErrorCode::InvalidInput
        }
        PegError::TransportFailure(_) => ErrorCode::Network,
        PegError::UnknownOutcome { .. } => ErrorCode::Timeout,
        PegError::WalletBusy(_) => ErrorCode::InvalidState,
        PegError::ProviderRejected(_)
        | PegError::OrderNotFound(_)
        | PegError::WalletFailure(_)
        | PegError::AddressMismatch { .. } => ErrorCode::Service,
    };
    let details = matches!(e, PegError::AddressMismatch { .. }).then(|| "peg_address_mismatch".to_owned());
    let diagnostic = e.diagnostic();
    let message =
        if diagnostic.is_empty() { format!("peg {}", e.code()) } else { format!("peg {}: {diagnostic}", e.code()) };
    AppError { code, message, details }
}

impl<P: Platform> App<P> {
    /// Opens the SideSwap connection and logs in. `url` `None` uses the
    /// endpoint of the network of the app; regtest has none, so it needs a
    /// `url`. No-op when connected.
    pub async fn sideswap_connect(&self, api_key: String, url: Option<String>) -> Result<()> {
        let inner = &self.inner;
        let mut guard = inner.sideswap.lock().await;
        if let Some(swap) = guard.as_mut() {
            return Ok(swap.client_mut().connect().await?);
        }
        let url = match url {
            Some(url) => url,
            None => sideswap_default_url(inner.network)
                .ok_or_else(|| AppError::invalid_state("sideswap has no endpoint on regtest; pass a url"))?
                .to_owned(),
        };
        let client = SideSwapClient::new(inner.platform.ws(), api_key)
            .with_url(url)
            .with_clock(Arc::new(inner.platform.clock()));
        let mut swap = SwapService::new(client, LiquidPort::new(inner), Arc::new(inner.platform.clock()));
        swap.client_mut().connect().await?;
        *guard = Some(swap);
        Ok(())
    }

    /// Closes the connection and stops the event driver. Idempotent.
    pub async fn sideswap_disconnect(&self) -> Result<()> {
        let state = &self.inner.sideswap;
        state.stop_driver();
        if let Some(mut swap) = state.lock().await.take() {
            swap.stop_quote().await;
            swap.client_mut().dispose().await;
        }
        Ok(())
    }

    /// True while the socket is open.
    pub async fn sideswap_is_connected(&self) -> Result<bool> {
        Ok(self.inner.sideswap.lock().await.as_mut().is_some_and(|s| s.client_mut().is_connected()))
    }

    /// Starts the event driver: server pushes become `AppEvent::SideSwap`
    /// items for every subscriber. Replaces a running driver, which ends
    /// with a `closed` item. The driver stops when no subscriber is left.
    pub async fn sideswap_start_events(&self) -> Result<()> {
        let inner = &self.inner;
        let weak = Arc::downgrade(inner);
        let emit: Emit = Arc::new(move |event: SideSwapEventDto| {
            weak.upgrade().is_some_and(|inner| inner.subscribers.emit(AppEvent::SideSwap(event)) > 0)
        });
        let clock: Arc<dyn mooze_core::ports::Clock> = Arc::new(inner.platform.clock());
        inner.sideswap.start_driver(inner.platform.spawner().as_ref(), inner.platform.timer(), clock, emit);
        Ok(())
    }

    /// Stops the event driver. The stream ends with a `closed` item.
    pub async fn sideswap_stop_events(&self) -> Result<()> {
        self.inner.sideswap.stop_driver();
        Ok(())
    }

    /// True while the event driver runs.
    pub async fn sideswap_events_running(&self) -> Result<bool> {
        Ok(self.inner.sideswap.driver_running())
    }

    /// SideSwap markets.
    pub async fn sideswap_markets(&self) -> Result<Vec<SideswapMarketDto>> {
        let list = session(&mut *self.inner.sideswap.lock().await)?.get_markets().await?;
        Ok(list.iter().map(Into::into).collect())
    }

    /// SideSwap assets.
    pub async fn sideswap_assets(&self) -> Result<Vec<SideswapAssetDto>> {
        let list = session(&mut *self.inner.sideswap.lock().await)?.get_assets().await?;
        Ok(list.iter().map(Into::into).collect())
    }

    /// Starts a quote subscription for `amount` of `send_asset_id`. Stops
    /// the previous one. Funds it with the Liquid wallet UTXOs. Quotes
    /// arrive as `AppEvent::SideSwap`.
    pub async fn sideswap_start_quote(
        &self,
        send_asset_id: String,
        receive_asset_id: String,
        amount: u64,
    ) -> Result<StartQuoteDto> {
        let now = self.inner.platform.clock().now_ms();
        let mut guard = self.inner.sideswap.lock().await;
        let outcome = session(&mut guard)?.start_quote(&send_asset_id, &receive_asset_id, amount, now).await?;
        Ok(match outcome {
            StartQuoteOutcome::Started(intent) => StartQuoteDto {
                started: true,
                quote_sub_id: intent.quote_sub_id,
                base_asset_id: Some(intent.params.base_asset),
                quote_asset_id: Some(intent.params.quote_asset),
            },
            StartQuoteOutcome::AlreadyInProgress => {
                StartQuoteDto { started: false, quote_sub_id: None, base_asset_id: None, quote_asset_id: None }
            }
        })
    }

    /// Stops the quote subscription. Best-effort.
    pub async fn sideswap_stop_quote(&self) -> Result<()> {
        if let Some(swap) = self.inner.sideswap.lock().await.as_mut() {
            swap.stop_quote().await;
        }
        Ok(())
    }

    /// Accepts a quote: stops quotes, fetches the PSET, signs it with the
    /// Liquid wallet and the stored mnemonic, submits it. Returns the txid.
    pub async fn sideswap_execute_swap(&self, quote_id: u64) -> Result<String> {
        Ok(session(&mut *self.inner.sideswap.lock().await)?.execute_swap(quote_id).await?)
    }

    /// Confirms with native session authorization at the signing boundary.
    pub async fn sideswap_execute_swap_authorized(
        &self,
        quote_id: u64,
        authorize: &(dyn Fn() -> mooze_core::Result<()> + Send + Sync),
    ) -> Result<String> {
        Ok(session(&mut *self.inner.sideswap.lock().await)?.execute_swap_authorized(quote_id, authorize).await?)
    }

    // ───────────────────────────── pegs

    /// Peg minimums and fees from `server_status`.
    pub async fn peg_limits(&self) -> Result<PegServerLimitsDto> {
        let mut guard = self.inner.sideswap.lock().await;
        let r = session(&mut guard)?.client_mut().get_limits().await;
        r.map(Into::into).map_err(peg_app_error)
    }

    /// Prices a peg without creating an order.
    pub async fn peg_quote(
        &self,
        direction: PegDirectionDto,
        amount_sat: u64,
        fee_rate_sat_per_vbyte: Option<u32>,
        drain: bool,
    ) -> Result<PegQuoteDto> {
        let inner = &self.inner;
        let store = peg_store(inner, "");
        let mut guard = inner.sideswap.lock().await;
        let client = session(&mut guard)?.client_mut();
        let mut orchestrator = PegOrchestrator::new(client, WalletPegPort::new(inner), store, inner.network);
        let r = orchestrator.quote(direction.into(), amount_sat, fee_rate_sat_per_vbyte, drain).await;
        r.map(Into::into).map_err(peg_app_error)
    }

    /// Creates a peg order, stores it under `wallet_id`, funds it from the
    /// wallet and starts tracking it. `external_payout_address` is allowed
    /// only for peg-outs; `None` pays to the own wallet.
    pub async fn peg_execute(
        &self,
        wallet_id: String,
        direction: PegDirectionDto,
        amount_sat: u64,
        fee_rate_sat_per_vbyte: Option<u32>,
        drain: bool,
        external_payout_address: Option<String>,
    ) -> Result<PegExecutionDto> {
        let inner = &self.inner;
        let store = peg_store(inner, &wallet_id);
        let mut guard = inner.sideswap.lock().await;
        let client = session(&mut guard)?.client_mut();
        let mut orchestrator = PegOrchestrator::new(client, WalletPegPort::new(inner), store, inner.network);
        let executed = orchestrator
            .execute(direction.into(), amount_sat, fee_rate_sat_per_vbyte, drain, external_payout_address.as_deref())
            .await;
        if let Ok(ex) = &executed {
            let store = peg_store(inner, &wallet_id);
            if let Ok(Some(rec)) = store.get(&ex.order.order_id).await {
                inner.sideswap.pegs.lock().await.track(rec.to_tracked(), inner.platform.clock().now_ms());
            }
        }
        let ex = executed.map_err(peg_app_error)?;
        Ok(PegExecutionDto {
            order: (&ex.order).into(),
            funding_tx_id: ex.funding_tx_id,
            outcome_unknown: ex.outcome_unknown,
        })
    }

    /// One-shot status of an order.
    pub async fn peg_status(&self, direction: PegDirectionDto, order_id: String) -> Result<PegProgressDto> {
        let mut guard = self.inner.sideswap.lock().await;
        let r = session(&mut guard)?.client_mut().get_status(direction.into(), &order_id).await;
        r.map(|p| (&p).into()).map_err(peg_app_error)
    }

    /// Stored pegs of `wallet_id`, oldest first. Needs no connection.
    pub async fn peg_list(&self, wallet_id: String) -> Result<Vec<PegRecordDto>> {
        let list = peg_store(&self.inner, &wallet_id).list().await?;
        Ok(list.iter().map(Into::into).collect())
    }

    /// Resumes tracking of the pending pegs stored under `wallet_id`.
    /// Idempotent. Returns every tracked peg.
    ///
    /// A peg whose funding the operation journal proves never went out
    /// ends failed first, and is not resumed.
    pub async fn peg_restore(&self, wallet_id: String) -> Result<Vec<TrackedPegDto>> {
        let store = peg_store(&self.inner, &wallet_id);
        let mut tracker = self.inner.sideswap.pegs.lock().await;
        for failed in store.settle_unsent_fundings().await? {
            tracker.settle(failed);
        }
        tracker.restore_from(&store, self.inner.platform.clock().now_ms()).await?;
        Ok(tracker.current().iter().map(TrackedPegDto::from).collect())
    }

    /// Every tracked peg.
    pub async fn peg_tracked(&self) -> Result<Vec<TrackedPegDto>> {
        Ok(self.inner.sideswap.pegs.lock().await.current().iter().map(Into::into).collect())
    }

    /// Stops tracking `order_id`. Storage is unchanged.
    pub async fn peg_untrack(&self, order_id: String) -> Result<()> {
        self.inner.sideswap.pegs.lock().await.untrack(&order_id);
        Ok(())
    }

    /// Polls every tracked peg whose time has come, persists terminal ones
    /// under `wallet_id`, and returns the new state. Transport errors only
    /// reschedule.
    pub async fn peg_refresh_due(&self, wallet_id: String) -> Result<PegRefreshDto> {
        let inner = &self.inner;
        let store = peg_store(inner, &wallet_id);
        let mut guard = inner.sideswap.lock().await;
        let swap = session(&mut guard)?;
        let mut tracker = inner.sideswap.pegs.lock().await;
        let mut changed = Vec::new();
        let mut finished = Vec::new();
        // A funding the journal proved unsent ends its peg. Best effort:
        // the next refresh tries again.
        for failed in store.settle_unsent_fundings().await.unwrap_or_default() {
            if let Some(t) = tracker.settle(failed).terminal {
                changed.push(t.order_id.clone());
                finished.push(TrackedPegDto::from(&t));
            }
        }
        for order_id in tracker.due(inner.platform.clock().now_ms()) {
            let update = tracker.refresh(swap.client_mut(), &store, &order_id, inner.platform.clock().now_ms()).await;
            if update.changed {
                changed.push(order_id);
            }
            if let Some(t) = &update.terminal {
                finished.push(TrackedPegDto::from(t));
            }
        }
        Ok(PegRefreshDto {
            pegs: tracker.current().iter().map(Into::into).collect(),
            changed,
            finished,
            next_wakeup_ms: tracker.next_wakeup_ms(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::events::{AppEvent, EventSink};
    use crate::testing::{test_config, TestPlatform, ABANDON};
    use mooze_core::domain::ChainId;
    use mooze_core::testing::{block_on, MockWs, TestExecutor};
    use serde_json::{json, Value};
    use std::sync::{Arc, Mutex};

    /// Replies of the mock SideSwap server. Same answers as the bridge
    /// `api/swap.rs` test module: login_client, server_status plus one
    /// PegInWalletBalance push.
    fn replies(frame: &str) -> Vec<String> {
        let v: Value = serde_json::from_str(frame).unwrap();
        let id = v["id"].clone();
        let method = v["method"].as_str().unwrap_or_default().to_owned();
        let reply = |r: Value| json!({"id": id, "method": method, "result": r}).to_string();
        match method.as_str() {
            "login_client" => vec![reply(json!({}))],
            "server_status" => vec![
                reply(json!({"elements_fee_rate": 0.1, "min_peg_in_amount": 10000, "min_peg_out_amount": 25000,
                    "server_fee_percent_peg_in": 0.1, "server_fee_percent_peg_out": 0.1})),
                json!({"method": "subscribed_value", "params": {"value": {"PegInWalletBalance": {"available": 777}}}})
                    .to_string(),
            ],
            _ => vec![reply(json!({}))],
        }
    }

    struct Collect(Arc<Mutex<Vec<AppEvent>>>);
    impl EventSink for Collect {
        fn send(&self, e: AppEvent) -> bool {
            self.0.lock().unwrap().push(e);
            true
        }
    }

    fn sideswap_kinds(events: &[AppEvent]) -> Vec<SideSwapEventKind> {
        events
            .iter()
            .filter_map(|e| match e {
                AppEvent::SideSwap(s) => Some(s.kind),
                _ => None,
            })
            .collect()
    }

    /// Advances virtual time in steps until the driver has stopped or `max_ms` passed.
    fn settle(plat: &TestPlatform, exec: &mut TestExecutor, app: &App<TestPlatform>, max_ms: u64) {
        let mut elapsed = 0;
        while elapsed < max_ms && block_on(app.sideswap_events_running()).unwrap() {
            plat.timer.advance(500);
            plat.clock.advance(500);
            exec.run_until_stalled();
            elapsed += 500;
        }
    }

    /// The SideSwap endpoint a connect without a `url` reaches, on `network`.
    fn connected_url(network: NetworkDto, url: Option<&str>) -> Result<Vec<String>> {
        let (plat, _exec) = TestPlatform::new();
        let ws = MockWs::new(replies);
        let plat = plat.with_ws(ws.clone());
        let app = block_on(App::open(AppConfig { network, ..test_config() }, plat)).unwrap();
        block_on(app.sideswap_connect("key".into(), url.map(str::to_owned)))?;
        Ok(ws.urls())
    }

    #[test]
    fn the_core_reaches_the_sideswap_of_its_network() {
        assert_eq!(connected_url(NetworkDto::Mainnet, None).unwrap(), ["wss://api.sideswap.io/json-rpc-ws"]);
        assert_eq!(connected_url(NetworkDto::Testnet, None).unwrap(), ["wss://api-testnet.sideswap.io/json-rpc-ws"]);
        // A host may still name its own endpoint.
        assert_eq!(connected_url(NetworkDto::Testnet, Some("wss://local/ws")).unwrap(), ["wss://local/ws"]);
    }

    #[test]
    fn a_testnet_app_takes_the_servers_and_addresses_of_testnet() {
        let (plat, _exec) = TestPlatform::new();
        let config = AppConfig { network: NetworkDto::Testnet, ..test_config() };
        let app = block_on(App::open(config, plat)).unwrap();
        let endpoints = &app.inner.endpoints;
        assert_eq!(
            endpoints.endpoints(ChainId::Bitcoin),
            ["https://blockstream.info/testnet/api", "https://mempool.space/testnet/api"]
        );
        assert_eq!(endpoints.current(ChainId::Liquid).unwrap(), "https://blockstream.info/liquidtestnet/api");
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        let btc = block_on(app.bitcoin_receive_address(None)).unwrap().address.unwrap();
        let lq = block_on(app.liquid_receive_address(None, None)).unwrap().address.unwrap();
        assert!(btc.starts_with("tb1q"), "{btc}");
        assert!(lq.contains("tlq1"), "{lq}");
    }

    #[test]
    fn regtest_has_no_sideswap_unless_the_host_names_one() {
        let err = connected_url(NetworkDto::Regtest, None).unwrap_err();
        assert_eq!(err.code, ErrorCode::InvalidState);
        assert!(err.message.contains("regtest"), "{}", err.message);
        assert_eq!(connected_url(NetworkDto::Regtest, Some("ws://127.0.0.1:1/ws")).unwrap(), ["ws://127.0.0.1:1/ws"]);
    }

    #[test]
    fn connect_limits_and_balance_push_reach_subscribers() {
        let (plat, mut exec) = TestPlatform::new();
        let plat = plat.with_ws(MockWs::new(replies));
        let app = block_on(App::open(test_config(), plat.clone())).unwrap();
        plat.secure_insert("mnemonic_mainWallet", ABANDON);
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        block_on(app.sideswap_connect("key".into(), None)).unwrap();
        assert!(block_on(app.sideswap_is_connected()).unwrap());
        let limits = block_on(app.peg_limits()).unwrap();
        assert_eq!(limits.min_peg_in_sat, 10_000);

        let got = Arc::new(Mutex::new(vec![]));
        app.subscribe(Box::new(Collect(got.clone())));
        block_on(app.sideswap_start_events()).unwrap();
        exec.run_until_stalled();
        assert!(sideswap_kinds(&got.lock().unwrap()).contains(&SideSwapEventKind::PegInWalletBalance));

        block_on(app.sideswap_stop_events()).unwrap();
        exec.run_until_stalled();
        assert_eq!(sideswap_kinds(&got.lock().unwrap()).last(), Some(&SideSwapEventKind::Closed));
        assert!(!block_on(app.sideswap_events_running()).unwrap());
    }

    #[test]
    fn replacing_the_driver_sends_no_stale_closed() {
        let (plat, mut exec) = TestPlatform::new();
        let plat = plat.with_ws(MockWs::new(replies));
        let app = block_on(App::open(test_config(), plat.clone())).unwrap();
        block_on(app.sideswap_connect("key".into(), None)).unwrap();
        let got = Arc::new(Mutex::new(vec![]));
        app.subscribe(Box::new(Collect(got.clone())));
        block_on(app.sideswap_start_events()).unwrap();
        exec.run_until_stalled();
        // A second start replaces the driver. The old task's final `closed`
        // belongs to the old stream, never to the live subscriber.
        block_on(app.sideswap_start_events()).unwrap();
        exec.run_until_stalled();
        assert!(block_on(app.sideswap_events_running()).unwrap());
        assert!(
            !sideswap_kinds(&got.lock().unwrap()).contains(&SideSwapEventKind::Closed),
            "{:?}",
            got.lock().unwrap()
        );
        block_on(app.sideswap_stop_events()).unwrap();
        exec.run_until_stalled();
        let closed = sideswap_kinds(&got.lock().unwrap()).iter().filter(|k| **k == SideSwapEventKind::Closed).count();
        assert_eq!(closed, 1);
    }

    #[test]
    fn driver_stops_when_last_subscriber_leaves() {
        let (plat, mut exec) = TestPlatform::new();
        let plat = plat.with_ws(MockWs::new(replies));
        let app = block_on(App::open(test_config(), plat.clone())).unwrap();
        block_on(app.sideswap_connect("key".into(), None)).unwrap();
        let got = Arc::new(Mutex::new(vec![]));
        let id = app.subscribe(Box::new(Collect(got.clone())));
        block_on(app.sideswap_start_events()).unwrap();
        exec.run_until_stalled();
        assert!(block_on(app.sideswap_events_running()).unwrap());
        app.unsubscribe(id);
        settle(&plat, &mut exec, &app, 120_000);
        assert!(!block_on(app.sideswap_events_running()).unwrap());
        // A new subscription starts a fresh driver.
        let got2 = Arc::new(Mutex::new(vec![]));
        app.subscribe(Box::new(Collect(got2.clone())));
        block_on(app.sideswap_start_events()).unwrap();
        assert!(block_on(app.sideswap_events_running()).unwrap());
    }

    // SideSwap reports the order of a peg-out with another payout address:
    // the peg stops before any funding, with a tag the hosts tell apart,
    // and the stored order is failed. An external address of another
    // network creates no order at all.
    #[test]
    fn a_peg_whose_order_reports_another_address_is_never_funded() {
        const BC1: &str = "bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh";
        const OTHER: &str = "bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq";
        let server = |frame: &str| {
            let v: Value = serde_json::from_str(frame).unwrap();
            let reply = |r: Value| vec![json!({"id": v["id"], "method": v["method"], "result": r}).to_string()];
            match v["method"].as_str().unwrap_or_default() {
                "peg" => reply(json!({"order_id": "o1", "peg_addr": "lq1-deposit", "created_at": 1, "expires_at": 0})),
                "peg_return_address" => reply(Value::Null),
                "peg_status" => reply(json!({"order_id": "o1", "peg_in": false, "addr": "lq1-deposit",
                    "addr_recv": OTHER, "created_at": 1, "expires_at": 0, "list": []})),
                _ => replies(frame),
            }
        };
        let (plat, _exec) = TestPlatform::new();
        let plat = plat.with_ws(MockWs::new(server));
        let app = block_on(App::open(test_config(), plat.clone())).unwrap();
        plat.secure_insert("mnemonic_mainWallet", ABANDON);
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        block_on(app.sideswap_connect("key".into(), None)).unwrap();
        let execute = |wallet: &str, address: &str| {
            block_on(app.peg_execute(wallet.into(), PegDirectionDto::PegOut, 30_000, None, false, Some(address.into())))
        };

        let e = execute("w1", BC1).unwrap_err();

        assert_eq!((e.code, e.details.as_deref()), (ErrorCode::Service, Some("peg_address_mismatch")));
        let stored = block_on(app.peg_list("w1".into())).unwrap();
        assert_eq!((stored.len(), stored[0].status.as_str(), stored[0].funding_tx_id.as_deref()), (1, "failed", None));
        assert!(block_on(app.peg_tracked()).unwrap().is_empty());

        let e = execute("w2", "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx").unwrap_err();

        assert_eq!(e.code, ErrorCode::InvalidInput);
        assert!(block_on(app.peg_list("w2".into())).unwrap().is_empty());
    }

    // A peg whose funding the journal proves never left the wallet ends
    // failed, at restore and at the next refresh. One still unknown stays
    // tracked.
    #[test]
    fn a_peg_whose_funding_never_went_out_ends_failed() {
        use crate::Platform as _;
        use mooze_core::peg::entities::{PegDirection, PegOrder};
        use mooze_core::peg::PegStore;
        use mooze_core::store::operations::{OperationJournal, OperationKind, OperationState, OperationSummary};

        let (plat, _exec) = TestPlatform::new();
        let plat = plat.with_ws(MockWs::new(replies));
        let app = block_on(App::open(test_config(), plat.clone())).unwrap();
        let store = KvPegStore::new(plat.kv(), plat.clock(), "w1");
        let journal = OperationJournal::new(plat.kv(), plat.clock());
        let summary =
            OperationSummary { destination: "bc1-dep".into(), asset_id: None, amount_sat: 30_000, fee_sat: 150 };
        // Funds `order_id` with `txid`, journaled and left unknown.
        let fund = |order_id: &str, txid: &str| {
            block_on(async {
                let order = PegOrder {
                    order_id: order_id.into(),
                    direction: PegDirection::PegIn,
                    deposit_address: "bc1-dep".into(),
                    payout_address: "lq1-own".into(),
                    created_at_ms: 0,
                    expires_at_ms: None,
                };
                store.record_created(&order, 30_000).await.unwrap();
                store.record_funded(order_id, txid).await.unwrap();
                let op = journal.begin(OperationKind::PegIn, summary.clone()).await.unwrap();
                journal.attach(&op.local_id, None, Some(order_id.into())).await.unwrap();
                journal.record_signed(&op.local_id, txid, vec!["in:0".into()], "raw".into()).await.unwrap();
                journal.record_submitting(&op.local_id).await.unwrap();
                journal.record_unknown(&op.local_id, "timeout").await.unwrap().local_id
            })
        };
        let never_sent = fund("o-never-sent", "t1");
        let later = fund("o-later", "t2");
        let last = fund("o-last", "t3");
        block_on(journal.record_outcome(&never_sent, OperationState::NotSent)).unwrap();

        let tracked = block_on(app.peg_restore("w1".into())).unwrap();

        let mut ids: Vec<_> = tracked.iter().map(|p| p.order_id.as_str()).collect();
        ids.sort_unstable();
        assert_eq!(ids, ["o-last", "o-later"]);
        assert_eq!(block_on(store.get("o-never-sent")).unwrap().unwrap().status, "failed");

        // Proven unsent while tracked: the next restore ends it.
        block_on(journal.record_outcome(&later, OperationState::NotSent)).unwrap();
        let tracked = block_on(app.peg_restore("w1".into())).unwrap();
        let phase = |pegs: &[TrackedPegDto], id: &str| pegs.iter().find(|p| p.order_id == id).map(|p| p.phase);
        assert_eq!(phase(&tracked, "o-later"), Some(PegPhaseDto::Failed));
        assert_eq!(phase(&tracked, "o-last"), Some(PegPhaseDto::Detected));
        assert_eq!(block_on(store.get("o-later")).unwrap().unwrap().status, "failed");

        // And the next refresh.
        block_on(journal.record_outcome(&last, OperationState::NotSent)).unwrap();
        block_on(app.sideswap_connect("key".into(), None)).unwrap();

        let refresh = block_on(app.peg_refresh_due("w1".into())).unwrap();

        assert_eq!(refresh.changed, ["o-last"]);
        assert_eq!(refresh.finished.len(), 1);
        assert_eq!(refresh.finished[0].order_id, "o-last");
        assert_eq!(refresh.finished[0].phase, PegPhaseDto::Failed);
        assert_eq!(phase(&refresh.pegs, "o-last"), Some(PegPhaseDto::Failed));
        assert_eq!(block_on(store.get("o-last")).unwrap().unwrap().status, "failed");
    }

    // The connection drops after the `peg` went out. It is not sent again
    // on a new connection: the hosts get an unknown outcome (a timeout),
    // and no stored order, which settles their row with nothing sent.
    #[test]
    fn a_peg_order_whose_answer_is_lost_is_never_sent_again() {
        let server = |frame: &str| {
            let v: Value = serde_json::from_str(frame).unwrap();
            match v["method"].as_str().unwrap_or_default() {
                // No answer: the connection closes.
                "peg" => vec![],
                _ => replies(frame),
            }
        };
        let ws = MockWs::new(server);
        let (plat, _exec) = TestPlatform::new();
        let plat = plat.with_ws(ws.clone());
        let app = block_on(App::open(test_config(), plat.clone())).unwrap();
        block_on(app.sideswap_connect("key".into(), None)).unwrap();

        let e = block_on(app.peg_execute(
            "w1".into(),
            PegDirectionDto::PegOut,
            30_000,
            None,
            false,
            Some("bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh".into()),
        ))
        .unwrap_err();

        assert_eq!(e.code, ErrorCode::Timeout, "{e:?}");
        let sent = |method: &str| {
            ws.sent().iter().filter(|f| serde_json::from_str::<Value>(f).unwrap()["method"] == method).count()
        };
        assert_eq!((sent("login_client"), sent("peg")), (1, 1));
        assert!(block_on(app.peg_list("w1".into())).unwrap().is_empty());
        assert!(block_on(app.peg_tracked()).unwrap().is_empty());
    }

    // The mobile app reads the code at the start of the message
    // (`pegErrorFromCore`) and shows its own text for it; the rest of the
    // message is for the logs.
    #[test]
    fn a_peg_error_message_starts_with_its_stable_code() {
        let below = peg_app_error(PegError::BelowMinimum { minimum_sat: 25_000, actual_sat: 1_000 });
        assert_eq!(
            (below.code, below.message.as_str()),
            (ErrorCode::InvalidInput, "peg below_minimum: minimum_sat=25000 actual_sat=1000")
        );
        let rejected = peg_app_error(PegError::ProviderRejected("unknown order".into()));
        assert_eq!(rejected.message, "peg provider_rejected: unknown order");
        let invalid = peg_app_error(PegError::InvalidPayoutAddress);
        assert_eq!(invalid.message, "peg invalid_payout_address");
        let mismatch = peg_app_error(PegError::AddressMismatch {
            field: mooze_core::peg::PegAddressField::Payout,
            expected: "bc1qexpected".into(),
            actual: "bc1qactual".into(),
        });
        assert_eq!(mismatch.details.as_deref(), Some("peg_address_mismatch"));
        assert_eq!(mismatch.message, "peg address_mismatch: field=Payout");
        // No Portuguese copy and no address reaches the hosts.
        for e in [below, rejected, invalid, mismatch] {
            assert!(!e.message.contains("Valor") && !e.message.contains("bc1q"), "{}", e.message);
        }
    }

    // A real quote below the minimum of `server_status` (25000 sats for a
    // peg-out) fails with the code and the minimum, not with copy.
    #[test]
    fn a_quote_below_the_minimum_fails_with_the_code_and_the_minimum() {
        let ws = MockWs::new(replies);
        let (plat, _exec) = TestPlatform::new();
        let plat = plat.with_ws(ws);
        let app = block_on(App::open(test_config(), plat)).unwrap();
        block_on(app.sideswap_connect("key".into(), None)).unwrap();

        let e = block_on(app.peg_quote(PegDirectionDto::PegOut, 1_000, None, false)).unwrap_err();

        assert_eq!(e.code, ErrorCode::InvalidInput, "{e:?}");
        assert_eq!(e.message, "peg below_minimum: minimum_sat=25000 actual_sat=1000");
    }
}
