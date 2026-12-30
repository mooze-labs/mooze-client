//! Cross-chain stablecoins through SideShift, reached through the Mooze
//! backend (`/sideshift/*`). Only the live status of an order is read from
//! SideShift itself, without a credential ([`live`]).
//!
//! The wallet stays a Liquid wallet: no keys, balances or transactions on
//! other networks.
//! - Send: a shift USDT-Liquid -> USDT or USDC on another network; the
//!   wallet pays the shift's Liquid deposit address with an ordinary Liquid
//!   send.
//! - No receive: USDT is received on Liquid. Asking for a refund address on
//!   the network of origin made a receive from another network too hard to
//!   use, so the app does not offer one.
//!
//! - [`networks`]: coins, networks and the routes the app offers, SideShift
//!   ids, address format checks.
//! - [`entities`]: wire types of the backend routes.
//! - [`client`]: [`SideshiftClient`] and the error families. Its module
//!   documentation explains how the end-user IP reaches SideShift.
//! - [`rules`]: phases, polling, amounts, and the checks a shift passes
//!   before it is funded or shown.
//! - [`store`]: one record per transfer, merged so it never moves back.
//! - [`order_ref`]: the SideShift id of each transfer, in the encrypted
//!   store.
//! - [`live`]: the public status of an order, read from SideShift.
//! - [`tracker`]: which transfers to poll, and when.
//! - [`recover`]: records rebuilt from the backend, after a reinstall.
//! - [`orchestrator`]: quote and send over the wallet and the journal.

pub mod client;
pub mod entities;
pub mod live;
pub mod networks;
pub mod orchestrator;
pub mod order_ref;
pub mod recover;
pub mod rules;
pub mod store;
pub mod swap;
pub mod swapper;
pub mod tracker;

pub use client::{
    classify_failure, SideshiftClient, SideshiftFailure, SideshiftRefusal, MAX_STATUS_IDS, SIDESHIFT_REQUEST_TIMEOUT_MS,
};
pub use entities::{
    NetworkFlag, NewQuoteRequest, NewShiftRequest, QuoteAmount, ShiftStatus, ShiftType, SideshiftCoin, SideshiftPair,
    SideshiftPermissions, SideshiftQuote, SideshiftShift, TokenDetails,
};
pub use live::{LiveError, LiveReader, LiveStatus, LIVE_READ_TIMEOUT_MS, PUBLIC_SHIFTS_URL};
pub use networks::{
    candidate_networks, check_external_address, external_family, AddressFamily, AddressIssue, StableAsset, StableCoin,
    StableNetwork, ROUTES, USDC_COIN, USDT_COIN, USDT_LIQUID,
};
pub use orchestrator::{
    CrossChainError, CrossChainSend, CrossChainWallet, Funding, PreparedFunding, SendExecution, SendQuote,
    SideshiftOrchestrator,
};
pub use order_ref::{clear_order_refs, OrderRef, OrderRefStore, ORDER_REF_PREFIX};
pub use recover::{recover_transfers, RecoverError, Recovered};
pub use rules::{
    format_units, parse_rfc3339_ms, parse_units, phase_of, poll_interval_ms, send_destination, verify_send_shift,
    AmountError, SendCheck, ShiftMismatch, TransferPhase, VerifiedDeposit, MIN_FUNDING_WINDOW_MS, USDT_LIQUID_DECIMALS,
};
pub use store::{
    merge_shift, progress_rank, Applied, NotASend, SideshiftStore, TransferKind, TransferRecord, SIDESHIFT_PREFIX,
};
pub use swap::{verify_swap_shift, SwapAsset, SwapCheck, SwapPair, SWAP_DECIMALS};
pub use swapper::{
    DepositFee, PreparedDeposit, SideshiftSwapper, SwapExecution, SwapLimits, SwapOrder, SwapQuote, SwapWallet,
};
pub use tracker::{RefreshOutcome, ShiftReserve, SideshiftTracker, TrackerUpdate, EXPIRED_WATCH_MS, MAX_BACKOFF_MS};
