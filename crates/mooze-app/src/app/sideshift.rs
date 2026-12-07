//! Cross-chain stablecoins through SideShift, reached through the Mooze
//! backend. The wallet side is always USDT-Liquid; the other side is one of
//! the routes of `mooze_core::sideshift::ROUTES`, USDT or USDC.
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
    CrossChainError, CrossChainSend, SideshiftClient, SideshiftOrchestrator, SideshiftStore, SideshiftTracker,
    StableAsset, TransferDirection, TransferRecord, ROUTES,
};
use tokio::sync::Mutex;

use super::{auth, App, Inner, SerializedSession};
use crate::dto::*;
use crate::glue::CrossChainWalletPort;
use crate::{AppError, ErrorCode, Platform, Result};

type Tokens<P> = SessionTokens<SerializedSession<P>>;
type Client<P> = SideshiftClient<<P as Platform>::Http, Tokens<P>>;
type Orchestrator<P> = SideshiftOrchestrator<
    <P as Platform>::Http,
    Tokens<P>,
    CrossChainWalletPort<P>,
    <P as Platform>::Kv,
    <P as Platform>::Clock,
>;

/// Tracker of the unfinished transfers, and the lock that runs one send
/// at a time.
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
        "invalid_address" | "invalid_input" | "pair_not_allowed" | "insufficient_funds" => ErrorCode::InvalidInput,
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

/// Client with the current session and base URL.
async fn client<P: Platform>(inner: &Arc<Inner<P>>) -> Result<Client<P>> {
    let auth = auth(inner).await.map_err(|e| coded("session", &e.message))?;
    Ok(SideshiftClient::new(inner.platform.http(), SessionTokens(auth.session.clone()), inner.api_base_url()))
}

async fn orchestrator<P: Platform>(inner: &Arc<Inner<P>>) -> Result<Orchestrator<P>> {
    let client = client(inner).await?;
    let wallet = CrossChainWalletPort::new(inner);
    Ok(SideshiftOrchestrator::new(client, wallet, inner.platform.kv(), inner.platform.clock(), inner.network))
}

fn dtos(records: &[TransferRecord]) -> Vec<CrossChainTransferDto> {
    records.iter().map(Into::into).collect()
}

/// The asset of a coin and a network.
fn stable_asset(coin: StableCoinDto, network: StableNetworkDto) -> StableAsset {
    StableAsset::new(coin.into(), network.into())
}

fn transfer_direction(direction: TransferDirectionDto, asset: StableAsset) -> TransferDirection {
    match direction {
        TransferDirectionDto::Send => TransferDirection::Send { to: asset },
        TransferDirectionDto::Receive => TransferDirection::Receive { from: asset },
    }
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
    /// Ethereum, BNB Smart Chain, Polygon, Arbitrum, Optimism, Avalanche and
    /// TON, then USDC on Base, Ethereum, Solana, Polygon, Arbitrum,
    /// Optimism, Avalanche, BNB Smart Chain and Stellar.
    pub async fn sideshift_networks(&self) -> Result<Vec<CrossChainNetworkDto>> {
        Ok(ROUTES
            .into_iter()
            .map(|a| CrossChainNetworkDto {
                coin: a.coin.into(),
                network: a.network.into(),
                display_name: a.network.display_name().to_owned(),
                token_standard: a.token_standard().map(str::to_owned),
                needs_memo: a.needs_memo(),
            })
            .collect())
    }

    /// Limits and rate between USDT-Liquid and `coin` on `network` in
    /// `direction`, in decimal units of the deposit coin. `amount` is a
    /// decimal deposit amount; without it SideShift assumes 500 USD.
    pub async fn sideshift_pair(
        &self,
        direction: TransferDirectionDto,
        coin: StableCoinDto,
        network: StableNetworkDto,
        amount: Option<String>,
    ) -> Result<CrossChainPairDto> {
        let orchestrator = orchestrator(&self.inner).await?;
        let direction = transfer_direction(direction, stable_asset(coin, network));
        let pair = orchestrator.pair(direction, amount.as_deref()).await;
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
            expires_at_ms: q.expires_at_ms,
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
            destination_memo: request.destination_memo,
            deposit_units: request.deposit_units,
            max_fee_sat: request.max_fee_sat,
        };
        let executed = {
            // A second confirmation waits for the first: the journal then
            // sees its deposit.
            let _one_at_a_time = inner.sideshift.send.lock().await;
            orchestrator.execute(&wallet_id, &send).await
        };
        let now = inner.platform.clock().now_ms();
        let mut tracker = inner.sideshift.tracker.lock().await;
        // Whatever happened, a recorded shift is followed until it ends.
        let _ = tracker.restore_from(&store(inner, &wallet_id), now).await;
        let ex = executed.map_err(sideshift_error)?;
        tracker.track(&ex.record.shift, now);
        Ok(CrossChainSendResultDto {
            transfer: (&ex.record).into(),
            txid: ex.txid,
            outcome_unknown: ex.outcome_unknown,
        })
    }

    /// Creates a variable shift from `coin` on `network` that settles to the
    /// wallet as USDT-Liquid, checks it, records it and tracks it.
    /// `refund_address` is the user's address on `network` for refunds, if
    /// they gave one.
    pub async fn sideshift_receive_create(
        &self,
        wallet_id: String,
        coin: StableCoinDto,
        network: StableNetworkDto,
        refund_address: Option<String>,
    ) -> Result<CrossChainTransferDto> {
        let inner = &self.inner;
        let orchestrator = orchestrator(inner).await?;
        let asset = stable_asset(coin, network);
        let record = orchestrator.receive(&wallet_id, asset, refund_address.as_deref()).await;
        let record = record.map_err(sideshift_error)?;
        inner.sideshift.tracker.lock().await.track(&record.shift, inner.platform.clock().now_ms());
        Ok((&record).into())
    }

    /// Stored transfers of `wallet_id`, most recent first.
    pub async fn sideshift_list(&self, wallet_id: String) -> Result<Vec<CrossChainTransferDto>> {
        let records = store(&self.inner, &wallet_id).list().await.map_err(storage_error)?;
        Ok(dtos(&records))
    }

    /// One stored transfer.
    pub async fn sideshift_get(&self, wallet_id: String, transfer_id: String) -> Result<Option<CrossChainTransferDto>> {
        let record = store(&self.inner, &wallet_id).get(&transfer_id).await.map_err(storage_error)?;
        Ok(record.as_ref().map(Into::into))
    }

    /// Resumes tracking of the unfinished transfers of `wallet_id`; they are
    /// due at once. Idempotent. Returns every stored transfer, most recent
    /// first.
    pub async fn sideshift_restore(&self, wallet_id: String) -> Result<Vec<CrossChainTransferDto>> {
        let inner = &self.inner;
        let store = store(inner, &wallet_id);
        let now = inner.platform.clock().now_ms();
        inner.sideshift.tracker.lock().await.restore_from(&store, now).await.map_err(storage_error)?;
        Ok(dtos(&store.list().await.map_err(storage_error)?))
    }

    /// Polls the tracked transfers whose time has come and stores what
    /// changed. A phase never goes back. Transport errors only reschedule.
    pub async fn sideshift_refresh_due(&self, wallet_id: String) -> Result<CrossChainRefreshDto> {
        let inner = &self.inner;
        let store = store(inner, &wallet_id);
        let now = inner.platform.clock().now_ms();
        let (changed, next_wakeup_ms) = {
            let mut tracker = inner.sideshift.tracker.lock().await;
            let changed = if tracker.due(now).is_empty() {
                Vec::new()
            } else {
                let client = client(inner).await?;
                tracker.refresh(&client, &store, now).await.changed
            };
            (changed, tracker.next_wakeup_ms())
        };
        let transfers = store.list().await.map_err(storage_error)?;
        Ok(CrossChainRefreshDto {
            transfers: dtos(&transfers),
            changed: changed.iter().map(|r| r.id.clone()).collect(),
            finished: changed.iter().filter(|r| r.phase.is_terminal()).map(Into::into).collect(),
            next_wakeup_ms,
        })
    }

    /// Tells SideShift where to return the deposit of a receive that has no
    /// refund address yet. The address must be on the deposit network.
    pub async fn sideshift_set_refund_address(
        &self,
        wallet_id: String,
        transfer_id: String,
        address: String,
        memo: Option<String>,
    ) -> Result<CrossChainTransferDto> {
        let inner = &self.inner;
        let orchestrator = orchestrator(inner).await?;
        let record = orchestrator.set_refund_address(&wallet_id, &transfer_id, &address, memo.as_deref()).await;
        let record = record.map_err(sideshift_error)?;
        inner.sideshift.tracker.lock().await.track(&record.shift, inner.platform.clock().now_ms());
        Ok((&record).into())
    }

    /// Expires a transfer without a deposit. SideShift refuses it in the
    /// first 5 minutes; a send the wallet paid is refused here.
    pub async fn sideshift_cancel(&self, wallet_id: String, transfer_id: String) -> Result<CrossChainTransferDto> {
        let inner = &self.inner;
        let orchestrator = orchestrator(inner).await?;
        let record = orchestrator.cancel(&wallet_id, &transfer_id).await.map_err(sideshift_error)?;
        inner.sideshift.tracker.lock().await.track(&record.shift, inner.platform.clock().now_ms());
        Ok((&record).into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::glue::cross_chain_op;
    use crate::testing::{open_test_app, TestPlatform, ABANDON, JWT_1};
    use mooze_core::api::DEFAULT_BASE_URL;
    use mooze_core::ports::{HttpMethod, KvStore};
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

    /// The first receive address of the test wallet.
    fn own_address(app: &App<TestPlatform>) -> String {
        block_on(app.liquid_derived_addresses(KeychainDto::External, 0, 1)).unwrap()[0].address.clone()
    }

    /// A TRON receive shift as the backend returns it, settling to `own`.
    fn receive_shift(own: &str, status: &str) -> Value {
        json!({
            "id": ID, "provider_id": "c3a4e1b2c4d5", "type": "variable", "status": status,
            "deposit_coin": "USDT", "deposit_network": "tron", "settle_coin": "USDT", "settle_network": "liquid",
            "settle_address": own, "refund_address": null, "deposit_address": TRON, "deposit_memo": null,
            "deposit_min": "3", "deposit_max": "60000", "deposit_amount": null, "settle_amount": "24.5",
            "expires_at": "2027-01-15T08:15:00Z", "order_url": "https://sideshift.ai/orders/c3a4e1b2c4d5",
            "created_at": "2027-01-15T08:00:00Z", "updated_at": "2027-01-15T08:00:00Z"
        })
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
            .map(|n| (n.coin, n.network, n.display_name.as_str(), n.token_standard.as_deref(), n.needs_memo))
            .collect();
        assert_eq!(
            view,
            [
                (Usdt, N::Tron, "TRON", Some("TRC-20"), false),
                (Usdt, N::Solana, "Solana", Some("SPL"), false),
                (Usdt, N::Ethereum, "Ethereum", Some("ERC-20"), false),
                (Usdt, N::Bsc, "BNB", Some("BEP-20"), false),
                (Usdt, N::Polygon, "Polygon", None, false),
                (Usdt, N::Arbitrum, "Arbitrum", None, false),
                (Usdt, N::Optimism, "Optimism", None, false),
                (Usdt, N::Avalanche, "Avalanche", None, false),
                (Usdt, N::Ton, "TON", Some("Jetton"), true),
                (Usdc, N::Base, "Base", None, false),
                (Usdc, N::Ethereum, "Ethereum", Some("ERC-20"), false),
                (Usdc, N::Solana, "Solana", Some("SPL"), false),
                (Usdc, N::Polygon, "Polygon", None, false),
                (Usdc, N::Arbitrum, "Arbitrum", None, false),
                (Usdc, N::Optimism, "Optimism", None, false),
                (Usdc, N::Avalanche, "Avalanche", None, false),
                (Usdc, N::Bsc, "BNB", Some("BEP-20"), false),
                (Usdc, N::Stellar, "Stellar", None, true),
            ]
        );
    }

    #[test]
    fn a_usdc_receive_keeps_its_coin_and_a_route_outside_the_list_asks_nothing() {
        const STELLAR: &str = "GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN";
        let (app, plat) = signed_in();
        let own = own_address(&app);
        let mut shift = receive_shift(&own, "waiting");
        shift["deposit_coin"] = json!("USDC");
        shift["deposit_network"] = json!("stellar");
        shift["deposit_address"] = json!(STELLAR);
        shift["deposit_memo"] = json!("991");
        plat.http.on_json(HttpMethod::Post, &url("/sideshift/shifts"), 200, ok(shift));

        let created =
            block_on(app.sideshift_receive_create("w1".into(), StableCoinDto::Usdc, StableNetworkDto::Stellar, None))
                .unwrap();
        assert_eq!((created.coin, created.network), (StableCoinDto::Usdc, StableNetworkDto::Stellar));
        assert_eq!((created.deposit_address.as_deref(), created.deposit_memo.as_deref()), (Some(STELLAR), Some("991")));
        let sent: Value = serde_json::from_slice(plat.http.last_request().unwrap().body.as_ref().unwrap()).unwrap();
        assert_eq!((sent["deposit_coin"].as_str(), sent["deposit_network"].as_str()), (Some("USDC"), Some("stellar")));
        assert_eq!((sent["settle_coin"].as_str(), sent["settle_network"].as_str()), (Some("USDT"), Some("liquid")));
        let listed = block_on(app.sideshift_list("w1".into())).unwrap();
        assert_eq!(listed[0].coin, StableCoinDto::Usdc);

        let sent = plat.http.requests().len();
        let e = block_on(app.sideshift_receive_create("w1".into(), StableCoinDto::Usdc, StableNetworkDto::Tron, None))
            .unwrap_err();
        assert_eq!(code(&e), "not_available");
        let e = block_on(app.sideshift_send_quote(StableCoinDto::Usdt, StableNetworkDto::Base, 1)).unwrap_err();
        assert_eq!(code(&e), "not_available");
        let e = block_on(app.sideshift_pair(
            TransferDirectionDto::Send,
            StableCoinDto::Usdc,
            StableNetworkDto::Liquid,
            None,
        ))
        .unwrap_err();
        assert_eq!(code(&e), "not_available");
        assert_eq!(plat.http.requests().len(), sent, "nothing asked");
    }

    #[test]
    fn a_receive_is_recorded_tracked_and_followed_until_it_ends() {
        let (app, plat) = signed_in();
        let own = own_address(&app);
        plat.http.on_json(HttpMethod::Post, &url("/sideshift/shifts"), 200, ok(receive_shift(&own, "waiting")));

        let created =
            block_on(app.sideshift_receive_create("w1".into(), StableCoinDto::Usdt, StableNetworkDto::Tron, None))
                .unwrap();
        assert_eq!((created.id.as_str(), created.direction), (ID, TransferDirectionDto::Receive));
        assert_eq!((created.phase, created.is_terminal), (TransferPhaseDto::AwaitingDeposit, false));
        assert_eq!(created.deposit_address.as_deref(), Some(TRON));
        assert_eq!(created.counterparty_address, own);
        assert_eq!(created.amount_units, None, "nothing settled yet");
        assert_eq!(created.expires_at_ms, Some(1_800_000_000_000 + 15 * 60_000));
        let sent: Value = serde_json::from_slice(plat.http.last_request().unwrap().body.as_ref().unwrap()).unwrap();
        assert_eq!(sent["settle_address"], own.as_str());
        assert!(sent.get("refund_address").is_none());

        // Due at once.
        let status = url(&format!("/sideshift/shifts?ids={ID}"));
        plat.http.on_json(HttpMethod::Get, &status, 200, ok(json!([receive_shift(&own, "settled")])));
        let refresh = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert_eq!(refresh.changed, [ID]);
        assert_eq!(refresh.finished.len(), 1);
        let done = &refresh.finished[0];
        assert_eq!(
            (done.phase, done.is_terminal, done.status.as_str()),
            (TransferPhaseDto::Completed, true, "settled")
        );
        assert_eq!(done.amount_units, Some(2_450_000_000));
        assert_eq!(refresh.next_wakeup_ms, None);
        assert_eq!(refresh.transfers, std::slice::from_ref(done));

        // Nothing left to poll: no request.
        let sent = plat.http.requests().len();
        let again = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert!(again.changed.is_empty());
        assert_eq!(plat.http.requests().len(), sent);
        assert_eq!(block_on(app.sideshift_get("w1".into(), ID.into())).unwrap().as_ref(), Some(done));
        assert_eq!(block_on(app.sideshift_list("w2".into())).unwrap(), []);

        // The order reference never reaches storage.
        let keys = block_on(plat.kv.list_keys("sideshift/")).unwrap();
        assert_eq!(keys, [format!("sideshift/w1/{ID}")]);
        let raw = String::from_utf8(block_on(plat.kv.get(&keys[0])).unwrap().unwrap()).unwrap();
        assert!(!raw.contains("c3a4e1b2c4d5"), "{raw}");
    }

    #[test]
    fn restore_resumes_unfinished_transfers_once() {
        let (app, plat) = signed_in();
        let own = own_address(&app);
        plat.http.on_json(HttpMethod::Post, &url("/sideshift/shifts"), 200, ok(receive_shift(&own, "waiting")));
        block_on(app.sideshift_receive_create("w1".into(), StableCoinDto::Usdt, StableNetworkDto::Tron, None)).unwrap();

        // A new app over the same storage: nothing tracked until restored.
        let app2 = block_on(App::open(crate::testing::test_config(), plat.clone())).unwrap();
        let status = url(&format!("/sideshift/shifts?ids={ID}"));
        plat.http.on_json(HttpMethod::Get, &status, 200, ok(json!([receive_shift(&own, "pending")])));
        assert_eq!(block_on(app2.sideshift_refresh_due("w1".into())).unwrap().next_wakeup_ms, None);
        let restored = block_on(app2.sideshift_restore("w1".into())).unwrap();
        assert_eq!(restored.len(), 1);
        block_on(app2.sideshift_restore("w1".into())).unwrap();
        let refresh = block_on(app2.sideshift_refresh_due("w1".into())).unwrap();
        assert_eq!(refresh.transfers[0].phase, TransferPhaseDto::DepositDetected);
        assert_eq!(refresh.next_wakeup_ms, Some(1_800_000_000_000 + 15_000));
        let polls = plat.http.requests().iter().filter(|r| r.url == status).count();
        assert_eq!(polls, 1, "restored once, polled once");
    }

    #[test]
    fn a_receive_that_does_not_settle_to_the_wallet_is_refused() {
        let (app, plat) = signed_in();
        let own = own_address(&app);
        let mut shift = receive_shift(&own, "waiting");
        shift["settle_address"] = json!(own.replace("lq1qq", "lq1qp"));
        plat.http.on_json(HttpMethod::Post, &url("/sideshift/shifts"), 200, ok(shift));
        let e = block_on(app.sideshift_receive_create("w1".into(), StableCoinDto::Usdt, StableNetworkDto::Tron, None))
            .unwrap_err();
        assert_eq!((code(&e), e.code), ("shift_mismatch", ErrorCode::Service));
        assert!(block_on(app.sideshift_list("w1".into())).unwrap().is_empty());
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
            destination_memo: None,
            deposit_units: 10_050_000_000,
            max_fee_sat: 400,
        };
        let e = block_on(testnet.sideshift_send_execute("w1".into(), request.clone())).unwrap_err();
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
        let e = block_on(app.sideshift_send_execute("w1".into(), request)).unwrap_err();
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
        let e =
            block_on(app.sideshift_receive_create("w1".into(), StableCoinDto::Usdt, StableNetworkDto::Solana, None))
                .unwrap_err();
        assert_eq!((code(&e), e.code), ("outcome_unknown", ErrorCode::Timeout));
        plat.http.on_json(
            HttpMethod::Get,
            &url("/sideshift/permissions"),
            403,
            json!({"data": null, "error": "SideShift does not allow shifts from this location"}),
        );
        let e = block_on(app.sideshift_permissions()).unwrap_err();
        assert_eq!(code(&e), "region_blocked");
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
        let own = own_address(&app);
        plat.http.on_json(HttpMethod::Post, &url("/sideshift/shifts"), 200, ok(receive_shift(&own, "waiting")));
        block_on(app.sideshift_receive_create("w1".into(), StableCoinDto::Usdt, StableNetworkDto::Tron, None)).unwrap();
        block_on(app.secure_delete("mnemonic_mainWallet".into())).unwrap();

        block_on(app.wallet_forget()).unwrap();

        assert!(block_on(app.sideshift_list("w1".into())).unwrap().is_empty());
        let refresh = block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        assert_eq!(refresh.next_wakeup_ms, None, "nothing tracked");
    }
}
