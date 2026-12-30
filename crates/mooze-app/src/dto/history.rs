//! The user's list read back from the backend, for the hosts.

use mooze_core::history::RestoreOutcome;
use serde::{Deserialize, Serialize};

/// What one call of `history_restore` did.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct HistoryRestoreDto {
    /// PIX deposits written on the device. More than 0: read the PIX lists
    /// again and resume the PIX polls.
    pub deposits: u32,
    /// Cross-chain sends and swaps written. More than 0: call
    /// `sideshift_restore`.
    pub transfers: u32,
    /// Nothing is left to ask, now or later.
    pub done: bool,
    /// When to call again, ms since the Unix epoch. Null once done.
    pub retry_at_ms: Option<u64>,
    /// Code of what stopped the call before the end, for the log. It holds
    /// nothing about the user.
    pub stopped: Option<String>,
}

impl From<RestoreOutcome> for HistoryRestoreDto {
    fn from(o: RestoreOutcome) -> Self {
        let count = |n: usize| u32::try_from(n).unwrap_or(u32::MAX);
        Self {
            deposits: count(o.deposits),
            transfers: count(o.transfers),
            done: o.done,
            retry_at_ms: o.retry_at_ms,
            stopped: o.stopped.map(str::to_owned),
        }
    }
}
