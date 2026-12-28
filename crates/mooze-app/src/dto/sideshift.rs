//! Cross-chain stablecoins through SideShift (`mooze_core::sideshift`), for
//! the mobile app only: these methods are not in `for_each_app_method!`.
//!
//! Two kinds of transfer: a send (USDT-Liquid out, USDT or USDC on another
//! network in) and a swap between the wallet's Bitcoin and Liquid wallets
//! (BTC against USDT or DePix). Amounts of the wallet are base units
//! (8 decimals). Amounts of SideShift are decimal strings, shown as they
//! come.

use mooze_core::sideshift::{
    AddressIssue, DepositFee, ShiftType, StableCoin, StableNetwork, SwapAsset, SwapPair, TransferKind, TransferPhase,
    TransferRecord,
};
use serde::{Deserialize, Serialize};

/// A network that carries a stablecoin.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub enum StableNetworkDto {
    Liquid,
    Ethereum,
    Tron,
    Bsc,
    Solana,
    Polygon,
    Arbitrum,
    Optimism,
    Avalanche,
    Ton,
    Base,
    Stellar,
}

impl From<StableNetwork> for StableNetworkDto {
    fn from(n: StableNetwork) -> Self {
        match n {
            StableNetwork::Liquid => Self::Liquid,
            StableNetwork::Ethereum => Self::Ethereum,
            StableNetwork::Tron => Self::Tron,
            StableNetwork::Bsc => Self::Bsc,
            StableNetwork::Solana => Self::Solana,
            StableNetwork::Polygon => Self::Polygon,
            StableNetwork::Arbitrum => Self::Arbitrum,
            StableNetwork::Optimism => Self::Optimism,
            StableNetwork::Avalanche => Self::Avalanche,
            StableNetwork::Ton => Self::Ton,
            StableNetwork::Base => Self::Base,
            StableNetwork::Stellar => Self::Stellar,
        }
    }
}

impl From<StableNetworkDto> for StableNetwork {
    fn from(n: StableNetworkDto) -> Self {
        match n {
            StableNetworkDto::Liquid => Self::Liquid,
            StableNetworkDto::Ethereum => Self::Ethereum,
            StableNetworkDto::Tron => Self::Tron,
            StableNetworkDto::Bsc => Self::Bsc,
            StableNetworkDto::Solana => Self::Solana,
            StableNetworkDto::Polygon => Self::Polygon,
            StableNetworkDto::Arbitrum => Self::Arbitrum,
            StableNetworkDto::Optimism => Self::Optimism,
            StableNetworkDto::Avalanche => Self::Avalanche,
            StableNetworkDto::Ton => Self::Ton,
            StableNetworkDto::Base => Self::Base,
            StableNetworkDto::Stellar => Self::Stellar,
        }
    }
}

/// The stablecoin on the other side of a transfer. The wallet holds only
/// USDT-Liquid: USDC is sent from it and arrives in it as USDT-Liquid.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub enum StableCoinDto {
    Usdt,
    Usdc,
}

impl From<StableCoin> for StableCoinDto {
    fn from(c: StableCoin) -> Self {
        match c {
            StableCoin::Usdt => Self::Usdt,
            StableCoin::Usdc => Self::Usdc,
        }
    }
}

impl From<StableCoinDto> for StableCoin {
    fn from(c: StableCoinDto) -> Self {
        match c {
            StableCoinDto::Usdt => Self::Usdt,
            StableCoinDto::Usdc => Self::Usdc,
        }
    }
}

/// What the user sees of a transfer. `Completed` only once the payment is
/// confirmed on the destination network.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub enum TransferPhaseDto {
    AwaitingDeposit,
    DepositDetected,
    Processing,
    Sending,
    Completed,
    Refunding,
    Refunded,
    Expired,
    /// Review, several deposits, a refund without an address, a late
    /// deposit, or a state the app does not know.
    NeedsAttention,
    /// Refused before SideShift created anything. No funds moved.
    Failed,
}

impl From<TransferPhase> for TransferPhaseDto {
    fn from(p: TransferPhase) -> Self {
        match p {
            TransferPhase::AwaitingDeposit => Self::AwaitingDeposit,
            TransferPhase::DepositDetected => Self::DepositDetected,
            TransferPhase::Processing => Self::Processing,
            TransferPhase::Sending => Self::Sending,
            TransferPhase::Completed => Self::Completed,
            TransferPhase::Refunding => Self::Refunding,
            TransferPhase::Refunded => Self::Refunded,
            TransferPhase::Expired => Self::Expired,
            TransferPhase::NeedsAttention => Self::NeedsAttention,
            TransferPhase::Failed => Self::Failed,
        }
    }
}

/// Why a pasted address cannot be used on a network.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub enum AddressIssueDto {
    Empty,
    /// Spaces or line breaks inside: a copy error, never trimmed silently.
    Whitespace,
    /// A valid address of another network, for example TRON for Solana.
    OtherNetwork,
    Malformed,
    /// Liquid addresses are checked by the wallet, not here.
    Liquid,
}

impl From<AddressIssue> for AddressIssueDto {
    fn from(i: AddressIssue) -> Self {
        match i {
            AddressIssue::Empty => Self::Empty,
            AddressIssue::Whitespace => Self::Whitespace,
            AddressIssue::OtherNetwork => Self::OtherNetwork,
            AddressIssue::Malformed => Self::Malformed,
            AddressIssue::Liquid => Self::Liquid,
        }
    }
}

/// A route the app offers for cross-chain transfers: a coin on a network.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct CrossChainNetworkDto {
    pub coin: StableCoinDto,
    pub network: StableNetworkDto,
    pub display_name: String,
    /// What cards and exchanges print next to the network, like `TRC-20`.
    pub token_standard: Option<String>,
    pub needs_memo: bool,
}

/// Limits and rate of a pair, in decimal units of the deposit coin.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct CrossChainPairDto {
    pub min: String,
    pub max: String,
    pub rate: String,
}

/// A fixed-rate quote to send USDT-Liquid as `coin` on another network.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct CrossChainQuoteDto {
    pub quote_id: String,
    /// The coin that arrives on `network`.
    pub coin: StableCoinDto,
    pub network: StableNetworkDto,
    /// USDT-Liquid to pay, 8 decimals.
    pub deposit_units: u64,
    /// Decimal amount of `coin` that arrives on the destination network.
    pub settle_amount: String,
    pub rate: String,
    pub expires_at_ms: u64,
    /// Estimated L-BTC fee of the Liquid send, in sats. With
    /// `missing_fee_sat`, the L-BTC that is missing: a lower bound.
    pub fee_estimate_sat: u64,
    /// L-BTC the wallet lacks to pay the fee, in sats. The quote can be
    /// reviewed but not sent.
    pub missing_fee_sat: Option<u64>,
}

/// What the user confirmed for a send.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct CrossChainSendRequestDto {
    pub quote_id: String,
    /// The coin that arrives on `network`.
    pub coin: StableCoinDto,
    pub network: StableNetworkDto,
    /// The destination address, as shown to the user.
    pub destination: String,
    pub destination_memo: Option<String>,
    /// USDT-Liquid of the quote, 8 decimals.
    pub deposit_units: u64,
    /// Highest L-BTC fee the user accepted, in sats.
    pub max_fee_sat: u64,
}

/// One side of a swap: BTC on Bitcoin, USDT or DePix on Liquid.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub enum SwapAssetDto {
    Btc,
    Usdt,
    Depix,
}

impl From<SwapAsset> for SwapAssetDto {
    fn from(a: SwapAsset) -> Self {
        match a {
            SwapAsset::Btc => Self::Btc,
            SwapAsset::Usdt => Self::Usdt,
            SwapAsset::Depix => Self::Depix,
        }
    }
}

impl From<SwapAssetDto> for SwapAsset {
    fn from(a: SwapAssetDto) -> Self {
        match a {
            SwapAssetDto::Btc => Self::Btc,
            SwapAssetDto::Usdt => Self::Usdt,
            SwapAssetDto::Depix => Self::Depix,
        }
    }
}

/// What a swap gives and what it gets.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct SwapPairDto {
    pub from: SwapAssetDto,
    pub to: SwapAssetDto,
}

impl From<SwapPair> for SwapPairDto {
    fn from(p: SwapPair) -> Self {
        Self { from: p.from.into(), to: p.to.into() }
    }
}

/// Limits and rate of a swap pair, in base units of the asset given.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct SwapLimitsDto {
    pub min_units: u64,
    pub max_units: u64,
    /// Units received per unit given, as SideShift prints it.
    pub rate: String,
}

/// A fixed-rate quote of a swap. Base units, 8 decimals.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct SwapQuoteDto {
    pub quote_id: String,
    pub pair: SwapPairDto,
    /// What the wallet gives.
    pub deposit_units: u64,
    /// What arrives, every SideShift fee taken.
    pub settle_units: u64,
    pub rate: String,
    pub expires_at_ms: u64,
    /// Network fee of the deposit: sats of BTC, or of L-BTC. 0 when SideSwap
    /// pays it through a PayJoin.
    pub network_fee_sat: u64,
    /// Fee of a PayJoin deposit, in base units of the asset given.
    pub asset_fee_units: Option<u64>,
    /// Rate of a Bitcoin deposit, sat/vB: send it back with the order.
    pub fee_rate_sat_per_vbyte: Option<u64>,
}

/// What the user confirmed for a swap.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct SwapOrderDto {
    pub quote_id: String,
    pub pair: SwapPairDto,
    pub deposit_units: u64,
    pub settle_units: u64,
    /// The quote's rate of a Bitcoin deposit.
    pub fee_rate_sat_per_vbyte: Option<u64>,
    /// Highest network fee accepted, in sats of BTC or L-BTC.
    pub max_network_fee_sat: u64,
    /// Highest PayJoin fee accepted, in base units of the asset given. 0
    /// when the quote showed none.
    pub max_asset_fee_units: u64,
}

/// Result of `sideshift_swap_execute`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct SwapExecutionDto {
    pub transfer: CrossChainTransferDto,
    pub txid: Option<String>,
    /// The deposit broadcast got no answer that settles it: it may be on
    /// the network. Never pay it again; the swap is tracked as funded.
    pub outcome_unknown: bool,
    pub network_fee_sat: u64,
    pub asset_fee_units: Option<u64>,
}

impl SwapQuoteDto {
    pub(crate) fn fee(&mut self, fee: DepositFee) {
        self.network_fee_sat = fee.network_fee_sat;
        self.asset_fee_units = fee.asset_fee_units;
        self.fee_rate_sat_per_vbyte = fee.fee_rate_sat_per_vbyte;
    }
}

/// One transfer, as stored by the core: a send or a swap.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct CrossChainTransferDto {
    /// Mooze id of the shift (UUID), never the SideShift id.
    pub id: String,
    /// The coin of the destination of a send. `None` for a swap.
    pub coin: Option<StableCoinDto>,
    /// The network of the destination of a send. `None` for a swap.
    pub network: Option<StableNetworkDto>,
    /// The pair of a swap. `None` for a send.
    pub swap: Option<SwapPairDto>,
    pub phase: TransferPhaseDto,
    /// Raw backend status, for support.
    pub status: String,
    pub fixed_rate: bool,
    pub created_at_ms: u64,
    pub updated_at_ms: u64,
    pub expires_at_ms: Option<u64>,
    pub deposit_address: Option<String>,
    pub deposit_memo: Option<String>,
    pub deposit_min: Option<String>,
    pub deposit_max: Option<String>,
    pub deposit_amount: Option<String>,
    pub settle_amount: Option<String>,
    pub rate: Option<String>,
    pub network_fee: Option<String>,
    /// What the wallet pays, 8 decimals: USDT-Liquid for a send, the asset
    /// given for a swap.
    pub amount_units: Option<u64>,
    /// Where the shift settles: the external destination of a send, the
    /// wallet's own address of a swap.
    pub counterparty_address: String,
    /// The wallet's own address where SideShift returns a refund.
    pub refund_address: Option<String>,
    pub funding_txid: Option<String>,
    pub deposit_hash: Option<String>,
    pub settle_hash: Option<String>,
    pub issue: Option<String>,
    pub is_terminal: bool,
}

/// Result of `sideshift_refresh_due`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct CrossChainRefreshDto {
    /// Every stored transfer of the wallet, most recent first.
    pub transfers: Vec<CrossChainTransferDto>,
    /// Ids that changed in this call.
    pub changed: Vec<String>,
    /// Transfers that changed in this call and reached a terminal phase.
    pub finished: Vec<CrossChainTransferDto>,
    /// When to call again. `None`: nothing left to poll.
    pub next_wakeup_ms: Option<u64>,
}

/// Result of `sideshift_send_execute`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct CrossChainSendResultDto {
    pub transfer: CrossChainTransferDto,
    pub txid: Option<String>,
    /// The Liquid broadcast got no answer that settles it: it may be on the
    /// network. Never send it again; the transfer is tracked as funded.
    pub outcome_unknown: bool,
}

impl From<&TransferRecord> for CrossChainTransferDto {
    fn from(r: &TransferRecord) -> Self {
        let s = &r.shift;
        let (coin, network, swap) = match r.kind {
            TransferKind::Send { to } => (Some(to.coin.into()), Some(to.network.into()), None),
            TransferKind::Swap { pair } => (None, None, Some(pair.into())),
        };
        Self {
            id: r.id.clone(),
            coin,
            network,
            swap,
            phase: r.phase.into(),
            status: s.status.as_str().to_owned(),
            fixed_rate: s.shift_type == ShiftType::Fixed,
            created_at_ms: r.created_at_ms,
            updated_at_ms: r.updated_at_ms,
            expires_at_ms: r.expires_at_ms(),
            deposit_address: s.deposit_address.clone(),
            deposit_memo: s.deposit_memo.clone(),
            deposit_min: s.deposit_min.clone(),
            deposit_max: s.deposit_max.clone(),
            deposit_amount: s.deposit_amount.clone(),
            settle_amount: s.settle_amount.clone(),
            rate: s.rate.clone(),
            network_fee: s.settle_coin_network_fee.clone(),
            amount_units: r.deposit_units,
            counterparty_address: r.counterparty_address.clone(),
            refund_address: r.refund_address.clone().or_else(|| s.refund_address.clone()),
            funding_txid: r.funding_txid.clone(),
            deposit_hash: s.deposit_hash.clone(),
            settle_hash: s.settle_hash.clone(),
            issue: s.issue.clone(),
            is_terminal: r.phase.is_terminal(),
        }
    }
}
