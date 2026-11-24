//! Persistence over [`crate::ports::KvStore`] and [`crate::ports::SecureStore`].
//!
//! Records are JSON values under prefixed keys.

pub mod addresses;
pub mod credentials;
pub mod json;
pub mod notified;
pub mod operations;
pub mod quarantine;
pub mod records;
pub mod settings;
pub mod transactions;
pub mod wallet_data;

pub use credentials::{CredentialStore, MNEMONIC_KEY};
pub use notified::NotifiedTxRegistry;
pub use operations::{OperationJournal, OperationKind, OperationState, OperationSummary, OutgoingOperation};
pub use records::{AppLogStore, SwapAuditStore, SyncMetadataStore};
pub use settings::NodeSettings;
pub use transactions::{merge_transaction, TransactionStore};
pub use wallet_data::{wipe_wallet_data, WalletDataWipe};
