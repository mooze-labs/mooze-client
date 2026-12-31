//! The journal of outgoing operations, for the hosts.

use mooze_core::store::operations as o;
use serde::{Deserialize, Serialize};

use super::ChainDto;

/// What an operation does.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub enum OperationKindDto {
    BtcSend,
    LiquidSend,
    AssetSwap,
    PegIn,
    PegOut,
    /// A fee bump of a Bitcoin send.
    BtcFeeBump,
}

impl From<o::OperationKind> for OperationKindDto {
    fn from(k: o::OperationKind) -> Self {
        match k {
            o::OperationKind::BtcSend => Self::BtcSend,
            o::OperationKind::LiquidSend => Self::LiquidSend,
            o::OperationKind::AssetSwap => Self::AssetSwap,
            o::OperationKind::PegIn => Self::PegIn,
            o::OperationKind::PegOut => Self::PegOut,
            o::OperationKind::BtcFeeBump => Self::BtcFeeBump,
        }
    }
}

/// A kind of new spend. While the outcome of an operation is unknown, the
/// host must not start another one of the same kind from the same wallet.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub enum SpendKindDto {
    /// A send of any asset, and a fee bump, which replaces a send.
    Send,
    /// The DePix deposit of a Pix withdrawal.
    PixWithdrawal,
    /// The USDT deposit of a cross-chain transfer (SideShift).
    CrossChain,
    Swap,
    PegIn,
    PegOut,
}

impl From<o::SpendKind> for SpendKindDto {
    fn from(k: o::SpendKind) -> Self {
        match k {
            o::SpendKind::Send => Self::Send,
            o::SpendKind::PixWithdrawal => Self::PixWithdrawal,
            o::SpendKind::CrossChain => Self::CrossChain,
            o::SpendKind::Swap => Self::Swap,
            o::SpendKind::PegIn => Self::PegIn,
            o::SpendKind::PegOut => Self::PegOut,
        }
    }
}

impl From<SpendKindDto> for o::SpendKind {
    fn from(k: SpendKindDto) -> Self {
        match k {
            SpendKindDto::Send => Self::Send,
            SpendKindDto::PixWithdrawal => Self::PixWithdrawal,
            SpendKindDto::CrossChain => Self::CrossChain,
            SpendKindDto::Swap => Self::Swap,
            SpendKindDto::PegIn => Self::PegIn,
            SpendKindDto::PegOut => Self::PegOut,
        }
    }
}

/// Where an operation stands. See `mooze_core::store::operations`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub enum OperationStateDto {
    Preparing,
    Signed,
    Submitting,
    Submitted,
    Succeeded,
    Unknown,
    NotSent,
    Replaced,
    FailedBeforeSubmit,
    Rejected,
}

impl From<o::OperationState> for OperationStateDto {
    fn from(s: o::OperationState) -> Self {
        use o::OperationState as S;
        match s {
            S::Preparing => Self::Preparing,
            S::Signed => Self::Signed,
            S::Submitting => Self::Submitting,
            S::Submitted => Self::Submitted,
            S::Succeeded => Self::Succeeded,
            S::Unknown => Self::Unknown,
            S::NotSent => Self::NotSent,
            S::Replaced => Self::Replaced,
            S::FailedBeforeSubmit => Self::FailedBeforeSubmit,
            S::Rejected => Self::Rejected,
        }
    }
}

/// One journal record. The signed transaction stays in the core.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
pub struct OutgoingOperationDto {
    pub local_id: String,
    pub kind: OperationKindDto,
    /// The wallet whose coins it spends.
    pub wallet: ChainDto,
    pub state: OperationStateDto,
    /// The kinds of new spend from [`Self::wallet`] it blocks while its
    /// outcome is unknown. Empty once the outcome is known.
    pub blocks: Vec<SpendKindDto>,
    pub created_at_ms: u64,
    pub destination: String,
    pub asset_id: Option<String>,
    pub amount_sat: u64,
    pub fee_sat: u64,
    pub txid: Option<String>,
    /// For a fee bump: the transaction it replaces.
    pub replaces_txid: Option<String>,
    /// For a swap: the SideSwap quote it accepted, which its support asks
    /// for.
    pub quote_id: Option<String>,
    pub last_checked_ms: Option<u64>,
    pub detail: Option<String>,
}

impl From<&o::OutgoingOperation> for OutgoingOperationDto {
    fn from(op: &o::OutgoingOperation) -> Self {
        Self {
            local_id: op.local_id.clone(),
            kind: op.kind.into(),
            wallet: op.kind.wallet().into(),
            state: op.state.into(),
            blocks: op.blocks().iter().copied().map(Into::into).collect(),
            created_at_ms: op.created_at_ms,
            destination: op.summary.destination.clone(),
            asset_id: op.summary.asset_id.clone(),
            amount_sat: op.summary.amount_sat,
            fee_sat: op.summary.fee_sat,
            txid: op.txid.clone(),
            replaces_txid: op.replaces_txid.clone(),
            quote_id: op.quote_id.clone(),
            last_checked_ms: op.last_checked_ms,
            detail: op.detail.clone(),
        }
    }
}
