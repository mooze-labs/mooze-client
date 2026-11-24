use std::fmt;

use super::AppNetwork;
use crate::secret::{implements, SecretString};

/// Mnemonic plus network. The mnemonic is zeroed on drop, `Debug` never
/// prints it, and the credentials do not serialize, so they cannot reach a
/// store, a log or a host by accident.
#[derive(Clone, PartialEq, Eq)]
pub struct WalletCredentials {
    pub mnemonic: SecretString,
    pub network: AppNetwork,
}

// Build-time check that the credentials never serialize.
const _: () = assert!(!implements!(WalletCredentials: serde::Serialize));

impl WalletCredentials {
    /// Credentials with an empty mnemonic.
    pub fn absent(network: AppNetwork) -> Self {
        Self { mnemonic: SecretString::default(), network }
    }

    /// True if no mnemonic is set.
    pub fn is_absent(&self) -> bool {
        self.mnemonic.is_empty()
    }
}

impl fmt::Debug for WalletCredentials {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("WalletCredentials").field("network", &self.network).field("mnemonic", &"<redacted>").finish()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn debug_redacts() {
        let c = WalletCredentials { mnemonic: "secret words".into(), network: AppNetwork::Mainnet };
        assert!(!format!("{c:?}").contains("secret"));
    }

    #[test]
    fn credentials_do_not_serialize() {
        assert!(!implements!(WalletCredentials: serde::Serialize));
        assert!(!implements!(WalletCredentials: serde::de::DeserializeOwned));
        // The probe sees a type that does.
        assert!(implements!(AppNetwork: serde::Serialize));
    }
}
