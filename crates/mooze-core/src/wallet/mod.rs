//! Wallet engines.
//!
//! - [`bitcoin::BitcoinWallet`] wraps a BDK wallet and an esplora client.
//! - [`liquid::LiquidWallet`] wraps an LWK wollet and an esplora client.
//! - [`descriptors`] derives the same keys and addresses as existing user wallets.
//! - [`endpoints`] holds default esplora URLs and the failover policy.
//!
//! Network I/O goes through `bdk_esplora` and `lwk_wollet::asyncr`, which
//! use `reqwest`. On native targets the platform must poll those futures
//! inside a tokio runtime. On wasm they use `fetch`.

pub mod backend;
pub mod bitcoin;
pub mod broadcast;
pub mod descriptors;
pub mod drafts;
pub mod endpoints;
pub mod explorer;
pub mod fee_bump;
pub mod fees;
pub mod history;
pub mod lifecycle;
pub mod liquid;
pub mod mnemonic;
pub mod progress;
pub mod tracker;

pub use backend::{ChainBackend, ElectrumConfig};
pub use bitcoin::BitcoinWallet;
pub use endpoints::EndpointResolver;
pub use explorer::{AddressOwnership, DerivedAddressInfo, Keychain, NextUnusedAddress, WalletUtxoInfo};
pub use liquid::LiquidWallet;
pub use progress::{ScanPoint, ScanProgress, ScanStep};

use std::future::Future;

use futures::future::{select, Either};

/// Runs `work` unless `stop` resolves first. Then returns `None`, and
/// `work` is dropped where it waits. When both are ready, `work` wins.
pub(crate) async fn unless_stopped<T>(work: impl Future<Output = T>, stop: impl Future<Output = ()>) -> Option<T> {
    futures::pin_mut!(work, stop);
    match select(work, stop).await {
        Either::Left((value, _)) => Some(value),
        Either::Right(((), _)) => None,
    }
}
