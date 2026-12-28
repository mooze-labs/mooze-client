use serde::{Deserialize, Serialize};

use super::{ChainId, FeePriority, Transaction};

/// Request to send funds on-chain.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SendRequest {
    pub chain: ChainId,
    pub destination: String,
    pub amount_sat: u64,
    /// Liquid asset id. `None` means the chain's native asset.
    pub asset_id: Option<String>,
    pub fee_priority: FeePriority,
    pub label: Option<String>,
    /// Not supported: both wallets refuse a request with it set, before
    /// anything is built. To send the whole balance, use `drain`.
    pub subtract_fee_from_amount: bool,
    pub fee_rate_override_sat_per_vbyte: Option<f64>,
    /// Send the whole balance of the asset.
    pub drain: bool,
}

impl SendRequest {
    /// Request with default options.
    pub fn new(chain: ChainId, destination: impl Into<String>, amount_sat: u64) -> Self {
        Self {
            chain,
            destination: destination.into(),
            amount_sat,
            asset_id: None,
            fee_priority: FeePriority::Medium,
            label: None,
            subtract_fee_from_amount: false,
            fee_rate_override_sat_per_vbyte: None,
            drain: false,
        }
    }
}

/// Result of a broadcast.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BroadcastResult {
    pub chain: ChainId,
    pub tx_id: String,
    pub transaction: Transaction,
    pub fee_paid_sat: Option<u64>,
}

/// A send built for review. The wallet keeps the unsigned transaction;
/// confirming `draft_id` signs that transaction and no other.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SendDraft {
    pub draft_id: String,
    pub chain: ChainId,
    pub destination: String,
    /// The Liquid asset sent; `None` on Bitcoin.
    pub asset_id: Option<String>,
    /// What reaches the destination, read from the built transaction. For
    /// a drain: the coins it spends minus the fee, fixed at review.
    pub amount_sat: u64,
    /// Network fee; on Liquid always in L-BTC.
    pub fee_sat: u64,
    pub drain: bool,
    /// The coins it spends, as `txid:vout`.
    pub inputs: Vec<String>,
    /// After this time the draft can no longer be confirmed.
    pub expires_at_ms: u64,
    /// The asset a PayJoin fee is paid in (the sent asset). `None` when the
    /// network fee is paid in L-BTC.
    pub fee_asset_id: Option<String>,
    /// The PayJoin fee, in base units of [`Self::fee_asset_id`]. The
    /// network fee [`Self::fee_sat`] is then paid by SideSwap's L-BTC.
    pub asset_fee_sat: Option<u64>,
}

/// Unsigned Liquid send, ready for review and signing.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LiquidSendDraft {
    /// Base64 PSET.
    pub pset: String,
    pub destination: String,
    pub amount_sat: u64,
    pub fee_sat: u64,
    pub fee_rate_sat_per_kvb: f64,
    pub drain: bool,
}

impl LiquidSendDraft {
    /// Amount plus fee.
    pub fn total_sat(&self) -> u64 {
        self.amount_sat + self.fee_sat
    }
}

/// Send and receive limits for a chain.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PaymentLimits {
    pub chain: ChainId,
    pub send_min_sat: u64,
    pub send_max_sat: u64,
    pub receive_min_sat: Option<u64>,
    pub receive_max_sat: Option<u64>,
}
