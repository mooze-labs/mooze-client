//! Plain data types that cross the bridge. The DTOs live in `mooze_app::dto`
//! and are re-exported here so the Dart class names stay unchanged.

pub use mooze_app::dto::*;

/// Settings for [`super::core::MoozeCore::open`].
#[derive(Debug, Clone)]
pub struct CoreConfig {
    /// Directory the core may own. The app support directory is a good choice.
    pub data_dir: String,
    pub network: NetworkDto,
    pub backend: BackendDto,
    /// Custom Bitcoin node. Empty uses the default servers.
    pub bitcoin_node_url: String,
    /// Custom Liquid node. Empty uses the default servers.
    pub liquid_node_url: String,
}

/// Category of a bridge error. Dart maps it to its failure classes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CoreErrorKind {
    Service,
    Storage,
    Credential,
    Network,
    InvalidInput,
    InvalidState,
    Timeout,
    Other,
    /// The API session is missing or could not be refreshed.
    Session,
    /// A broadcast may or may not have reached the network. Never a
    /// failure: the send must not be retried as a new transaction.
    SubmissionUnknown,
    /// The built transaction's fee is above the approved maximum. Nothing
    /// was signed.
    FeeLimitExceeded,
    /// The recipient amount differs from the approved one. Nothing was
    /// signed.
    AmountChanged,
    /// The reviewed send can no longer be signed as reviewed: it expired,
    /// the wallet changed, or a coin it spends is spent or reserved.
    /// Nothing was signed; the user reviews again.
    DraftStale,
    /// The wallet does not bump the fee of this transaction, or not at this
    /// rate. Nothing was signed. The message ends with the reason:
    /// `fee bump refused: <reason>`.
    FeeBumpRefused,
    /// SideSwap reports a peg order with a payout or deposit address other
    /// than the one asked for or given. Nothing was signed or sent, and the
    /// order is failed.
    PegAddressMismatch,
    /// A PayJoin through SideSwap was refused: SideSwap takes no fee in the
    /// asset, its order failed the wallet's checks, its fee is above the
    /// cap, the balance does not cover the amount and the fee, or the
    /// transaction SideSwap signed is not the reviewed one. Nothing was
    /// signed. The message ends with the reason: `payjoin refused: <reason>`.
    PayjoinRejected,
}

/// Error thrown on the Dart side by every failing bridge call.
#[derive(Debug, Clone)]
pub struct CoreError {
    pub kind: CoreErrorKind,
    pub message: String,
}

impl std::fmt::Display for CoreError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{:?}: {}", self.kind, self.message)
    }
}

impl std::error::Error for CoreError {}

impl From<mooze_core::Error> for CoreError {
    fn from(e: mooze_core::Error) -> Self {
        mooze_app::AppError::from(e).into()
    }
}

impl From<mooze_app::AppError> for CoreError {
    fn from(e: mooze_app::AppError) -> Self {
        use mooze_app::ErrorCode as C;
        // The outcome tags first: a submission with an unknown outcome must
        // never read as a plain network failure.
        let tagged = match e.details.as_deref() {
            Some("submission_unknown") => Some(CoreErrorKind::SubmissionUnknown),
            Some("fee_changed") => Some(CoreErrorKind::FeeLimitExceeded),
            Some("amount_changed") => Some(CoreErrorKind::AmountChanged),
            Some("draft_stale") => Some(CoreErrorKind::DraftStale),
            Some("fee_bump_refused") => Some(CoreErrorKind::FeeBumpRefused),
            Some("peg_address_mismatch") => Some(CoreErrorKind::PegAddressMismatch),
            Some("payjoin_rejected") => Some(CoreErrorKind::PayjoinRejected),
            _ => None,
        };
        let kind = tagged.unwrap_or(match e.code {
            C::Service => CoreErrorKind::Service,
            C::Storage => CoreErrorKind::Storage,
            C::Credential => CoreErrorKind::Credential,
            C::Network => CoreErrorKind::Network,
            C::InvalidInput => CoreErrorKind::InvalidInput,
            C::InvalidState | C::Locked => CoreErrorKind::InvalidState,
            C::Timeout => CoreErrorKind::Timeout,
            C::Session => CoreErrorKind::Session,
            C::Transport | C::Other => CoreErrorKind::Other,
        });
        Self { kind, message: e.message }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use mooze_core::domain::ChainId;
    use mooze_core::Error as E;

    fn kind(e: E) -> CoreErrorKind {
        CoreError::from(e).kind
    }

    #[test]
    fn send_outcomes_keep_their_own_kinds() {
        assert_eq!(
            kind(E::SubmissionUnknown { chain: ChainId::Bitcoin, message: "connection reset".into() }),
            CoreErrorKind::SubmissionUnknown
        );
        assert_eq!(kind(E::FeeLimitExceeded { actual_sat: 300, max_sat: 200 }), CoreErrorKind::FeeLimitExceeded);
        assert_eq!(kind(E::AmountChanged { expected_sat: 100, actual_sat: 99 }), CoreErrorKind::AmountChanged);
        assert_eq!(kind(E::DraftStale { reason: "expired".into() }), CoreErrorKind::DraftStale);
        let refused =
            CoreError::from(E::FeeBumpRefused { reason: mooze_core::wallet::fee_bump::FeeBumpRefusal::NoChange });
        assert_eq!(
            (refused.kind, refused.message.as_str()),
            (CoreErrorKind::FeeBumpRefused, "fee bump refused: no_change")
        );
    }

    // The hosts tell a peg stopped for its order addresses apart from
    // another refusal of SideSwap.
    #[test]
    fn a_peg_address_mismatch_keeps_its_kind() {
        let tagged = mooze_app::AppError {
            code: mooze_app::ErrorCode::Service,
            message: "x".into(),
            details: Some("peg_address_mismatch".into()),
        };
        assert_eq!(CoreError::from(tagged).kind, CoreErrorKind::PegAddressMismatch);
        let untagged = mooze_app::AppError::new(mooze_app::ErrorCode::Service, "x");
        assert_eq!(CoreError::from(untagged).kind, CoreErrorKind::Service);
    }

    // The hosts tell a refused PayJoin apart, and read its reason from the
    // end of the message.
    #[test]
    fn a_refused_payjoin_keeps_its_kind_and_reason() {
        use mooze_core::sideswap::payjoin::PayjoinRejectReason as R;
        let refused = CoreError::from(E::PayjoinRejected { reason: R::InsufficientAsset });
        assert_eq!(refused.kind, CoreErrorKind::PayjoinRejected);
        assert!(refused.message.ends_with("payjoin refused: insufficient_asset"), "{}", refused.message);
    }

    #[test]
    fn an_unknown_submission_never_reads_as_a_network_failure() {
        assert_eq!(kind(E::Network("timeout".into())), CoreErrorKind::Network);
        assert_ne!(
            kind(E::SubmissionUnknown { chain: ChainId::Liquid, message: "timeout".into() }),
            CoreErrorKind::Network
        );
    }

    #[test]
    fn other_errors_keep_their_code_kinds() {
        assert_eq!(kind(E::InvalidInput("x".into())), CoreErrorKind::InvalidInput);
        assert_eq!(kind(E::FeeRateRequired), CoreErrorKind::InvalidInput);
        assert_eq!(
            kind(E::InvalidFeeRate { chain: ChainId::Liquid, reason: "NaN sat/vB".into() }),
            CoreErrorKind::InvalidInput
        );
        assert_eq!(kind(E::Timeout("x".into())), CoreErrorKind::Timeout);
        assert_eq!(kind(E::InsufficientFeeAsset { missing_sat: 1 }), CoreErrorKind::Other);
    }
}
