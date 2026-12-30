//! The user's list on the backend, for a device whose own list is empty: a
//! reinstall, or a new device with the same seed.
//!
//! The PIX deposits and the SideShift transfers live on the device only.
//! `GET /transactions/history` gives them back, page by page. Once the last
//! page is read the backend is not asked again: the app learns of new items
//! by itself.
//!
//! - [`client`]: the route and its errors.
//! - [`restore`]: which page to ask, when, and what is written.

pub mod client;
pub mod restore;

pub use client::{HistoryClient, HistoryError, HistoryPage, HISTORY_PAGE_LIMIT};
pub use restore::{HistoryRestore, RestoreOutcome, HISTORY_PREFIX};
