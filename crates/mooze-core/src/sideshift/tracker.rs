//! Which transfers to poll, and when.
//!
//! The tracker is pure state and owns no timer. It keeps the last shift of
//! each unfinished transfer and its next poll time; the host calls
//! [`SideshiftTracker::refresh`] at [`SideshiftTracker::next_wakeup_ms`].
//!
//! - The status is read live from SideShift ([`super::live`]). The backend
//!   ([`ShiftReserve`]) stands in for a read that fails, with the last
//!   status it saw, which can be old.
//! - A moving shift is polled at [`poll_interval_ms`] of its status.
//! - A live read that fails reschedules with a growing delay up to
//!   [`MAX_BACKOFF_MS`], whatever the backend answered in its place. The
//!   shift keeps its last status.
//! - A final status (settled, refunded, rejected) ends the polling.
//! - An expired shift keeps a slow poll, because a late deposit is still
//!   processed or refunded, until [`EXPIRED_WATCH_MS`] after `expires_at`.
//! - A status never moves back ([`merge_shift`]).

use std::collections::{BTreeMap, BTreeSet};
use std::future::Future;

use super::client::{SideshiftClient, MAX_STATUS_IDS};
use super::entities::{ShiftStatus, SideshiftShift};
use super::live::LiveReader;
use super::order_ref::{OrderRef, OrderRefStore};
use super::rules::{parse_rfc3339_ms, poll_interval_ms};
use super::store::{merge_shift, progress_rank, SideshiftStore, TransferRecord};
use crate::pix::TokenProvider;
use crate::ports::{HttpClient, KvStore, MaybeSend, MaybeSync, SecureStore};
use crate::Result;

/// How long an expired shift is still polled after `expires_at`.
pub const EXPIRED_WATCH_MS: u64 = 48 * 60 * 60 * 1000;

/// Longest wait after transport errors. A status with a longer interval
/// keeps its own.
pub const MAX_BACKOFF_MS: u64 = 10 * 60 * 1000;

/// Highest doubling of the interval after errors.
const MAX_BACKOFF_STEPS: u32 = 6;

#[derive(Debug, Clone)]
struct Entry {
    shift: SideshiftShift,
    next_poll_at: u64,
    /// Polls in a row that brought no answer for this shift.
    failures: u32,
}

/// What one status reply changed.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct TrackerUpdate {
    /// Merged shifts that changed. Persist them.
    pub changed: Vec<SideshiftShift>,
    /// Ids no longer polled: a final status, or expired for good.
    pub finished: Vec<String>,
}

/// What [`SideshiftTracker::refresh`] did.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct RefreshOutcome {
    /// Records that changed, as stored now.
    pub changed: Vec<TransferRecord>,
    /// Ids no longer polled.
    pub finished: Vec<String>,
}

/// The backend, as the reserve of the live read.
pub trait ShiftReserve: MaybeSend + MaybeSync {
    /// The last status the backend saw of each of `ids` (at most
    /// [`MAX_STATUS_IDS`]), with their order reference. Unknown ids are
    /// absent.
    fn last_seen(&self, ids: &[String]) -> impl Future<Output = Result<Vec<SideshiftShift>>> + MaybeSend;
}

impl<H: HttpClient, T: TokenProvider> ShiftReserve for SideshiftClient<H, T> {
    fn last_seen(&self, ids: &[String]) -> impl Future<Output = Result<Vec<SideshiftShift>>> + MaybeSend {
        self.shifts(ids)
    }
}

/// True when the backend's answer can tell more than the record, which a
/// live read may have moved: a later step, or the same step seen after the
/// record last changed.
fn is_news(last_seen: &SideshiftShift, record: &TransferRecord) -> bool {
    let (seen, known) = (progress_rank(last_seen.status), progress_rank(record.shift.status));
    seen > known
        || (seen == known && parse_rfc3339_ms(&last_seen.updated_at).is_some_and(|at| at > record.updated_at_ms))
}

/// True when a shift needs no more polling at `now_ms`.
pub(super) fn watch_ended(shift: &SideshiftShift, now_ms: u64) -> bool {
    if shift.status.is_final() {
        return true;
    }
    if shift.status != ShiftStatus::Expired {
        return false;
    }
    // Without a deadline there is nothing to wait for.
    match shift.expires_at.as_deref().and_then(parse_rfc3339_ms) {
        Some(expires) => now_ms >= expires.saturating_add(EXPIRED_WATCH_MS),
        None => true,
    }
}

/// Wait before the next poll after `failures` polls without an answer.
fn backoff_ms(status: ShiftStatus, failures: u32) -> u64 {
    let base = poll_interval_ms(status).max(1);
    let grown = base.saturating_mul(1 << failures.min(MAX_BACKOFF_STEPS));
    grown.min(MAX_BACKOFF_MS.max(base))
}

/// Polling state of the unfinished transfers.
#[derive(Debug, Clone, Default)]
pub struct SideshiftTracker {
    entries: BTreeMap<String, Entry>,
}

impl SideshiftTracker {
    /// Empty tracker.
    pub fn new() -> Self {
        Self::default()
    }

    /// True while `id` is polled.
    pub fn is_tracked(&self, id: &str) -> bool {
        self.entries.contains_key(id)
    }

    /// The polled ids.
    pub fn tracked(&self) -> Vec<String> {
        self.entries.keys().cloned().collect()
    }

    /// The last shift seen of `id`.
    pub fn get(&self, id: &str) -> Option<&SideshiftShift> {
        self.entries.get(id).map(|e| &e.shift)
    }

    /// Starts polling `shift`, or replaces the one tracked with it (it
    /// comes from storage, which is ahead). Due at once. A shift that needs
    /// no more polling is dropped instead. Returns true when tracked.
    pub fn track(&mut self, shift: &SideshiftShift, now_ms: u64) -> bool {
        if watch_ended(shift, now_ms) {
            self.entries.remove(&shift.id);
            return false;
        }
        self.entries.insert(shift.id.clone(), Entry { shift: shift.clone(), next_poll_at: now_ms, failures: 0 });
        true
    }

    /// Adds the records not tracked yet, due at once. Idempotent: a tracked
    /// record keeps its schedule. Returns how many were added.
    pub fn restore(&mut self, records: &[TransferRecord], now_ms: u64) -> usize {
        records.iter().filter(|r| !self.is_tracked(&r.id) && self.track(&r.shift, now_ms)).count()
    }

    /// [`Self::restore`] with the unfinished records of `store`.
    pub async fn restore_from<K: KvStore>(&mut self, store: &SideshiftStore<K>, now_ms: u64) -> Result<usize> {
        let active = store.active().await?;
        Ok(self.restore(&active, now_ms))
    }

    /// Ids whose poll time has come, soonest first, in batches of at most
    /// [`MAX_STATUS_IDS`] (one status call each).
    pub fn due(&self, now_ms: u64) -> Vec<Vec<String>> {
        let mut due: Vec<(u64, &String)> =
            self.entries.iter().filter(|(_, e)| e.next_poll_at <= now_ms).map(|(id, e)| (e.next_poll_at, id)).collect();
        due.sort();
        due.chunks(MAX_STATUS_IDS).map(|c| c.iter().map(|(_, id)| (*id).clone()).collect()).collect()
    }

    /// Earliest scheduled poll, for the host timer.
    pub fn next_wakeup_ms(&self) -> Option<u64> {
        self.entries.values().map(|e| e.next_poll_at).min()
    }

    /// Merges `shift` into the tracked one, without touching its schedule.
    /// The merged shift, if that changed it.
    fn merge(&mut self, shift: SideshiftShift) -> Option<SideshiftShift> {
        let entry = self.entries.get_mut(&shift.id)?;
        let merged = merge_shift(&entry.shift, shift)?;
        entry.shift = merged.clone();
        Some(merged)
    }

    /// Applies the reply to a status call for `asked`. An asked id missing
    /// from the reply counts as a transport error.
    pub fn apply(&mut self, asked: &[String], shifts: Vec<SideshiftShift>, now_ms: u64) -> TrackerUpdate {
        let mut update = TrackerUpdate::default();
        let mut answered = BTreeSet::new();
        for shift in shifts {
            let id = shift.id.clone();
            update.changed.extend(self.merge(shift));
            let Some(entry) = self.entries.get_mut(&id) else { continue };
            answered.insert(id.clone());
            entry.failures = 0;
            if watch_ended(&entry.shift, now_ms) {
                self.entries.remove(&id);
                update.finished.push(id);
            } else {
                entry.next_poll_at = now_ms.saturating_add(poll_interval_ms(entry.shift.status));
            }
        }
        let missing: Vec<String> = asked.iter().filter(|id| !answered.contains(*id)).cloned().collect();
        update.finished.extend(self.transport_failed(&missing, now_ms));
        update
    }

    /// Reschedules `ids` after a failed status call, with backoff. Returns
    /// the ids whose watch ended meanwhile (an expired shift past its
    /// window), which are no longer polled.
    pub fn transport_failed(&mut self, ids: &[String], now_ms: u64) -> Vec<String> {
        let mut ended = Vec::new();
        for id in ids {
            let Some(entry) = self.entries.get_mut(id) else { continue };
            if watch_ended(&entry.shift, now_ms) {
                self.entries.remove(id);
                ended.push(id.clone());
                continue;
            }
            entry.failures = entry.failures.saturating_add(1);
            entry.next_poll_at = now_ms.saturating_add(backoff_ms(entry.shift.status, entry.failures));
        }
        ended
    }

    /// Stops polling `id`. Storage is unchanged.
    pub fn untrack(&mut self, id: &str) {
        self.entries.remove(id);
    }

    /// Stops polling everything (wallet forgotten).
    pub fn clear(&mut self) {
        self.entries.clear();
    }

    /// Asks the backend for `ids`, adds its answers to `seen` and keeps the
    /// order references they carry.
    async fn ask_reserve<R: ShiftReserve, S: SecureStore>(
        reserve: &R,
        ids: &[String],
        orders: &OrderRefStore<S>,
        refs: &mut BTreeMap<String, OrderRef>,
        seen: &mut BTreeMap<String, SideshiftShift>,
    ) {
        if ids.is_empty() {
            return;
        }
        for shift in reserve.last_seen(ids).await.unwrap_or_default() {
            if !ids.contains(&shift.id) {
                continue;
            }
            if let Some(order) = OrderRef::of(&shift) {
                if refs.get(&shift.id) != Some(&order) {
                    // Not kept, it is asked for again.
                    let _ = orders.save(&shift.id, &order).await;
                    refs.insert(shift.id.clone(), order);
                }
            }
            seen.insert(shift.id.clone(), shift);
        }
    }

    /// Polls every due transfer and stores what changed.
    ///
    /// Each one is read live from SideShift by its order reference; the
    /// backend gives the reference of a transfer recorded without one, and
    /// its last known status when a live read fails.
    ///
    /// The store merges each reply first; only what it accepted moves the
    /// tracker, so a failed write is polled and merged again later. An id
    /// the store does not hold (another wallet) stops being polled.
    pub async fn refresh<H: HttpClient, R: ShiftReserve, S: SecureStore, K: KvStore>(
        &mut self,
        live: &LiveReader<H>,
        reserve: &R,
        orders: &OrderRefStore<S>,
        store: &SideshiftStore<K>,
        now_ms: u64,
    ) -> RefreshOutcome {
        let mut out = RefreshOutcome::default();
        for batch in self.due(now_ms) {
            let mut records = BTreeMap::new();
            let mut refs = BTreeMap::new();
            for id in &batch {
                match store.get(id).await {
                    Ok(Some(record)) => {
                        if let Ok(Some(order)) = orders.get(id).await {
                            refs.insert(id.clone(), order);
                        }
                        records.insert(id.clone(), record);
                    }
                    Ok(None) => self.untrack(id),
                    // Polled again after the backoff.
                    Err(_) => {}
                }
            }

            let mut last_seen = BTreeMap::new();
            let unnamed: Vec<String> = records.keys().filter(|id| !refs.contains_key(*id)).cloned().collect();
            Self::ask_reserve(reserve, &unnamed, orders, &mut refs, &mut last_seen).await;
            let mut read = live.read_all(&refs).await;
            let silent: Vec<String> =
                refs.keys().filter(|id| !read.contains_key(*id) && !last_seen.contains_key(*id)).cloned().collect();
            Self::ask_reserve(reserve, &silent, orders, &mut refs, &mut last_seen).await;

            // Polled at the interval of their status; the others wait longer.
            let mut on_time = Vec::new();
            let mut stored = Vec::new();
            for (id, record) in &records {
                let shift = match (read.remove(id), last_seen.remove(id)) {
                    (Some(status), _) => {
                        on_time.push(id.clone());
                        status.onto(&record.shift)
                    }
                    (None, Some(shift)) if refs.contains_key(id) => {
                        if !is_news(&shift, record) {
                            continue;
                        }
                        shift
                    }
                    // No order at SideShift that the backend knows of: there
                    // is only the backend to ask.
                    (None, Some(shift)) => {
                        on_time.push(id.clone());
                        shift
                    }
                    (None, None) => continue,
                };
                match store.apply(shift.clone(), now_ms).await {
                    Ok(Some(applied)) => {
                        if applied.changed {
                            out.changed.push(applied.record);
                        }
                        stored.push(shift);
                    }
                    Ok(None) => self.untrack(id),
                    // Polled again after the backoff.
                    Err(_) => {}
                }
            }
            let (answered, stood_in): (Vec<_>, Vec<_>) = stored.into_iter().partition(|s| on_time.contains(&s.id));
            for shift in stood_in {
                self.merge(shift);
            }
            let late: Vec<String> = batch.into_iter().filter(|id| !on_time.contains(id)).collect();
            out.finished.extend(self.transport_failed(&late, now_ms));
            out.finished.extend(self.apply(&on_time, answered, now_ms).finished);
        }
        for id in &out.finished {
            // Kept by a failed delete, it goes with the next prune.
            let _ = orders.delete(id).await;
        }
        out
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use serde_json::{json, Value};

    use super::*;
    use crate::pix::client::tests::StaticToken;
    use crate::ports::HttpMethod;
    use crate::sideshift::entities::tests::shift_json;
    use crate::sideshift::live::tests::{live_json, live_url};
    use crate::sideshift::store::tests::{send_record, shift_with, ID};
    use crate::testing::{block_on, MemoryKv, MockHttp};
    use crate::Error;

    /// `expires_at` of the fixture shift.
    fn expires() -> u64 {
        parse_rfc3339_ms("2026-12-05T02:15:00.000Z").unwrap()
    }

    fn shift(id: &str, status: &str) -> SideshiftShift {
        shift_with(json!({"id": id, "status": status}))
    }

    #[test]
    fn due_ids_come_in_batches_the_status_call_takes() {
        let mut t = SideshiftTracker::new();
        for i in 0..120 {
            assert!(t.track(&shift(&format!("s{i:03}"), "waiting"), 1_000 + i));
        }
        let batches = t.due(u64::MAX);
        assert_eq!(batches.iter().map(Vec::len).collect::<Vec<_>>(), [50, 50, 20]);
        assert_eq!(batches[0][0], "s000", "soonest first");
        assert_eq!(t.due(1_009).concat().len(), 10);
        assert_eq!(t.next_wakeup_ms(), Some(1_000));
    }

    #[test]
    fn a_reply_moves_the_schedule_to_the_interval_of_the_status() {
        let mut t = SideshiftTracker::new();
        t.track(&shift(ID, "waiting"), 0);
        let update = t.apply(&[ID.into()], vec![shift(ID, "pending")], 100);
        assert_eq!(update.changed.len(), 1);
        assert_eq!(t.get(ID).unwrap().status, ShiftStatus::Pending);
        assert_eq!(t.next_wakeup_ms(), Some(100 + poll_interval_ms(ShiftStatus::Pending)));
        assert!(t.due(100).is_empty());
    }

    #[test]
    fn an_older_reply_never_moves_a_shift_back() {
        let mut t = SideshiftTracker::new();
        t.track(&shift(ID, "waiting"), 0);
        t.apply(&[ID.into()], vec![shift(ID, "settling")], 0);
        for status in ["processing", "pending", "waiting"] {
            let update = t.apply(&[ID.into()], vec![shift(ID, status)], 0);
            assert!(update.changed.is_empty(), "{status}");
            assert_eq!(t.get(ID).unwrap().status, ShiftStatus::Settling);
        }
        let done = t.apply(&[ID.into()], vec![shift(ID, "settled")], 0);
        assert_eq!(done.finished, [ID]);
        assert!(!t.is_tracked(ID));
        assert_eq!(t.next_wakeup_ms(), None);
        // Once finished, a late reply finds nothing to move.
        assert_eq!(t.apply(&[ID.into()], vec![shift(ID, "waiting")], 0), TrackerUpdate::default());
    }

    #[test]
    fn transport_errors_and_missing_ids_only_reschedule_with_backoff() {
        let mut t = SideshiftTracker::new();
        t.track(&shift("a", "waiting"), 0);
        t.track(&shift("b", "pending"), 0);
        let waiting = poll_interval_ms(ShiftStatus::Waiting);
        let mut delays = Vec::new();
        for _ in 0..8 {
            t.transport_failed(&["a".into()], 0);
            delays.push(t.entries["a"].next_poll_at);
        }
        assert_eq!(delays[0], waiting * 2);
        assert!(delays.windows(2).all(|w| w[0] <= w[1]), "{delays:?}");
        assert_eq!(*delays.last().unwrap(), MAX_BACKOFF_MS);
        assert_eq!(t.get("a").unwrap().status, ShiftStatus::Waiting, "an error changes no status");

        // "b" missing from the reply: an error for it; "a" answered resets.
        let update = t.apply(&["a".into(), "b".into()], vec![shift("a", "waiting")], 10);
        assert!(update.changed.is_empty() && update.finished.is_empty());
        assert_eq!(t.entries["a"].next_poll_at, 10 + waiting);
        assert_eq!(t.entries["b"].next_poll_at, 10 + 2 * poll_interval_ms(ShiftStatus::Pending));
        assert_eq!(t.entries["b"].failures, 1);
    }

    #[test]
    fn an_expired_shift_is_polled_slowly_until_its_window_ends() {
        let mut t = SideshiftTracker::new();
        t.track(&shift(ID, "waiting"), 0);
        let now = expires() + 1;
        let update = t.apply(&[ID.into()], vec![shift(ID, "expired")], now);
        assert!(update.finished.is_empty());
        assert_eq!(t.next_wakeup_ms(), Some(now + poll_interval_ms(ShiftStatus::Expired)));
        assert!(poll_interval_ms(ShiftStatus::Expired) >= 10 * 60_000);

        let end = expires() + EXPIRED_WATCH_MS;
        assert!(t.apply(&[ID.into()], vec![shift(ID, "expired")], end - 1).finished.is_empty());
        assert_eq!(t.apply(&[ID.into()], vec![shift(ID, "expired")], end).finished, [ID]);
        assert!(!t.is_tracked(ID));

        // Past the window, an expired shift is not tracked again; one with a
        // late deposit is.
        assert!(!t.track(&shift(ID, "expired"), end));
        assert!(t.track(&shift_with(json!({"status": "pending"})), end));
        // An error after the window ends it too.
        let mut t = SideshiftTracker::new();
        t.track(&shift(ID, "expired"), 0);
        assert_eq!(t.transport_failed(&[ID.into()], end), [ID]);
    }

    #[test]
    fn restore_adds_only_what_is_not_tracked_and_not_finished() {
        let mut t = SideshiftTracker::new();
        let a = send_record("a", 1);
        let mut settled = send_record("b", 2);
        settled.shift.status = ShiftStatus::Settled;
        assert_eq!(t.restore(&[a.clone(), settled], 5), 1);
        t.apply(&["a".into()], vec![shift("a", "pending")], 5);
        let scheduled = t.next_wakeup_ms();
        assert_eq!(t.restore(&[a], 6), 0);
        assert_eq!(t.next_wakeup_ms(), scheduled, "a tracked shift keeps its schedule");
        assert_eq!(t.tracked(), ["a"]);
        t.untrack("a");
        assert!(t.tracked().is_empty());
    }

    /// The transfers of `w1`, SideShift and the backend, each answering what
    /// a test set.
    struct World {
        http: MockHttp,
        kv: MemoryKv,
        secure: MemoryKv,
        tracker: SideshiftTracker,
    }

    impl World {
        fn new() -> Self {
            Self {
                http: MockHttp::new(),
                kv: MemoryKv::new(),
                secure: MemoryKv::new(),
                tracker: SideshiftTracker::new(),
            }
        }

        fn store(&self) -> SideshiftStore<MemoryKv> {
            SideshiftStore::new(self.kv.clone(), "w1")
        }

        fn orders(&self) -> OrderRefStore<MemoryKv> {
            OrderRefStore::new(self.secure.clone(), "w1")
        }

        /// Records a send and follows it. `order` is its SideShift id, when
        /// the app kept it.
        fn follow(&mut self, id: &str, order: Option<&str>) {
            let record = block_on(self.store().create(send_record(id, 1))).unwrap();
            if let Some(order) = order {
                block_on(self.orders().save(id, &OrderRef::new(order).unwrap())).unwrap();
            }
            assert!(self.tracker.track(&record.shift, 0));
        }

        /// SideShift answers `status` for `order`.
        fn live(&self, order: &str, status: &str) {
            self.http.on_json(HttpMethod::Get, &live_url(order), 200, live_json(order, status));
        }

        /// The backend answers `shifts` when asked for `ids`.
        fn backend(&self, ids: &[&str], shifts: &[Value]) {
            self.http.on_json(HttpMethod::Get, &backend_url(ids), 200, json!({"data": shifts, "error": null}));
        }

        fn refresh(&mut self, now_ms: u64) -> RefreshOutcome {
            let reserve = SideshiftClient::new(self.http.clone(), StaticToken("jwt"), "https://api.test");
            let live = LiveReader::new(self.http.clone());
            let (store, orders) = (self.store(), self.orders());
            block_on(self.tracker.refresh(&live, &reserve, &orders, &store, now_ms))
        }

        fn status(&self, id: &str) -> ShiftStatus {
            block_on(self.store().get(id)).unwrap().unwrap().shift.status
        }

        /// The URLs asked since the last call.
        fn asked(&self, seen: &mut usize) -> Vec<String> {
            let urls: Vec<String> = self.http.requests().into_iter().skip(*seen).map(|r| r.url).collect();
            *seen += urls.len();
            urls
        }
    }

    fn backend_url(ids: &[&str]) -> String {
        let query: Vec<String> = ids.iter().map(|id| format!("ids={id}")).collect();
        format!("https://api.test/sideshift/shifts?{}", query.join("&"))
    }

    /// A shift as the backend returns it, of the SideShift order `order`.
    fn seen(id: &str, order: &str, status: &str) -> Value {
        let mut raw = shift_json();
        raw["id"] = json!(id);
        raw["provider_id"] = json!(order);
        raw["status"] = json!(status);
        raw
    }

    #[test]
    fn a_paid_transfer_is_followed_live_while_the_backend_stays_behind() {
        let mut w = World::new();
        w.follow("a", Some("oa"));
        w.backend(&["a"], &[seen("a", "oa", "waiting")]);
        let paid_to = block_on(w.store().get("a")).unwrap().unwrap().shift.deposit_address;

        let mut now = 0;
        for status in ["waiting", "pending", "processing", "settling", "settled"] {
            w.live("oa", status);
            let out = w.refresh(now);
            assert_eq!(w.status("a").as_str(), status);
            assert_eq!(out.changed.len(), usize::from(status != "waiting"), "{status}");
            assert_eq!(out.finished.len(), usize::from(status == "settled"), "{status}");
            let shift = block_on(w.store().get("a")).unwrap().unwrap().shift;
            assert_eq!(shift.deposit_address, paid_to, "never the address of a later read");
            if status != "settled" {
                let next = w.tracker.next_wakeup_ms().unwrap();
                assert_eq!(next, now + poll_interval_ms(ShiftStatus::from_api_str(status)));
                now = next;
            }
        }
        assert!(w.http.requests().iter().all(|r| r.url == live_url("oa")), "the backend is not asked");
        assert_eq!(w.tracker.next_wakeup_ms(), None);
        assert!(block_on(w.secure.list_keys("")).unwrap().is_empty(), "the reference goes with the end");
        for key in block_on(w.kv.list_keys("")).unwrap() {
            let raw = String::from_utf8(block_on(w.kv.get(&key)).unwrap().unwrap()).unwrap();
            assert!(!raw.contains("\"oa\""), "{raw}");
        }
    }

    #[test]
    fn a_new_tracker_goes_on_from_the_stored_transfer_and_reference() {
        let mut w = World::new();
        w.follow("a", Some("oa"));
        w.live("oa", "processing");
        w.refresh(0);

        // The app was closed and opened again.
        w.tracker = SideshiftTracker::new();
        let store = w.store();
        assert_eq!(block_on(w.tracker.restore_from(&store, 50)).unwrap(), 1);
        assert_eq!(w.tracker.get("a").unwrap().status, ShiftStatus::Processing);
        w.live("oa", "settled");
        assert_eq!(w.refresh(50).finished, ["a"]);
        assert_eq!(w.status("a"), ShiftStatus::Settled);
        assert!(w.http.requests().iter().all(|r| r.url == live_url("oa")));
    }

    #[test]
    fn without_sideshift_the_last_status_stays_and_the_wait_grows() {
        let mut w = World::new();
        w.follow("a", Some("oa"));
        w.live("oa", "processing");
        w.refresh(0);
        let mut asked = 0;
        w.asked(&mut asked);

        let base = poll_interval_ms(ShiftStatus::Processing);
        let mut now = w.tracker.next_wakeup_ms().unwrap();
        // SideShift is down, then asks to wait; the backend is behind.
        w.backend(&["a"], &[seen("a", "oa", "waiting")]);
        w.http.on_error(HttpMethod::Get, &live_url("oa"), Error::Network("down".into()));
        for (n, factor) in [2, 4, 8].into_iter().enumerate() {
            if n == 1 {
                w.http.on_json(HttpMethod::Get, &live_url("oa"), 429, json!({}));
            }
            assert_eq!(w.refresh(now), RefreshOutcome::default());
            assert_eq!(w.asked(&mut asked), [live_url("oa"), backend_url(&["a"])], "live first, then the reserve");
            assert_eq!(w.status("a"), ShiftStatus::Processing, "never back to the backend's status");
            let next = w.tracker.next_wakeup_ms().unwrap();
            assert_eq!(next, now + factor * base);
            now = next;
        }
        // The backend fails too: the same.
        w.http.on_error(HttpMethod::Get, &backend_url(&["a"]), Error::Network("down".into()));
        assert_eq!(w.refresh(now), RefreshOutcome::default());
        assert_eq!(w.tracker.next_wakeup_ms(), Some(now + 16 * base));

        // SideShift answers again: back to the interval of the status.
        now += 16 * base;
        w.live("oa", "settling");
        assert_eq!(w.refresh(now).changed.len(), 1);
        assert_eq!(w.tracker.next_wakeup_ms(), Some(now + poll_interval_ms(ShiftStatus::Settling)));
    }

    #[test]
    fn the_backend_stands_in_with_what_the_record_does_not_know() {
        let mut w = World::new();
        w.follow("a", Some("oa"));
        w.http.on_error(HttpMethod::Get, &live_url("oa"), Error::Network("down".into()));
        // A later step is news.
        w.backend(&["a"], &[seen("a", "oa", "processing")]);
        assert_eq!(w.refresh(0).changed.len(), 1);
        assert_eq!(w.status("a"), ShiftStatus::Processing);
        let base = poll_interval_ms(ShiftStatus::Processing);
        assert_eq!(w.tracker.next_wakeup_ms(), Some(2 * base), "SideShift did not answer: the wait grows");

        // Live, SideShift holds it for review. The backend saw the same step
        // before that, and does not undo it.
        let at = parse_rfc3339_ms("2026-12-05T02:05:00Z").unwrap();
        w.live("oa", "review");
        w.refresh(at);
        w.http.on_error(HttpMethod::Get, &live_url("oa"), Error::Network("down".into()));
        let mut old = seen("a", "oa", "processing");
        old["updated_at"] = json!("2026-12-05T02:04:00Z");
        w.backend(&["a"], &[old.clone()]);
        let next = w.tracker.next_wakeup_ms().unwrap();
        assert!(w.refresh(next).changed.is_empty());
        assert_eq!(w.status("a"), ShiftStatus::Review);
        // Seen after it, it counts.
        old["updated_at"] = json!("2026-12-05T02:06:00Z");
        w.backend(&["a"], &[old]);
        let next = w.tracker.next_wakeup_ms().unwrap();
        assert_eq!(w.refresh(next).changed.len(), 1);
        assert_eq!(w.status("a"), ShiftStatus::Processing);

        // A final status of the backend ends the watch.
        w.backend(&["a"], &[seen("a", "oa", "settled")]);
        let next = w.tracker.next_wakeup_ms().unwrap();
        assert_eq!(w.refresh(next).finished, ["a"]);
        assert!(!w.tracker.is_tracked("a"));
        assert!(block_on(w.orders().get("a")).unwrap().is_none());
    }

    #[test]
    fn a_transfer_without_a_reference_gets_it_from_the_backend_once() {
        let mut w = World::new();
        // "a" was recorded by a version that kept no reference; "b" by this one.
        w.follow("a", None);
        w.follow("b", Some("ob"));
        w.backend(&["a"], &[seen("a", "oa", "waiting")]);
        w.live("oa", "settling");
        w.live("ob", "pending");
        let mut asked = 0;
        assert_eq!(w.refresh(0).changed.len(), 2);
        assert_eq!(w.asked(&mut asked), [backend_url(&["a"]), live_url("oa"), live_url("ob")]);
        assert_eq!((w.status("a"), w.status("b")), (ShiftStatus::Settling, ShiftStatus::Pending));
        let next = w.tracker.next_wakeup_ms().unwrap();
        w.refresh(next);
        assert_eq!(w.asked(&mut asked), [live_url("oa"), live_url("ob")], "kept from the first reply");

        // The backend knows no order for "c": it is the only one to ask, at
        // the interval of the status.
        w.follow("c", None);
        let mut unnamed = seen("c", "", "waiting");
        unnamed["provider_id"] = Value::Null;
        w.backend(&["c"], &[unnamed]);
        w.refresh(next);
        assert_eq!(w.asked(&mut asked), [backend_url(&["c"])]);
        assert_eq!(w.tracker.entries["c"].next_poll_at, next + poll_interval_ms(ShiftStatus::Waiting));
        assert_eq!(w.tracker.entries["c"].failures, 0);
    }

    #[test]
    fn a_reference_sideshift_does_not_know_is_replaced_by_the_one_of_the_backend() {
        let mut w = World::new();
        w.follow("a", Some("wrong"));
        w.backend(&["a"], &[seen("a", "oa", "waiting")]);
        w.live("oa", "settled");
        w.refresh(0);
        assert_eq!(w.status("a"), ShiftStatus::Waiting);
        let next = w.tracker.next_wakeup_ms().unwrap();
        assert_eq!(w.refresh(next).finished, ["a"]);
        assert_eq!(w.status("a"), ShiftStatus::Settled);
    }

    #[test]
    fn refresh_asks_only_for_what_is_due_and_stored_for_this_wallet() {
        let mut w = World::new();
        w.follow("a", Some("oa"));
        // Not stored for this wallet: dropped, nothing asked for it.
        w.tracker.track(&shift("z", "waiting"), 0);
        w.live("oa", "waiting");
        let out = w.refresh(10);
        assert_eq!(out, RefreshOutcome::default());
        assert_eq!(w.tracker.tracked(), ["a"]);
        assert_eq!(w.http.requests().len(), 1);

        let next = w.tracker.next_wakeup_ms().unwrap();
        assert_eq!(w.refresh(next - 1), RefreshOutcome::default());
        assert_eq!(w.http.requests().len(), 1, "nothing due, nothing sent");
    }
}
