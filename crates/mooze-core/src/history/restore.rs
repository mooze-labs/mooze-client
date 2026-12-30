//! Fills an empty list from the history of the backend, once per wallet.
//!
//! - Only a device with no PIX deposit and no transfer asks. That is
//!   decided once, at the first call, and stored: a deposit made while the
//!   pages come does not stop them.
//! - The cursor is stored after each page, so a stop (a spent quota, a
//!   closed app) goes on from the same place.
//! - After an error the next call asks nothing before
//!   [`RestoreOutcome::retry_at_ms`]. The host calls again then.
//! - After the last page the backend is not asked again. Forgetting the
//!   wallet deletes the state with the rest of its data.
//! - A record of the device is never replaced.

use serde::{Deserialize, Serialize};

use super::client::{HistoryClient, HistoryError};
use crate::pix::rules::status_from_server;
use crate::pix::store::{DepositRecord, DepositStore};
use crate::pix::{DepositStatus, TokenProvider};
use crate::ports::{Clock, HttpClient, KvStore, SecureStore};
use crate::sideshift::{recover_transfers, LiveReader, OrderRefStore, RecoverError, SideshiftClient, SideshiftStore};
use crate::store::json::put_json;
use crate::{Error, Result};

/// Key prefix of the state.
pub const HISTORY_PREFIX: &str = "history/";
const STATE_KEY: &str = "history/restore";

/// Wait after an error, doubled by each one in a row up to the longest.
const RETRY_MS: u64 = 30_000;
const MAX_RETRY_MS: u64 = 60 * 60_000;
/// Wait after a 429 without its `Retry-After`, and the longest one taken.
const QUOTA_RETRY_SECS: u64 = 60;
const MAX_QUOTA_RETRY_SECS: u64 = 48 * 60 * 60;
/// Wait while the backend does not have the route.
const NO_ROUTE_RETRY_MS: u64 = 6 * 60 * 60_000;
/// Wait of a banned user.
const BANNED_RETRY_MS: u64 = 24 * 60 * 60_000;

/// Most pages of one call: the quota of a day.
const MAX_PAGES_PER_CALL: usize = 20;

/// Times a page is asked again for a live status SideShift does not give.
/// Then its transfers are written with the last status of the backend, and
/// the tracker corrects them.
const LIVE_TRIES: u32 = 4;

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
struct RestoreState {
    /// Page to ask next. `None` for the first one.
    #[serde(default)]
    cursor: Option<String>,
    #[serde(default)]
    done: bool,
    #[serde(default)]
    retry_at_ms: u64,
    /// Errors in a row.
    #[serde(default)]
    failures: u32,
}

/// What one call did.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct RestoreOutcome {
    /// Deposits written.
    pub deposits: usize,
    /// Transfers written. The host restores its tracker.
    pub transfers: usize,
    /// Nothing is left to ask, now or later.
    pub done: bool,
    /// When to call again. `None` once done.
    pub retry_at_ms: Option<u64>,
    /// Code of what stopped this call, for the log.
    pub stopped: Option<&'static str>,
}

/// What ended the read of a page.
enum Stop {
    History(HistoryError),
    /// The backend did not give the shifts of the page.
    Shifts,
    /// SideShift did not give the status of some of them.
    LiveStatus,
    Storage(Error),
}

/// Fills the stores of one wallet.
pub struct HistoryRestore<H: HttpClient, T: TokenProvider, K: KvStore, S: SecureStore> {
    pub history: HistoryClient<H, T>,
    pub shifts: SideshiftClient<H, T>,
    pub live: LiveReader<H>,
    pub kv: K,
    pub deposits: DepositStore<K>,
    pub transfers: SideshiftStore<K>,
    pub orders: OrderRefStore<S>,
    /// False off mainnet, where SideShift has nothing.
    pub with_transfers: bool,
}

impl<H: HttpClient, T: TokenProvider, K: KvStore, S: SecureStore> HistoryRestore<H, T, K, S> {
    /// Asks the pages left, unless the list is complete or it is too soon.
    /// Fails only when the store does.
    pub async fn run<C: Clock>(&self, clock: &C) -> Result<RestoreOutcome> {
        let mut out = RestoreOutcome::default();
        let mut state = self.state().await?;
        let mut began_again = false;
        let mut pages = 0;
        while !state.done && clock.now_ms() >= state.retry_at_ms {
            let read = self.page(&state, clock.now_ms(), &mut out).await;
            let now = clock.now_ms();
            pages += 1;
            match read {
                Ok(None) => state = RestoreState { done: true, ..Default::default() },
                Ok(Some(next)) => {
                    let retry_at_ms =
                        if pages < MAX_PAGES_PER_CALL { 0 } else { now.saturating_add(QUOTA_RETRY_SECS * 1000) };
                    state = RestoreState { cursor: Some(next), retry_at_ms, ..Default::default() };
                }
                Err(Stop::Storage(error)) => return Err(error),
                Err(Stop::History(HistoryError::BadCursor)) if state.cursor.is_some() && !began_again => {
                    // What is stored already is skipped on the way.
                    began_again = true;
                    state.cursor = None;
                }
                Err(stop) => {
                    out.stopped = Some(code_of(&stop));
                    state = after_error(state, &stop, now);
                }
            }
            self.save(&state).await?;
        }
        out.done = state.done;
        out.retry_at_ms = (!state.done).then_some(state.retry_at_ms);
        Ok(out)
    }

    /// The stored state, or the decision of the first call. An unreadable
    /// state is decided again.
    async fn state(&self) -> Result<RestoreState> {
        let stored = self.kv.get(STATE_KEY).await?.and_then(|bytes| serde_json::from_slice(&bytes).ok());
        if let Some(state) = stored {
            return Ok(state);
        }
        let empty = self.deposits.get_deposits(None, None).await?.is_empty() && self.transfers.list().await?.is_empty();
        let state = RestoreState { done: !empty, ..Default::default() };
        self.save(&state).await?;
        Ok(state)
    }

    async fn save(&self, state: &RestoreState) -> Result<()> {
        put_json(&self.kv, STATE_KEY, state).await
    }

    /// Reads and stores one page. The next cursor, `None` after the last.
    async fn page(
        &self,
        state: &RestoreState,
        now_ms: u64,
        out: &mut RestoreOutcome,
    ) -> std::result::Result<Option<String>, Stop> {
        let page = self.history.page(state.cursor.as_deref()).await.map_err(Stop::History)?;
        for deposit in page.deposits {
            out.deposits += usize::from(self.keep_deposit(deposit, now_ms).await.map_err(Stop::Storage)?);
        }
        if self.with_transfers && !page.shift_ids.is_empty() {
            let last_try = state.failures >= LIVE_TRIES;
            let recovered = recover_transfers(
                &self.shifts,
                &self.live,
                &self.transfers,
                &self.orders,
                &page.shift_ids,
                last_try,
                now_ms,
            )
            .await
            .map_err(|error| match error {
                RecoverError::Backend(_) => Stop::Shifts,
                RecoverError::Storage(error) => Stop::Storage(error),
            })?;
            out.transfers += recovered.written;
            if recovered.undecided > 0 {
                return Err(Stop::LiveStatus);
            }
        }
        if page.next_cursor.is_some() && page.next_cursor == state.cursor {
            // The same page again and again would spend the quota.
            return Err(Stop::History(HistoryError::Unavailable));
        }
        Ok(page.next_cursor)
    }

    /// Writes a deposit the device does not know. True when written.
    async fn keep_deposit(&self, mut deposit: DepositRecord, now_ms: u64) -> Result<bool> {
        if self.deposits.get_deposit(&deposit.deposit_id).await?.is_some() {
            return Ok(false);
        }
        deposit.created_at_ms = deposit.created_at_ms.min(now_ms);
        let status = DepositStatus::from_api_str(&deposit.status);
        if status_from_server(status, deposit.created_at_ms, now_ms) == DepositStatus::ExpiredLocal {
            deposit.status = DepositStatus::ExpiredLocal.as_api_str().to_owned();
        }
        self.deposits.import(&deposit).await?;
        Ok(true)
    }
}

fn code_of(stop: &Stop) -> &'static str {
    match stop {
        Stop::History(HistoryError::RateLimited { .. }) => "rate_limited",
        Stop::History(HistoryError::BadCursor) => "bad_cursor",
        Stop::History(HistoryError::Banned) => "banned",
        Stop::History(HistoryError::NoRoute) => "no_route",
        Stop::History(HistoryError::Unavailable) => "unavailable",
        Stop::Shifts => "shifts_unavailable",
        Stop::LiveStatus => "live_status_unavailable",
        Stop::Storage(_) => "storage",
    }
}

/// The state after an error: the same page, later.
fn after_error(state: RestoreState, stop: &Stop, now_ms: u64) -> RestoreState {
    let mut failures = state.failures;
    let wait_ms = match stop {
        Stop::History(HistoryError::RateLimited { retry_after_secs }) => {
            retry_after_secs.unwrap_or(QUOTA_RETRY_SECS).clamp(1, MAX_QUOTA_RETRY_SECS) * 1000
        }
        Stop::History(HistoryError::Banned) => BANNED_RETRY_MS,
        Stop::History(HistoryError::NoRoute) => NO_ROUTE_RETRY_MS,
        _ => {
            failures = failures.saturating_add(1);
            RETRY_MS.saturating_mul(1 << (failures - 1).min(10)).min(MAX_RETRY_MS)
        }
    };
    RestoreState { retry_at_ms: now_ms.saturating_add(wait_ms), failures, ..state }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use serde_json::{json, Value};

    use super::*;
    use crate::history::client::tests::{page_json, page_url, pix_item, swap_item, BASE};
    use crate::pix::client::tests::StaticToken;
    use crate::ports::HttpMethod;
    use crate::sideshift::entities::tests::shift_json;
    use crate::sideshift::live::tests::{live_json, live_url, ORDER};
    use crate::sideshift::store::tests::{send_record, ID};
    use crate::sideshift::{ShiftStatus, TransferPhase, ORDER_REF_PREFIX};
    use crate::store::wipe_wallet_data;
    use crate::testing::{block_on, FixedClock, MemoryKv, MockHttp};

    /// 2026-12-30T12:00:00Z.
    const NOW: u64 = 1_798_632_000_000;
    const DAY: &str = "2026-12-28T09:30:00Z";
    const DAY_MS: u64 = 1_798_450_200_000;

    struct Device {
        http: MockHttp,
        kv: MemoryKv,
        secure: MemoryKv,
        clock: FixedClock,
    }

    impl Device {
        fn new() -> Self {
            Self { http: MockHttp::new(), kv: MemoryKv::new(), secure: MemoryKv::new(), clock: FixedClock::new(NOW) }
        }

        fn restore(&self) -> HistoryRestore<MockHttp, StaticToken, MemoryKv, MemoryKv> {
            HistoryRestore {
                history: HistoryClient::new(self.http.clone(), StaticToken("jwt-1"), BASE),
                shifts: SideshiftClient::new(self.http.clone(), StaticToken("jwt-1"), BASE),
                live: LiveReader::new(self.http.clone()),
                kv: self.kv.clone(),
                deposits: self.deposits(),
                transfers: self.transfers(),
                orders: OrderRefStore::new(self.secure.clone(), "w1"),
                with_transfers: true,
            }
        }

        fn run(&self) -> RestoreOutcome {
            block_on(self.restore().run(&self.clock)).unwrap()
        }

        fn deposits(&self) -> DepositStore<MemoryKv> {
            DepositStore::new(self.kv.clone())
        }

        fn transfers(&self) -> SideshiftStore<MemoryKv> {
            SideshiftStore::new(self.kv.clone(), "w1")
        }

        fn page(&self, cursor: Option<&str>, items: Vec<Value>, next: Option<&str>) {
            self.http.on_json(HttpMethod::Get, &page_url(cursor), 200, page_json(items, next));
        }

        fn fails_once(&self, cursor: Option<&str>, status: u16, headers: &[(&str, &str)]) {
            self.http.once_response(HttpMethod::Get, &page_url(cursor), status, headers, json!({"data": null}));
        }

        /// The backend's shifts by id, each the fixture with a patch.
        fn shifts(&self, shifts: &[(&str, Value)]) {
            let query: Vec<String> = shifts.iter().map(|(id, _)| format!("ids={id}")).collect();
            let list: Vec<Value> = shifts
                .iter()
                .map(|(id, patch)| {
                    let mut shift = shift_json();
                    shift["id"] = json!(id);
                    for (k, v) in patch.as_object().unwrap() {
                        shift[k] = v.clone();
                    }
                    shift
                })
                .collect();
            let url = format!("{BASE}/sideshift/shifts?{}", query.join("&"));
            self.http.on_json(HttpMethod::Get, &url, 200, json!({"data": list}));
        }

        fn live(&self, order: &str, status: &str, patch: Value) {
            let mut reply = live_json(order, status);
            for (k, v) in patch.as_object().unwrap() {
                reply[k] = v.clone();
            }
            self.http.on_json(HttpMethod::Get, &live_url(order), 200, reply);
        }

        fn deposit_ids(&self) -> Vec<String> {
            block_on(self.deposits().get_deposits(None, None)).unwrap().into_iter().map(|d| d.deposit_id).collect()
        }

        fn asked(&self) -> usize {
            self.http.requests().len()
        }
    }

    #[test]
    fn an_empty_list_is_filled_page_by_page_and_never_asked_again() {
        let d = Device::new();
        d.page(None, vec![pix_item("p2", "finished", DAY)], Some("c1"));
        d.page(Some("c1"), vec![pix_item("p1", "refunded", "2026-01-02T00:00:00Z")], None);

        let out = d.run();

        assert_eq!(out, RestoreOutcome { deposits: 2, done: true, ..Default::default() });
        assert_eq!(d.deposit_ids(), ["p2", "p1"]);
        let newest = block_on(d.deposits().get_deposit("p2")).unwrap().unwrap();
        assert_eq!((newest.created_at_ms, newest.status.as_str(), newest.pix_key.as_str()), (DAY_MS, "finished", ""));
        assert_eq!((newest.asset_amount, newest.blockchain_txid.as_deref()), (Some(9_900_000_000), Some("ab12")));
        assert_eq!(d.asked(), 2);

        // Not even when the list is empty again.
        assert_eq!(d.run(), RestoreOutcome { done: true, ..Default::default() });
        assert_eq!(d.asked(), 2);
    }

    #[test]
    fn a_device_with_a_list_asks_nothing() {
        let with_deposit = Device::new();
        block_on(with_deposit.deposits().add_new_deposit("p1", "code", "x", 100, NOW)).unwrap();
        let with_transfer = Device::new();
        block_on(with_transfer.transfers().create(send_record(ID, NOW))).unwrap();
        for d in [with_deposit, with_transfer] {
            assert!(d.run().done);
            assert_eq!(d.asked(), 0);
        }
    }

    #[test]
    fn a_deposit_made_meanwhile_stops_nothing_and_keeps_its_record() {
        let d = Device::new();
        d.fails_once(None, 503, &[]);
        assert!(!d.run().done);
        block_on(d.deposits().add_new_deposit("p1", "code", crate::domain::DEPIX_ASSET_ID, 100, NOW)).unwrap();
        d.page(None, vec![pix_item("p1", "finished", DAY), pix_item("p0", "finished", DAY)], None);
        d.clock.set(NOW + RETRY_MS);

        let out = d.run();

        assert_eq!((out.deposits, out.done), (1, true));
        let own = block_on(d.deposits().get_deposit("p1")).unwrap().unwrap();
        assert_eq!((own.pix_key.as_str(), own.amount_in_cents, own.created_at_ms), ("code", 100, NOW));
    }

    #[test]
    fn a_spent_quota_goes_on_from_the_same_cursor_after_the_wait() {
        let d = Device::new();
        d.page(None, vec![pix_item("p2", "finished", DAY)], Some("c1"));
        d.page(Some("c1"), vec![pix_item("p1", "finished", DAY)], None);
        d.fails_once(Some("c1"), 429, &[("retry-after", "3700")]);

        let out = d.run();
        assert_eq!((out.deposits, out.done, out.stopped), (1, false, Some("rate_limited")));
        assert_eq!(out.retry_at_ms, Some(NOW + 3_700_000));

        // Too soon: nothing is asked, also after a restart of the app.
        d.clock.set(NOW + 3_699_999);
        let asked = d.asked();
        assert_eq!(d.run(), RestoreOutcome { retry_at_ms: Some(NOW + 3_700_000), ..Default::default() });
        assert_eq!(d.asked(), asked);

        d.clock.set(NOW + 3_700_000);
        assert_eq!((d.run().done, d.asked()), (true, asked + 1));
        assert_eq!(d.http.last_request().unwrap().url, page_url(Some("c1")));
        assert_eq!(d.deposit_ids().len(), 2);
    }

    #[test]
    fn each_error_has_its_wait() {
        for (status, headers, code, wait) in [
            (429, &[][..], "rate_limited", 60_000),
            (429, &[("retry-after", "0")][..], "rate_limited", 1_000),
            (429, &[("retry-after", "99999999")][..], "rate_limited", 48 * 3_600_000),
            (403, &[][..], "banned", 24 * 3_600_000),
            (404, &[][..], "no_route", 6 * 3_600_000),
            (400, &[][..], "bad_cursor", 30_000),
            (401, &[][..], "unavailable", 30_000),
            (500, &[][..], "unavailable", 30_000),
        ] {
            let d = Device::new();
            d.fails_once(None, status, headers);
            let out = d.run();
            assert_eq!((out.stopped, out.retry_at_ms), (Some(code), Some(NOW + wait)), "{status} {headers:?}");
            assert_eq!(d.asked(), 1);
        }
    }

    #[test]
    fn errors_in_a_row_wait_longer_up_to_an_hour() {
        let d = Device::new();
        d.http.on_json(HttpMethod::Get, &page_url(None), 503, json!({}));
        let mut waits = Vec::new();
        for _ in 0..9 {
            let now = d.clock.now_ms();
            let at = d.run().retry_at_ms.unwrap();
            waits.push((at - now) / 1000);
            d.clock.set(at);
        }
        assert_eq!(waits, [30, 60, 120, 240, 480, 960, 1920, 3600, 3600]);
    }

    #[test]
    fn a_refused_cursor_begins_again_once() {
        let d = Device::new();
        d.page(None, vec![pix_item("p1", "finished", DAY)], Some("c1"));
        d.http.on_json(HttpMethod::Get, &page_url(Some("c1")), 400, json!({"error": "Invalid cursor"}));

        let out = d.run();

        // First page, refused cursor, first page, refused cursor: stop.
        assert_eq!(d.asked(), 4);
        assert_eq!((out.deposits, out.stopped, out.retry_at_ms), (1, Some("bad_cursor"), Some(NOW + RETRY_MS)));
    }

    #[test]
    fn a_server_that_repeats_a_page_does_not_spend_the_quota() {
        let d = Device::new();
        d.page(None, vec![], Some("c1"));
        d.page(Some("c1"), vec![], Some("c1"));
        let out = d.run();
        assert_eq!((d.asked(), out.stopped, out.done), (2, Some("unavailable"), false));

        // Two cursors in turn: one call ends after the pages of a day.
        let d = Device::new();
        d.page(None, vec![], Some("c1"));
        d.page(Some("c1"), vec![], Some("c2"));
        d.page(Some("c2"), vec![], Some("c1"));
        let out = d.run();
        assert_eq!((d.asked(), out.retry_at_ms), (MAX_PAGES_PER_CALL, Some(NOW + 60_000)));
    }

    #[test]
    fn an_open_code_past_its_time_reads_as_expired_on_the_device() {
        let d = Device::new();
        let items = vec![pix_item("old", "pending", DAY), pix_item("new", "pending", "2026-12-30T11:59:00Z")];
        d.page(None, items, None);
        d.run();
        let status = |id: &str| block_on(d.deposits().get_deposit(id)).unwrap().unwrap().status;
        assert_eq!((status("old").as_str(), status("new").as_str()), ("expired_local", "pending"));
    }

    #[test]
    fn a_transfer_comes_back_with_its_live_status_and_its_own_dates() {
        let d = Device::new();
        d.page(None, vec![swap_item(ID)], None);
        d.shifts(&[(ID, json!({}))]);
        d.live(
            ORDER,
            "settled",
            json!({"depositHash": "dd", "settleHash": "ee", "depositReceivedAt": "2026-12-05T02:03:00.000Z"}),
        );

        let out = d.run();

        assert_eq!((out.transfers, out.done), (1, true));
        let record = block_on(d.transfers().get(ID)).unwrap().unwrap();
        assert_eq!((record.phase, record.shift.status), (TransferPhase::Completed, ShiftStatus::Settled));
        // The addresses are the backend's, not the ones of the live reply.
        assert_eq!(record.counterparty_address, "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t");
        assert_eq!(record.shift.deposit_address.as_deref(), Some("lq1-deposit"));
        assert_eq!(record.refund_address.as_deref(), Some("lq1-refund"));
        assert_eq!(record.deposit_units, Some(10_050_000_000));
        assert_eq!(record.shift.settle_hash.as_deref(), Some("ee"));
        // The app did not pay it here.
        assert_eq!((&record.funding_txid, &record.funding_op_id), (&None, &None));
        // 2026-12-05T02:00:00Z and three minutes later, not today.
        assert_eq!((record.created_at_ms, record.updated_at_ms), (1_796_436_000_000, 1_796_436_180_000));
        // An ended transfer needs no reference, and no store has it in plain.
        assert!(block_on(d.secure.list_keys(ORDER_REF_PREFIX)).unwrap().is_empty());
        for key in block_on(d.kv.list_keys("")).unwrap() {
            let value = String::from_utf8(block_on(d.kv.get(&key)).unwrap().unwrap()).unwrap();
            assert!(!value.contains(ORDER) && !value.contains("provider_id\":\""), "{key}");
        }
    }

    #[test]
    fn a_transfer_still_moving_keeps_its_reference_to_be_followed() {
        let d = Device::new();
        d.page(None, vec![swap_item(ID)], None);
        d.shifts(&[(ID, json!({}))]);
        d.live(ORDER, "processing", json!({}));
        d.run();
        let record = block_on(d.transfers().get(ID)).unwrap().unwrap();
        assert_eq!((record.phase, record.updated_at_ms), (TransferPhase::Processing, NOW));
        let kept = block_on(OrderRefStore::new(d.secure.clone(), "w1").get(ID)).unwrap();
        assert_eq!(kept, crate::sideshift::OrderRef::new(ORDER));
    }

    #[test]
    fn an_expired_transfer_dates_from_its_deadline() {
        let d = Device::new();
        d.page(None, vec![swap_item(ID)], None);
        d.shifts(&[(ID, json!({}))]);
        d.live(ORDER, "expired", json!({}));
        d.run();
        let record = block_on(d.transfers().get(ID)).unwrap().unwrap();
        assert_eq!((record.phase, record.updated_at_ms), (TransferPhase::Expired, 1_796_436_900_000));
        assert!(block_on(d.secure.list_keys(ORDER_REF_PREFIX)).unwrap().is_empty());
    }

    #[test]
    fn only_the_transfers_of_the_app_come_back() {
        let d = Device::new();
        d.page(None, vec![swap_item("btc"), swap_item("doge"), swap_item("in")], None);
        d.shifts(&[
            (
                "btc",
                json!({"status": "settled", "deposit_coin": "BTC", "deposit_network": "bitcoin", "settle_coin": "USDT",
                       "settle_network": "liquid", "settle_address": "lq1-mine", "deposit_amount": "0.01"}),
            ),
            ("doge", json!({"status": "settled", "settle_coin": "DOGE", "settle_network": "doge"})),
            ("in", json!({"status": "settled", "deposit_network": "tron", "settle_network": "liquid"})),
        ]);
        assert_eq!(d.run().transfers, 1);
        let list = block_on(d.transfers().list()).unwrap();
        assert_eq!(list.iter().map(|r| r.id.as_str()).collect::<Vec<_>>(), ["btc"]);
        assert!(list[0].swap_pair().is_some());
        assert_eq!((list[0].deposit_units, list[0].counterparty_address.as_str()), (Some(1_000_000), "lq1-mine"));
        // A status that is final already is not asked at SideShift.
        assert!(d.http.requests().iter().all(|r| r.url.starts_with(BASE)));
    }

    #[test]
    fn without_the_live_status_the_page_waits_then_takes_the_one_of_the_backend() {
        let d = Device::new();
        d.page(None, vec![swap_item("a"), swap_item("b"), pix_item("p1", "finished", DAY)], Some("c1"));
        d.page(Some("c1"), vec![], None);
        d.shifts(&[("a", json!({"provider_id": "oa"})), ("b", json!({"provider_id": "ob"}))]);
        d.shifts(&[("b", json!({"provider_id": "ob"}))]);
        d.live("oa", "settled", json!({}));
        d.http.on_json(HttpMethod::Get, &live_url("ob"), 503, json!({}));

        // The one that answered and the deposits are there at once.
        let out = d.run();
        assert_eq!((out.deposits, out.transfers, out.stopped), (1, 1, Some("live_status_unavailable")));
        let mut out = out;
        for _ in 1..LIVE_TRIES {
            assert!(block_on(d.transfers().get("b")).unwrap().is_none());
            d.clock.set(out.retry_at_ms.unwrap());
            out = d.run();
            assert_eq!((out.transfers, out.stopped), (0, Some("live_status_unavailable")));
        }
        d.clock.set(out.retry_at_ms.unwrap());
        let out = d.run();
        assert_eq!((out.transfers, out.done), (1, true));
        let record = block_on(d.transfers().get("b")).unwrap().unwrap();
        assert_eq!(record.phase, TransferPhase::AwaitingDeposit);
        assert!(block_on(OrderRefStore::new(d.secure.clone(), "w1").get("b")).unwrap().is_some());
    }

    #[test]
    fn an_order_sideshift_does_not_know_is_kept_as_the_backend_saw_it() {
        let d = Device::new();
        d.page(None, vec![swap_item(ID)], None);
        d.shifts(&[(ID, json!({}))]);
        d.http.on_json(HttpMethod::Get, &live_url(ORDER), 404, json!({}));
        let out = d.run();
        assert_eq!((out.transfers, out.done), (1, true));
    }

    #[test]
    fn without_the_shifts_the_page_is_asked_again() {
        let d = Device::new();
        d.page(None, vec![swap_item(ID)], Some("c1"));
        let out = d.run();
        assert_eq!((out.stopped, out.retry_at_ms), (Some("shifts_unavailable"), Some(NOW + RETRY_MS)));
        d.shifts(&[(ID, json!({"status": "settled"}))]);
        d.page(Some("c1"), vec![], None);
        d.clock.set(NOW + RETRY_MS);
        let out = d.run();
        assert_eq!((out.transfers, out.done), (1, true));
    }

    #[test]
    fn off_mainnet_only_the_deposits_come_back() {
        let d = Device::new();
        d.page(None, vec![swap_item(ID), pix_item("p1", "finished", DAY)], None);
        let restore = HistoryRestore { with_transfers: false, ..d.restore() };
        let out = block_on(restore.run(&d.clock)).unwrap();
        assert_eq!((out.deposits, out.transfers, out.done, d.asked()), (1, 0, true, 1));
    }

    #[test]
    fn a_forgotten_wallet_decides_again() {
        let d = Device::new();
        d.page(None, vec![pix_item("p1", "finished", DAY)], None);
        d.run();
        assert!(block_on(wipe_wallet_data(&d.kv)).is_complete());
        assert!(d.deposit_ids().is_empty());
        assert_eq!((d.run().deposits, d.asked()), (1, 2));
    }

    #[test]
    fn an_unreadable_state_is_decided_again() {
        let d = Device::new();
        block_on(d.kv.put(STATE_KEY, b"{".to_vec())).unwrap();
        d.page(None, vec![], None);
        assert!(d.run().done);
    }
}
