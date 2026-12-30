//! The PIX deposits and the SideShift transfers of the user, read back from
//! the backend when the device has none (see `mooze_core::history`).
//!
//! Mobile only, like the `sideshift_*` methods: not in
//! `for_each_app_method!`. The facade runs no timer: the host calls
//! `history_restore` when the app is ready, and again at `retry_at_ms`.

use std::future::Future;
use std::sync::Arc;

use futures::future::{select, Either};
use mooze_core::domain::AppNetwork;
use mooze_core::history::{HistoryClient, HistoryRestore};
use mooze_core::pix::{DepositStore, TokenProvider};
use mooze_core::ports::MaybeSend;
use mooze_core::sideshift::{LiveReader, OrderRefStore, SideshiftClient, SideshiftStore};
use tokio::sync::{watch, Mutex, MutexGuard};

use super::{auth, App, Inner};
use crate::dto::HistoryRestoreDto;
use crate::{Platform, Result};

/// One restore at a time, and how a wallet that is being forgotten stops it.
pub(crate) struct HistoryState {
    running: Mutex<()>,
    stop: watch::Sender<()>,
}

impl Default for HistoryState {
    fn default() -> Self {
        Self { running: Mutex::new(()), stop: watch::Sender::new(()) }
    }
}

impl HistoryState {
    /// Stops the restore that runs, wherever it waits, and keeps the next
    /// one out while the guard lives: nothing is written meanwhile.
    pub(crate) async fn hold(&self) -> MutexGuard<'_, ()> {
        self.stop.send_replace(());
        self.running.lock().await
    }
}

/// The session, built only when a page is asked: most calls ask none.
struct LazySession<P: Platform>(Arc<Inner<P>>);

impl<P: Platform> TokenProvider for LazySession<P> {
    fn token(&self) -> impl Future<Output = mooze_core::Result<String>> + MaybeSend {
        let inner = self.0.clone();
        async move {
            let auth = auth(&inner).await.map_err(|e| mooze_core::Error::Session(e.message))?;
            mooze_core::api::SessionProvider::access_token(&auth.session).await
        }
    }
}

impl<P: Platform> App<P> {
    /// Fills an empty device with the user's PIX deposits and SideShift
    /// transfers from the backend: after a reinstall, or on a new device
    /// with the same seed.
    ///
    /// Asks nothing when the device had records at the first call, when the
    /// list is complete, or before the `retry_at_ms` of the last call. The
    /// reads stop at a spent quota or an error and go on from there later.
    /// Fails only when the storage does.
    ///
    /// A restored deposit has no PIX code: the backend does not keep it.
    /// `wallet_forget` stops a restore that runs; it then returns with
    /// nothing done.
    pub async fn history_restore(&self, wallet_id: String) -> Result<HistoryRestoreDto> {
        let inner = &self.inner;
        // Before the lock: a stop while this waits for it counts too.
        let mut stop = inner.history.stop.subscribe();
        let _one_at_a_time = inner.history.running.lock().await;
        let platform = &inner.platform;
        let base_url = inner.api_base_url();
        let restore = HistoryRestore {
            history: HistoryClient::new(platform.http(), LazySession(inner.clone()), &base_url),
            shifts: SideshiftClient::new(platform.http(), LazySession(inner.clone()), &base_url),
            live: LiveReader::new(platform.http()),
            kv: platform.kv(),
            deposits: DepositStore::new(platform.kv()),
            transfers: SideshiftStore::new(platform.kv(), &wallet_id),
            orders: OrderRefStore::new(platform.secure(), &wallet_id),
            with_transfers: inner.network == AppNetwork::Mainnet,
        };
        let clock = platform.clock();
        // The stop first: once asked, nothing more is written. `Box::pin`,
        // because the bridge's generator cannot parse what `pin!` expands to.
        let done = match select(Box::pin(stop.changed()), Box::pin(restore.run(&clock))).await {
            Either::Left(_) => Ok(HistoryRestoreDto {
                deposits: 0,
                transfers: 0,
                done: false,
                retry_at_ms: None,
                stopped: Some("wallet_forgotten".to_owned()),
            }),
            Either::Right((outcome, _)) => outcome.map(Into::into).map_err(Into::into),
        };
        done
    }
}

#[cfg(test)]
mod tests {
    use futures::FutureExt;
    use mooze_core::domain::DEPIX_ASSET_ID;
    use mooze_core::ports::{HttpMethod, KvStore};
    use mooze_core::testing::block_on;
    use serde_json::{json, Value};

    use crate::dto::{AppConfig, HistoryRestoreDto, NetworkDto};
    use crate::testing::{open_test_app, test_config, TestPlatform, ABANDON, JWT_1};
    use crate::App;

    const ID: &str = "6f1c3a4e-1b2c-4d5e-8f90-123456789abc";
    const LIVE: &str = "https://sideshift.ai/api/v2/shifts/c3a4e1b2c4d5";

    fn url(path: &str) -> String {
        format!("{}{path}", mooze_core::api::DEFAULT_BASE_URL)
    }

    fn page(next: Option<&str>) -> Value {
        json!({"data": {"items": [
            {"type": "pix", "id": "p1", "created_at": "2027-01-15T07:59:00Z", "status": "pending",
             "asset": DEPIX_ASSET_ID, "amount_in_cents": 5000, "asset_amount": null, "blockchain_txid": null},
            {"type": "swap", "id": ID, "provider_id": "c3a4e1b2c4d5"}
        ], "next_cursor": next}, "error": null})
    }

    fn shift() -> Value {
        json!({"data": [{
            "id": ID, "provider_id": "c3a4e1b2c4d5", "type": "fixed", "status": "waiting",
            "deposit_coin": "USDT", "deposit_network": "liquid", "settle_coin": "USDT", "settle_network": "tron",
            "settle_address": "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", "refund_address": "lq1-refund",
            "deposit_address": "lq1-deposit", "deposit_amount": "100.5", "settle_amount": "96.7",
            "expires_at": "2027-01-15T08:15:00Z", "created_at": "2027-01-15T07:55:00Z",
            "updated_at": "2027-01-15T07:55:00Z"
        }]})
    }

    fn signed_in(config: AppConfig) -> (App<TestPlatform>, TestPlatform) {
        let (platform, _exec) = TestPlatform::new();
        let app = block_on(App::open(config, platform.clone())).unwrap();
        platform.secure_insert("mnemonic_mainWallet", ABANDON);
        platform.secure_insert("jwt", JWT_1);
        platform.secure_insert("refresh_token", "rt");
        (app, platform)
    }

    fn serve(platform: &TestPlatform) {
        let http = &platform.http;
        http.on_json(HttpMethod::Get, &url("/transactions/history?limit=50"), 200, page(None));
        http.on_json(HttpMethod::Get, &url(&format!("/sideshift/shifts?ids={ID}")), 200, shift());
        http.on_json(HttpMethod::Get, LIVE, 200, json!({"id": "c3a4e1b2c4d5", "status": "processing"}));
    }

    #[test]
    fn a_reinstalled_wallet_gets_its_lists_back_and_follows_what_moves() {
        let (app, platform) = signed_in(test_config());
        serve(&platform);

        let got = block_on(app.history_restore("w1".into())).unwrap();

        let all = HistoryRestoreDto { deposits: 1, transfers: 1, done: true, retry_at_ms: None, stopped: None };
        assert_eq!(got, all);
        let deposits = block_on(app.pix_list_deposits(None, None)).unwrap();
        assert_eq!((deposits[0].deposit_id.as_str(), deposits[0].pix_key.as_str()), ("p1", ""));
        assert_eq!(block_on(app.pix_resume_polls()).unwrap(), 1);
        let transfers = block_on(app.sideshift_restore("w1".into())).unwrap();
        assert_eq!((transfers.len(), transfers[0].is_terminal), (1, false));
        // Followed live from now on, without the backend.
        let asked = platform.http.requests().len();
        block_on(app.sideshift_refresh_due("w1".into())).unwrap();
        let sent: Vec<String> = platform.http.requests()[asked..].iter().map(|r| r.url.clone()).collect();
        assert_eq!(sent, [LIVE]);

        // Complete: no request more.
        let asked = platform.http.requests().len();
        assert!(block_on(app.history_restore("w1".into())).unwrap().done);
        assert_eq!(platform.http.requests().len(), asked);
    }

    #[test]
    fn without_a_session_the_restore_waits_and_keeps_its_turn() {
        let (app, platform) = open_test_app();
        let got = block_on(app.history_restore("w1".into())).unwrap();
        assert_eq!((got.done, got.stopped.as_deref()), (false, Some("unavailable")));
        assert_eq!(got.retry_at_ms, Some(1_800_000_030_000));
        assert!(platform.http.requests().iter().all(|r| !r.url.contains("/transactions/history")));
    }

    #[test]
    fn off_mainnet_the_transfers_are_left_out() {
        let (app, platform) = signed_in(AppConfig { network: NetworkDto::Testnet, ..test_config() });
        serve(&platform);
        let got = block_on(app.history_restore("w1".into())).unwrap();
        assert_eq!((got.deposits, got.transfers, got.done), (1, 0, true));
    }

    #[test]
    fn forgetting_the_wallet_stops_the_restore_before_it_writes_more() {
        let (app, platform) = signed_in(test_config());
        serve(&platform);
        platform.http.on_stall(HttpMethod::Get, &url(&format!("/sideshift/shifts?ids={ID}")));
        block_on(async {
            let mut running = Box::pin(app.history_restore("w1".into()));
            // It waits for the shifts, with the deposit of the page written.
            assert!((&mut running).now_or_never().is_none());
            assert_eq!(app.pix_list_deposits(None, None).await.unwrap().len(), 1);

            app.secure_delete("mnemonic_mainWallet".into()).await.unwrap();
            let (forgotten, stopped) = futures::join!(app.wallet_forget(), running);

            forgotten.unwrap();
            assert_eq!(stopped.unwrap().stopped.as_deref(), Some("wallet_forgotten"));
            let left = platform.kv.list_keys("").await.unwrap();
            assert!(!left.iter().any(|k| k.starts_with("pix/") || k.starts_with("history/")), "{left:?}");
        });
    }
}
