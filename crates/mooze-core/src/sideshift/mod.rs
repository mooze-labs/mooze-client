//! Cross-chain stablecoins through SideShift, reached only through the
//! Mooze backend (`/sideshift/*`).
//!
//! The wallet stays a Liquid wallet: no keys, balances or transactions on
//! other networks.
//! - Send: a shift USDT-Liquid -> USDT or USDC on another network; the
//!   wallet pays the shift's Liquid deposit address with an ordinary Liquid
//!   send.
//! - Receive: a shift USDT or USDC on another network -> USDT-Liquid that
//!   settles to one of the wallet's own Liquid addresses; the user sends to
//!   the shift's deposit address from outside.
//!
//! - [`networks`]: coins, networks and the routes the app offers, SideShift
//!   ids, address format checks.
//! - [`entities`]: wire types of the backend routes.
//! - [`client`]: [`SideshiftClient`] and the error families. Its module
//!   documentation explains how the end-user IP reaches SideShift.
//! - [`rules`]: phases, polling, amounts, and the checks a shift passes
//!   before it is funded or shown.
//! - [`store`]: one record per transfer, merged so it never moves back.
//! - [`tracker`]: which transfers to poll, and when.
//! - [`orchestrator`]: quote, send and receive over the wallet and the
//!   journal.

pub mod client;
pub mod entities;
pub mod networks;
pub mod orchestrator;
pub mod rules;
pub mod store;
pub mod tracker;

pub use client::{classify_failure, SideshiftClient, SideshiftFailure, MAX_STATUS_IDS, SIDESHIFT_REQUEST_TIMEOUT_MS};
pub use entities::{
    NetworkFlag, NewQuoteRequest, NewShiftRequest, QuoteAmount, RefundAddressRequest, ShiftStatus, ShiftType,
    SideshiftCoin, SideshiftPair, SideshiftPermissions, SideshiftQuote, SideshiftShift, TokenDetails,
};
pub use networks::{
    candidate_networks, check_external_address, external_family, AddressFamily, AddressIssue, StableAsset, StableCoin,
    StableNetwork, ROUTES, USDC_COIN, USDT0_COIN, USDT_COIN, USDT_LIQUID,
};
pub use orchestrator::{
    CrossChainError, CrossChainSend, CrossChainWallet, Funding, PreparedFunding, SendExecution, SendQuote,
    SideshiftOrchestrator,
};
pub use rules::{
    format_units, parse_rfc3339_ms, parse_units, phase_of, poll_interval_ms, transfer_direction, verify_receive_shift,
    verify_send_shift, AmountError, ReceiveCheck, ReceiveInstructions, SendCheck, ShiftMismatch, TransferDirection,
    TransferPhase, VerifiedDeposit, MIN_FUNDING_WINDOW_MS, USDT_LIQUID_DECIMALS,
};
pub use store::{merge_shift, progress_rank, Applied, SideshiftStore, TransferRecord, SIDESHIFT_PREFIX};
pub use tracker::{RefreshOutcome, SideshiftTracker, TrackerUpdate, EXPIRED_WATCH_MS, MAX_BACKOFF_MS};
