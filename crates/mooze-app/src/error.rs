//! One flat error for every facade method.

use serde::{Deserialize, Serialize};

/// Stable error category. Serialized as `snake_case` text.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
#[serde(rename_all = "snake_case")]
pub enum ErrorCode {
    Service,
    Storage,
    Credential,
    Network,
    InvalidInput,
    InvalidState,
    Timeout,
    Session,
    /// The secure store is locked. Web hosts set it; see the spec.
    Locked,
    /// The host transport failed. Hosts set it; the facade never does.
    Transport,
    Other,
}

/// Error every facade method returns.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, thiserror::Error)]
#[cfg_attr(feature = "codegen", derive(ts_rs::TS))]
#[error("{code:?}: {message}")]
pub struct AppError {
    pub code: ErrorCode,
    pub message: String,
    /// Extra text for logs and support, never shown as the main message.
    pub details: Option<String>,
}

pub type Result<T> = std::result::Result<T, AppError>;

impl AppError {
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self { code, message: message.into(), details: None }
    }

    pub fn invalid_input(message: impl Into<String>) -> Self {
        Self::new(ErrorCode::InvalidInput, message)
    }

    pub fn invalid_state(message: impl Into<String>) -> Self {
        Self::new(ErrorCode::InvalidState, message)
    }
}

impl From<mooze_core::Error> for AppError {
    fn from(e: mooze_core::Error) -> Self {
        use mooze_core::Error as E;
        let code = match &e {
            E::Service { .. } | E::Sync { .. } => ErrorCode::Service,
            E::Storage(_) => ErrorCode::Storage,
            E::Credential(_) => ErrorCode::Credential,
            E::Network(_) | E::Http { .. } | E::SideshiftRefused(_) => ErrorCode::Network,
            E::InvalidInput(_) | E::FeeRateRequired | E::InvalidFeeRate { .. } => ErrorCode::InvalidInput,
            E::InvalidState(_) | E::DraftStale { .. } | E::FeeBumpRefused { .. } => ErrorCode::InvalidState,
            E::Timeout(_) => ErrorCode::Timeout,
            E::Session(_) => ErrorCode::Session,
            _ => ErrorCode::Other,
        };
        let details = match &e {
            E::InsufficientFeeAsset { .. } => Some("insufficient_fee_asset".into()),
            E::FeeLimitExceeded { .. } => Some("fee_changed".into()),
            E::AmountChanged { .. } => Some("amount_changed".into()),
            E::SubmissionUnknown { .. } => Some("submission_unknown".into()),
            E::DraftStale { .. } => Some("draft_stale".into()),
            E::FeeRateRequired => Some("fee_rate_required".into()),
            E::InvalidFeeRate { .. } => Some("invalid_fee_rate".into()),
            E::SwapPsetRejected { .. } => Some("swap_pset_rejected".into()),
            E::PayjoinRejected { .. } => Some("payjoin_rejected".into()),
            E::FeeBumpRefused { .. } => Some("fee_bump_refused".into()),
            _ => None,
        };
        Self { code, message: e.to_string(), details }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use mooze_core::domain::ChainId;
    use mooze_core::Error as E;

    #[test]
    fn bounded_send_errors_preserve_stable_detail_tags() {
        let fee = AppError::from(mooze_core::Error::FeeLimitExceeded { actual_sat: 101, max_sat: 100 });
        assert_eq!(fee.details.as_deref(), Some("fee_changed"));
        let uncertain =
            AppError::from(mooze_core::Error::SubmissionUnknown { chain: ChainId::Liquid, message: "timeout".into() });
        assert_eq!(uncertain.details.as_deref(), Some("submission_unknown"));
        assert_ne!(AppError::from(mooze_core::Error::Network("timeout".into())).details, uncertain.details);
        let stale = AppError::from(mooze_core::Error::DraftStale { reason: "expired".into() });
        assert_eq!((stale.code, stale.details.as_deref()), (ErrorCode::InvalidState, Some("draft_stale")));
        let no_rate = AppError::from(mooze_core::Error::FeeRateRequired);
        assert_eq!((no_rate.code, no_rate.details.as_deref()), (ErrorCode::InvalidInput, Some("fee_rate_required")));
        let bad_rate =
            AppError::from(mooze_core::Error::InvalidFeeRate { chain: ChainId::Bitcoin, reason: "x".into() });
        assert_eq!((bad_rate.code, bad_rate.details.as_deref()), (ErrorCode::InvalidInput, Some("invalid_fee_rate")));
        let rejected = AppError::from(mooze_core::Error::SwapPsetRejected {
            reason: mooze_core::sideswap::SwapRejectReason::ReceiveTooLow,
        });
        assert_eq!(rejected.details.as_deref(), Some("swap_pset_rejected"));
        // The mobile app reads this prefix (`swapExecutionError`); the reason
        // code stays in the message for the logs.
        assert_eq!(rejected.message, "swap offer rejected: receive_too_low");
        // The hosts read the reason of a refused fee bump from the message.
        let refused = AppError::from(mooze_core::Error::FeeBumpRefused {
            reason: mooze_core::wallet::fee_bump::FeeBumpRefusal::ChangeTooSmall,
        });
        assert_eq!((refused.code, refused.details.as_deref()), (ErrorCode::InvalidState, Some("fee_bump_refused")));
        assert_eq!(refused.message, "fee bump refused: change_too_small");
    }

    #[test]
    fn core_errors_map_to_stable_codes() {
        let cases: Vec<(E, ErrorCode)> = vec![
            (E::service(ChainId::Liquid, "x"), ErrorCode::Service),
            (E::storage("x"), ErrorCode::Storage),
            (E::Credential("x".into()), ErrorCode::Credential),
            (E::Network("x".into()), ErrorCode::Network),
            (E::Http { status: 500, body: "x".into() }, ErrorCode::Network),
            (E::InvalidInput("x".into()), ErrorCode::InvalidInput),
            (E::InvalidState("x".into()), ErrorCode::InvalidState),
            (E::Timeout("x".into()), ErrorCode::Timeout),
            (E::Session("x".into()), ErrorCode::Session),
            (E::Unexpected("x".into()), ErrorCode::Other),
        ];
        for (e, code) in cases {
            assert_eq!(AppError::from(e).code, code);
        }
    }

    #[test]
    fn code_serializes_as_snake_case() {
        assert_eq!(serde_json::to_string(&ErrorCode::InvalidInput).unwrap(), "\"invalid_input\"");
    }
}
