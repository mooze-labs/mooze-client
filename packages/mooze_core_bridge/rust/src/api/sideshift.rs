//! Cross-chain stablecoins through SideShift, reached through the Mooze
//! backend. The wallet side is always USDT-Liquid; the other side is USDT
//! or USDC on another network.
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

    /// Limits and rate between USDT-Liquid and `coin` on `network` in
    /// `direction`, in decimal units of the deposit coin. `amount` is a
    /// decimal deposit amount; without it SideShift assumes 500 USD. A route
    /// the app does not offer fails with `sideshift not_available`.
    pub async fn sideshift_pair(
        &self,
        direction: TransferDirectionDto,
        coin: StableCoinDto,
        network: StableNetworkDto,
        amount: Option<String>,
    ) -> Result<CrossChainPairDto, CoreError> {
        delegate!(self.sideshift_pair(direction, coin, network, amount))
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

    /// Creates a shift from `coin` on `network` to the wallet, where it
    /// arrives as USDT-Liquid; checks it, stores it and starts tracking it.
    /// `refund_address` is the user's address on `network` for refunds, if
    /// they gave one.
    pub async fn sideshift_receive_create(
        &self,
        wallet_id: String,
        coin: StableCoinDto,
        network: StableNetworkDto,
        refund_address: Option<String>,
    ) -> Result<CrossChainTransferDto, CoreError> {
        delegate!(self.sideshift_receive_create(wallet_id, coin, network, refund_address))
    }

    /// Stored transfers of `wallet_id`, most recent first.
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

    /// Tells SideShift where to return the deposit of a receive. The
    /// address must be on the deposit network.
    pub async fn sideshift_set_refund_address(
        &self,
        wallet_id: String,
        transfer_id: String,
        address: String,
        memo: Option<String>,
    ) -> Result<CrossChainTransferDto, CoreError> {
        delegate!(self.sideshift_set_refund_address(wallet_id, transfer_id, address, memo))
    }

    /// Expires a transfer without a deposit. SideShift refuses it in the
    /// first 5 minutes.
    pub async fn sideshift_cancel(
        &self,
        wallet_id: String,
        transfer_id: String,
    ) -> Result<CrossChainTransferDto, CoreError> {
        delegate!(self.sideshift_cancel(wallet_id, transfer_id))
    }
}
