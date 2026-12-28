//! SideSwap integration: JSON-RPC protocol, WebSocket client, reconnect
//! policy and the asset swap flow, and the PayJoin that pays the network
//! fee of a USDt or DePix send in the asset itself ([`payjoin`]).

pub mod client;
pub mod payjoin;
pub mod protocol;
pub mod reconnect;
pub mod swap;
pub mod verify;

#[cfg(all(test, not(target_arch = "wasm32")))]
mod recorded;

pub use client::SideSwapClient;
pub use protocol::{Notification, QuoteOutcome, QuoteResponse, Request};
pub use reconnect::{ConnectionState, ReconnectAction, ReconnectPolicy, ReconnectTracker};
pub use swap::{SwapService, SwapSigner};
pub use verify::{AcceptedQuote, SwapRejectReason};
