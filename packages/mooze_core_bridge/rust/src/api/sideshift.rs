//! SideShift, reached through the Mooze backend: cross-chain sends and
//! swaps between the wallet's own chains.
//!
//! - Send: USDT-Liquid out, USDT or USDC on another network in. USDT is
//!   received on Liquid, never from another network.
//! - Swap: BTC on Bitcoin against USDT or DePix on Liquid, both ways. The
//!   shift settles to and refunds to the wallet's own addresses.
//!
//! Sends and swaps share the list and the tracking: a transfer with `swap`
//! set is a swap.
//!
//! Thin wrappers over `mooze_app`. The pure helpers call `mooze_app::rules`
//! synchronously; the `MoozeCore` methods delegate to the facade.
//!
//! A failure is a `CoreError` whose message starts with `sideshift <code>`.
//! The core runs no timers: after `sideshiftRestore`, call
//! `sideshiftRefreshDue` at `nextWakeupMs`.

use flutter_rust_bridge::frb;
use mooze_app::rules;

use super::core::{delegate, MoozeCore};
pub use super::types::*;
use crate::ports::on_runtime;

// ───────────────────────────── pure helpers

/// Checks the format of an address on an external network. Null when the
/// format is valid. The address is taken as is: send the same text that was
/// checked.
#[frb(sync)]
pub fn sideshift_check_address(network: StableNetworkDto, address: String) -> Option<AddressIssueDto> {
    rules::sideshift_check_address(network, address)
}

/// External networks on which `address` has a valid format. An EVM address
/// fits every EVM network: the user picks one, never the app.
#[frb(sync)]
pub fn sideshift_candidate_networks(address: String) -> Vec<StableNetworkDto> {
    rules::sideshift_candidate_networks(address)
}

/// USDT-Liquid base units of a decimal text (8 decimals). Null when the
/// text is not a plain decimal or has more than 8 decimals.
#[frb(sync)]
pub fn sideshift_parse_units(text: String) -> Option<u64> {
    rules::sideshift_parse_units(text)
}

/// Decimal text of USDT-Liquid base units, without trailing zeros.
#[frb(sync)]
pub fn sideshift_format_units(units: u64) -> String {
    rules::sideshift_format_units(units)
}

// ───────────────────────────── MoozeCore

impl MoozeCore {
    /// Whether SideShift lets the user create transfers from where they
    /// are. False off mainnet. Ask before showing a cross-chain flow.
    pub async fn sideshift_permissions(&self) -> Result<bool, CoreError> {
        delegate!(self.sideshift_permissions())
    }

    /// The routes the app offers, in display order: the 9 USDT networks,
    /// then the 9 USDC networks. Each item is a coin on a network.
    pub async fn sideshift_networks(&self) -> Result<Vec<CrossChainNetworkDto>, CoreError> {
        delegate!(self.sideshift_networks())
    }

    /// Limits and rate of a send of USDT-Liquid as `coin` on `network`, in
    /// decimal USDT. `amount` is a decimal deposit amount; without it
    /// SideShift assumes 500 USD. A route the app does not offer fails with
    /// `sideshift not_available`.
    pub async fn sideshift_pair(
        &self,
        coin: StableCoinDto,
        network: StableNetworkDto,
        amount: Option<String>,
    ) -> Result<CrossChainPairDto, CoreError> {
        delegate!(self.sideshift_pair(coin, network, amount))
    }

    /// A fixed-rate quote to send `amount_units` of USDT-Liquid as `coin`
    /// on `network`, with the estimated L-BTC fee of the Liquid send.
    /// Creates nothing.
    pub async fn sideshift_send_quote(
        &self,
        coin: StableCoinDto,
        network: StableNetworkDto,
        amount_units: u64,
    ) -> Result<CrossChainQuoteDto, CoreError> {
        delegate!(self.sideshift_send_quote(coin, network, amount_units))
    }

    /// Creates the shift of a confirmed quote, checks it, stores it and pays
    /// its deposit from the Liquid wallet. Call only after the user
    /// confirmed `request`. Never retry on `sideshift outcome_unknown` or on
    /// a result with `outcomeUnknown`.
    pub async fn sideshift_send_execute(
        &self,
        wallet_id: String,
        request: CrossChainSendRequestDto,
    ) -> Result<CrossChainSendResultDto, CoreError> {
        delegate!(self.sideshift_send_execute(wallet_id, request))
    }

    /// Limits and rate of a swap pair, in base units of the asset given. A
    /// pair the app does not offer fails with `sideshift not_available`.
    pub async fn sideshift_swap_limits(&self, pair: SwapPairDto) -> Result<SwapLimitsDto, CoreError> {
        delegate!(self.sideshift_swap_limits(pair))
    }

    /// The largest amount the wallet can give in `pair`, the deposit's fees
    /// aside. `sideswap_api_key` is the app's SideSwap key, for a PayJoin
    /// of a Liquid wallet without L-BTC.
    pub async fn sideshift_swap_max(
        &self,
        pair: SwapPairDto,
        sideswap_api_key: Option<String>,
    ) -> Result<u64, CoreError> {
        delegate!(self.sideshift_swap_max(pair, sideswap_api_key))
    }

    /// A fixed-rate quote to give `deposit_units` in `pair`, with what the
    /// deposit costs: the Bitcoin fee at the fast rate, the L-BTC fee, or
    /// the PayJoin fee in the asset. Creates nothing.
    pub async fn sideshift_swap_quote(
        &self,
        pair: SwapPairDto,
        deposit_units: u64,
        sideswap_api_key: Option<String>,
    ) -> Result<SwapQuoteDto, CoreError> {
        delegate!(self.sideshift_swap_quote(pair, deposit_units, sideswap_api_key))
    }

    /// Creates the shift of a confirmed swap quote, checks it, stores it and
    /// pays its deposit from the wallet of departure. Call only after the
    /// user confirmed `order`. Never retry on `sideshift outcome_unknown` or
    /// on a result with `outcomeUnknown`.
    pub async fn sideshift_swap_execute(
        &self,
        wallet_id: String,
        order: SwapOrderDto,
        sideswap_api_key: Option<String>,
    ) -> Result<SwapExecutionDto, CoreError> {
        delegate!(self.sideshift_swap_execute(wallet_id, order, sideswap_api_key))
    }

    /// Stored sends and swaps of `wallet_id`, most recent first.
    pub async fn sideshift_list(&self, wallet_id: String) -> Result<Vec<CrossChainTransferDto>, CoreError> {
        delegate!(self.sideshift_list(wallet_id))
    }

    /// One stored transfer, or null.
    pub async fn sideshift_get(
        &self,
        wallet_id: String,
        transfer_id: String,
    ) -> Result<Option<CrossChainTransferDto>, CoreError> {
        delegate!(self.sideshift_get(wallet_id, transfer_id))
    }

    /// Resumes tracking of the unfinished transfers of `wallet_id`; they are
    /// due at once. Idempotent. Returns every stored transfer, most recent
    /// first.
    pub async fn sideshift_restore(&self, wallet_id: String) -> Result<Vec<CrossChainTransferDto>, CoreError> {
        delegate!(self.sideshift_restore(wallet_id))
    }

    /// Polls the tracked transfers whose time has come and stores what
    /// changed. A phase never goes back. Transport errors only reschedule.
    pub async fn sideshift_refresh_due(&self, wallet_id: String) -> Result<CrossChainRefreshDto, CoreError> {
        delegate!(self.sideshift_refresh_due(wallet_id))
    }
}
