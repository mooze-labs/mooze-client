//! Which transfers to poll, and when.
//!
//! The tracker is pure state and owns no timer. It keeps the last shift of
//! each unfinished transfer and its next poll time; the host calls
//! [`SideshiftTracker::refresh`] at [`SideshiftTracker::next_wakeup_ms`].
//!
//! - A moving shift is polled at [`poll_interval_ms`] of its status.
//! - A transport error, or a shift missing from the reply, only reschedules,
//!   with a growing delay up to [`MAX_BACKOFF_MS`].
//! - A final status (settled, refunded, rejected) ends the polling.
//! - An expired shift keeps a slow poll, because a late deposit is still
//!   processed or refunded, until [`EXPIRED_WATCH_MS`] after `expires_at`.
//! - A status never moves back ([`merge_shift`]).

use std::collections::{BTreeMap, BTreeSet};

use super::client::{SideshiftClient, MAX_STATUS_IDS};
use super::entities::{ShiftStatus, SideshiftShift};
use super::rules::{parse_rfc3339_ms, poll_interval_ms};
use super::store::{merge_shift, SideshiftStore, TransferRecord};
use crate::pix::TokenProvider;
use crate::ports::{HttpClient, KvStore};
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

/// True when a shift needs no more polling at `now_ms`.
fn watch_ended(shift: &SideshiftShift, now_ms: u64) -> bool {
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

    /// Applies the reply to a status call for `asked`. An asked id missing
    /// from the reply counts as a transport error.
    pub fn apply(&mut self, asked: &[String], shifts: Vec<SideshiftShift>, now_ms: u64) -> TrackerUpdate {
        let mut update = TrackerUpdate::default();
        let mut answered = BTreeSet::new();
        for shift in shifts {
            let id = shift.id.clone();
            let Some(entry) = self.entries.get_mut(&id) else { continue };
            answered.insert(id.clone());
            if let Some(merged) = merge_shift(&entry.shift, shift) {
                entry.shift = merged.clone();
                update.changed.push(merged);
            }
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

    /// Polls every due transfer and stores what changed.
    ///
    /// The store merges each reply first; only what it accepted moves the
    /// tracker, so a failed write is polled and merged again later. An id
    /// the store does not hold (another wallet) stops being polled.
    pub async fn refresh<H: HttpClient, T: TokenProvider, K: KvStore>(
        &mut self,
        client: &SideshiftClient<H, T>,
        store: &SideshiftStore<K>,
        now_ms: u64,
    ) -> RefreshOutcome {
        let mut out = RefreshOutcome::default();
        for batch in self.due(now_ms) {
            let shifts = match client.shifts(&batch).await {
                Ok(shifts) => shifts,
                Err(_) => {
                    out.finished.extend(self.transport_failed(&batch, now_ms));
                    continue;
                }
            };
            let mut stored = Vec::new();
            for shift in shifts.into_iter().filter(|s| batch.contains(&s.id)) {
                match store.apply(shift.clone(), now_ms).await {
                    Ok(Some(applied)) => {
                        if applied.changed {
                            out.changed.push(applied.record);
                        }
                        stored.push(shift);
                    }
                    Ok(None) => self.untrack(&shift.id),
                    // Polled again after the backoff.
                    Err(_) => {}
                }
            }
            out.finished.extend(self.apply(&batch, stored, now_ms).finished);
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

    fn ok(data: Value) -> Value {
        json!({"data": data, "error": null})
    }

    #[test]
    fn refresh_stores_what_changed_and_reschedules_on_errors() {
        let kv = MemoryKv::new();
        let http = MockHttp::new();
        let client = SideshiftClient::new(http.clone(), StaticToken("jwt"), "https://api.test");
        let store = SideshiftStore::new(kv.clone(), "w1");
        let mut t = SideshiftTracker::new();
        block_on(async {
            for id in ["a", "b"] {
                store.create(send_record(id, 1)).await.unwrap();
            }
            assert_eq!(t.restore_from(&store, 0).await.unwrap(), 2);
            // Not stored for this wallet: polled once, then dropped.
            t.track(&shift("z", "waiting"), 0);

            let url = "https://api.test/sideshift/shifts?ids=a&ids=b&ids=z";
            http.on_json(
                HttpMethod::Get,
                url,
                200,
                ok(json!([
                    serde_json::to_value(shift("a", "settled")).unwrap(),
                    serde_json::to_value(shift("b", "waiting")).unwrap(),
                    serde_json::to_value(shift("z", "pending")).unwrap(),
                ])),
            );
            let out = t.refresh(&client, &store, 10).await;
            assert_eq!(out.changed.iter().map(|r| r.id.as_str()).collect::<Vec<_>>(), ["a"]);
            assert_eq!(out.finished, ["a"]);
            assert_eq!(store.get("a").await.unwrap().unwrap().shift.status, ShiftStatus::Settled);
            assert_eq!(t.tracked(), ["b"]);

            let next = t.next_wakeup_ms().unwrap();
            assert!(t.refresh(&client, &store, next - 1).await.changed.is_empty());
            assert_eq!(http.requests().len(), 1, "nothing due, nothing sent");

            http.on_error(HttpMethod::Get, "https://api.test/sideshift/shifts?ids=b", Error::Network("down".into()));
            let out = t.refresh(&client, &store, next).await;
            assert_eq!(out, RefreshOutcome::default());
            assert!(t.next_wakeup_ms().unwrap() > next + poll_interval_ms(ShiftStatus::Waiting));
            assert_eq!(store.get("b").await.unwrap().unwrap().shift.status, ShiftStatus::Waiting);
        });
    }
}
