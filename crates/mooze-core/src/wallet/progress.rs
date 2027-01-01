//! How far the first scan of a wallet has come.
//!
//! A first scan reads the whole history, so on a large wallet it takes
//! minutes however fast the server answers. Two things need to follow it:
//! the host, to tell the user, and the limit of the scan, to tell a server
//! that stopped answering from one that still has much to send.
//!
//! Clones of [`ScanProgress`] share one state, so a host reads it while the
//! scan holds the wallet.

use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use crate::ports::Timer;

/// What a first scan is doing.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ScanStep {
    /// Asks the server which addresses were used.
    Addresses,
    /// Downloads the transactions.
    Transactions,
    /// Opens the amounts, on the device.
    Opening,
    /// Stores what it found, on the device.
    Saving,
}

/// How far a first scan has come.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ScanPoint {
    pub step: ScanStep,
    /// Addresses asked about, or transactions downloaded, opened or stored.
    pub done: u32,
    /// `None` while the scan cannot know it: the addresses end only when the
    /// server says that the next ones are unused.
    pub total: Option<u32>,
}

/// Parts the limit of [`ScanProgress::stalled`] is measured in.
const LOOKS: u64 = 4;

#[derive(Debug, Default)]
struct State {
    /// `None` while no first scan runs.
    point: Option<ScanPoint>,
    /// Moves on with each answer of the server and each step.
    moves: u64,
    /// The scan works on the device, and waits for no server.
    on_device: bool,
}

/// See the module. The default one follows no scan.
#[derive(Debug, Clone, Default)]
pub struct ScanProgress(Arc<Mutex<State>>);

/// A first scan that runs. Dropping it ends it.
#[derive(Debug)]
pub(crate) struct FirstScan(ScanProgress);

impl Drop for FirstScan {
    fn drop(&mut self) {
        self.0.lock().point = None;
    }
}

impl ScanProgress {
    fn lock(&self) -> MutexGuard<'_, State> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// How far the first scan has come. `None` while none runs.
    pub fn point(&self) -> Option<ScanPoint> {
        self.lock().point
    }

    /// Starts to follow a first scan. Until then the calls below do nothing.
    pub(crate) fn begin(&self) -> FirstScan {
        let mut state = self.lock();
        state.point = Some(ScanPoint { step: ScanStep::Addresses, done: 0, total: None });
        state.moves += 1;
        state.on_device = false;
        FirstScan(self.clone())
    }

    /// The scan is at `done` of `total` of `step`.
    pub(crate) fn at(&self, step: ScanStep, done: usize, total: Option<usize>) {
        let count = |n: usize| u32::try_from(n).unwrap_or(u32::MAX);
        let mut state = self.lock();
        if let Some(point) = &mut state.point {
            *point = ScanPoint { step, done: count(done), total: total.map(count) };
            state.moves += 1;
            state.on_device = matches!(step, ScanStep::Opening | ScanStep::Saving);
        }
    }

    /// The server answered about `count` more of the current step.
    pub(crate) fn add(&self, count: usize) {
        let mut state = self.lock();
        if let Some(point) = &mut state.point {
            point.done = point.done.saturating_add(u32::try_from(count).unwrap_or(u32::MAX));
            state.moves += 1;
        }
    }

    /// The scan asks the server again, after work on the device.
    pub(crate) fn asking(&self) {
        let mut state = self.lock();
        state.moves += 1;
        state.on_device = false;
    }

    /// Resolves once the server has left the scan without an answer for
    /// `ms`, or a quarter more: it looks four times in that time.
    pub async fn stalled(&self, timer: Arc<dyn Timer>, ms: u64) {
        let look = || {
            let state = self.lock();
            (state.moves, state.on_device)
        };
        let (mut seen, _) = look();
        let mut quiet = 0;
        while quiet < LOOKS {
            timer.sleep((ms / LOOKS).max(1)).await;
            let (moves, on_device) = look();
            quiet = if on_device || moves != seen { 0 } else { quiet + 1 };
            seen = moves;
        }
    }
}

#[cfg(test)]
mod tests {
    use futures::FutureExt;

    use super::*;
    use crate::testing::ManualTimer;

    /// Moves the time on by `ms`, and tells whether `fut` ended.
    fn ends_after(fut: &mut (impl std::future::Future<Output = ()> + Unpin), timer: &ManualTimer, ms: u64) -> bool {
        timer.advance(ms);
        fut.now_or_never().is_some()
    }

    #[test]
    fn it_follows_a_first_scan_only_while_one_runs() {
        let progress = ScanProgress::default();
        progress.at(ScanStep::Transactions, 1, Some(2));
        progress.add(1);
        assert_eq!(progress.point(), None);

        let scan = progress.begin();
        assert_eq!(progress.point(), Some(ScanPoint { step: ScanStep::Addresses, done: 0, total: None }));
        progress.add(20);
        progress.clone().add(40);
        assert_eq!(progress.point().unwrap().done, 60);
        progress.at(ScanStep::Transactions, 5, Some(300));
        progress.add(100);
        assert_eq!(progress.point(), Some(ScanPoint { step: ScanStep::Transactions, done: 105, total: Some(300) }));

        drop(scan);
        assert_eq!(progress.point(), None);
    }

    #[test]
    fn a_server_that_answers_never_stalls_and_a_silent_one_does() {
        let (progress, timer) = (ScanProgress::default(), Arc::new(ManualTimer::new()));
        let _scan = progress.begin();
        let mut stalled = Box::pin(progress.stalled(timer.clone(), 60_000));
        assert!((&mut stalled).now_or_never().is_none());

        for _ in 0..100 {
            progress.add(1);
            assert!(!ends_after(&mut stalled, &timer, 15_000), "the server answered");
        }
        for _ in 0..3 {
            assert!(!ends_after(&mut stalled, &timer, 15_000), "the limit has not passed");
        }
        assert!(ends_after(&mut stalled, &timer, 15_000), "60 s without an answer");
    }

    #[test]
    fn work_on_the_device_does_not_count_as_a_silent_server() {
        let (progress, timer) = (ScanProgress::default(), Arc::new(ManualTimer::new()));
        let _scan = progress.begin();
        let mut stalled = Box::pin(progress.stalled(timer.clone(), 60_000));
        assert!((&mut stalled).now_or_never().is_none());

        for step in [ScanStep::Opening, ScanStep::Saving] {
            progress.at(step, 0, None);
            for _ in 0..20 {
                assert!(!ends_after(&mut stalled, &timer, 15_000), "{step:?}");
            }
        }
        progress.asking();
        assert!(!ends_after(&mut stalled, &timer, 15_000), "it only just asked");
        for _ in 0..3 {
            assert!(!ends_after(&mut stalled, &timer, 15_000), "the limit has not passed");
        }
        assert!(ends_after(&mut stalled, &timer, 15_000), "60 s without an answer");
    }
}
