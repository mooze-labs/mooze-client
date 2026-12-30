//! Error type for the whole crate.

use crate::domain::ChainId;

/// Result alias for the crate.
pub type Result<T> = std::result::Result<T, Error>;

/// Every error the core returns.
#[derive(Debug, thiserror::Error, Clone, PartialEq, Eq)]
pub enum Error {
    #[error("insufficient L-BTC for fees: missing {missing_sat} sats")]
    InsufficientFeeAsset { missing_sat: u64 },
    #[error("recipient amount changed from {expected_sat} to {actual_sat}")]
    AmountChanged { expected_sat: u64, actual_sat: u64 },
    #[error("fee {actual_sat} exceeds approved maximum {max_sat}")]
    FeeLimitExceeded { actual_sat: u64, max_sat: u64 },
    #[error("submission outcome unknown on {chain:?}: {message}")]
    SubmissionUnknown { chain: ChainId, message: String },
    /// The reviewed send can no longer be signed as reviewed: it expired,
    /// its wallet changed, or one of its coins is spent or reserved.
    /// Nothing was signed; the user reviews the send again.
    #[error("reviewed send no longer valid: {reason}")]
    DraftStale { reason: String },
    /// A Bitcoin send came without a fee rate. The wallet has no default
    /// rate: an implicit one would be BDK's 1 sat/vB, which can leave the
    /// transaction stuck. Nothing was built.
    #[error("a Bitcoin send needs a fee rate")]
    FeeRateRequired,
    /// A fee rate that is not a number, not positive, or outside the
    /// bounds of its chain (see [`crate::wallet::fees`]). Nothing was built.
    #[error("invalid {chain:?} fee rate: {reason}")]
    InvalidFeeRate { chain: ChainId, reason: String },
    /// A SideSwap PSET did not match the quote the user accepted, or the
    /// quote is not the accepted one any more. Nothing was signed.
    #[error("swap offer rejected: {reason}")]
    SwapPsetRejected { reason: crate::sideswap::verify::SwapRejectReason },
    /// A PayJoin through SideSwap was refused: its order, its fee, or the
    /// transaction SideSwap signed (see `sideswap::payjoin`). Nothing was
    /// signed by the wallet.
    #[error("payjoin refused: {}", reason.code())]
    PayjoinRejected { reason: crate::sideswap::payjoin::PayjoinRejectReason },
    /// The wallet does not bump the fee of this transaction, or not at this
    /// rate (see [`crate::wallet::fee_bump`]). Nothing was signed.
    #[error("fee bump refused: {reason}")]
    FeeBumpRefused { reason: crate::wallet::fee_bump::FeeBumpRefusal },
    /// The app could not finish a boot phase.
    #[error("boot failed in phase {phase}: {message}")]
    Boot { phase: String, message: String },

    /// A chain sync failed.
    #[error("sync failed on {chain:?}: {message}")]
    Sync { chain: ChainId, message: String },

    /// A wallet service operation failed.
    #[error("wallet service failed on {chain:?}: {message}")]
    Service { chain: ChainId, message: String },

    /// The key-value store failed or holds corrupt data.
    #[error("storage: {0}")]
    Storage(String),

    /// Credentials are missing, invalid or unreadable.
    #[error("credentials: {0}")]
    Credential(String),

    /// The API session is missing or expired.
    #[error("session: {0}")]
    Session(String),

    /// A transport (HTTP or WebSocket) failed before a response arrived.
    #[error("network: {0}")]
    Network(String),

    /// The server answered with a non-success status.
    #[error("http {status}: {body}")]
    Http { status: u16, body: String },

    /// A `/sideshift/*` route refused the call and said why in its `code`.
    /// A refusal without a code is an [`Error::Http`].
    #[error("{0}")]
    SideshiftRefused(Box<crate::sideshift::SideshiftRefusal>),

    /// A remote peer sent data the core cannot parse.
    #[error("protocol: {0}")]
    Protocol(String),

    /// The caller passed invalid input.
    #[error("invalid input: {0}")]
    InvalidInput(String),

    /// The operation is not allowed in the current state.
    #[error("invalid state: {0}")]
    InvalidState(String),

    /// The operation timed out.
    #[error("timeout: {0}")]
    Timeout(String),

    /// Anything else.
    #[error("unexpected: {0}")]
    Unexpected(String),
}

impl Error {
    /// Builds a [`Error::Service`] from any displayable cause.
    pub fn service(chain: ChainId, cause: impl std::fmt::Display) -> Self {
        Error::Service { chain, message: cause.to_string() }
    }

    /// Builds a [`Error::Storage`] from any displayable cause.
    pub fn storage(cause: impl std::fmt::Display) -> Self {
        Error::Storage(cause.to_string())
    }

    /// Builds a [`Error::Protocol`] from any displayable cause.
    pub fn protocol(cause: impl std::fmt::Display) -> Self {
        Error::Protocol(cause.to_string())
    }

    /// Builds a [`Error::InvalidInput`] from any displayable cause.
    pub fn invalid(cause: impl std::fmt::Display) -> Self {
        Error::InvalidInput(cause.to_string())
    }

    /// True if a retry can succeed (transport errors, timeouts, 5xx, 429).
    pub fn is_transient(&self) -> bool {
        match self {
            Error::Network(_) | Error::Timeout(_) => true,
            Error::Http { status, .. } => transient_status(*status),
            Error::SideshiftRefused(refusal) => transient_status(refusal.status),
            _ => false,
        }
    }
}

fn transient_status(status: u16) -> bool {
    status == 429 || status >= 500
}

impl From<serde_json::Error> for Error {
    fn from(e: serde_json::Error) -> Self {
        Error::Protocol(format!("json: {e}"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // The bridge has no kind for a short L-BTC balance: the mobile app tells
    // it apart by this text (`insufficientBalanceError`). A new text would
    // show the generic "insufficient funds" copy instead of the L-BTC one.
    #[test]
    fn a_short_fee_asset_keeps_the_text_the_hosts_read() {
        let e = Error::InsufficientFeeAsset { missing_sat: 5 };
        assert_eq!(e.to_string(), "insufficient L-BTC for fees: missing 5 sats");
        let wrapped = Error::service(ChainId::Liquid, &e);
        assert!(wrapped.to_string().contains("insufficient L-BTC for fees"));
    }
}
