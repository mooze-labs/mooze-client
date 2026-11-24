//! The stored state of the bitcoin wallet: BDK's `ChangeSet`, sealed.
//!
//! The state holds the public descriptors, so every past and future address
//! of the wallet, and its whole history. The key-value store is a plain
//! directory that device backups copy (iCloud on iOS). So the state is
//! sealed with AES-256-GCM-SIV under a key derived from the public
//! descriptors, as LWK seals the Liquid state. The descriptors come from the
//! mnemonic, which stays in the keychain of this device only: a backup alone
//! cannot open the state.
//!
//! Earlier releases kept the state as plain JSON under [`LEGACY_KEY`]. The
//! wallet moves it when it connects: it writes the sealed copy, reads it
//! back, then deletes the plain one. A crash between two steps leaves a
//! state that the next connect reads.

use bdk_wallet::bitcoin::hashes::{sha256, Hash, HashEngine};
use bdk_wallet::bitcoin::secp256k1::Secp256k1;
use bdk_wallet::descriptor::IntoWalletDescriptor;
use bdk_wallet::ChangeSet;
use lwk_common::{cipher_from_key_bytes, decrypt_with_nonce_prefix, encrypt_with_random_nonce};

use crate::domain::AppNetwork;
use crate::ports::KvStore;
use crate::wallet::descriptors::{bitcoin_network_kind, BitcoinDescriptors};
use crate::{Error, Result};

/// KV key of the sealed state.
pub const STATE_KEY: &str = "wallet/bitcoin/state";

/// KV key of the plain JSON state of earlier releases.
pub const LEGACY_KEY: &str = "wallet/bitcoin/changeset";

/// Separates the key of the state from any other use of the descriptors.
const KEY_TAG: &[u8] = b"mooze/bitcoin-wallet-state/v1";

/// The key that seals the state of one wallet.
#[derive(Clone)]
pub struct StateKey([u8; 32]);

impl std::fmt::Debug for StateKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("StateKey(<redacted>)")
    }
}

impl StateKey {
    /// The key of the wallet with `desc`: a hash of its public descriptors,
    /// so the same wallet always finds its state and another wallet never
    /// opens it.
    pub fn of(desc: &BitcoinDescriptors, network: AppNetwork) -> Result<Self> {
        let secp = Secp256k1::new();
        let mut engine = sha256::Hash::engine();
        engine.input(KEY_TAG);
        for descriptor in [desc.external.as_str(), desc.internal.as_str()] {
            let (public, _) = descriptor
                .into_wallet_descriptor(&secp, bitcoin_network_kind(network))
                .map_err(|e| Error::service(crate::domain::ChainId::Bitcoin, e))?;
            engine.input(public.to_string().as_bytes());
            engine.input(&[0]);
        }
        Ok(Self(sha256::Hash::from_engine(engine).to_byte_array()))
    }

    pub fn seal(&self, plain: &[u8]) -> Result<Vec<u8>> {
        encrypt_with_random_nonce(&mut cipher_from_key_bytes(self.0), plain)
            .map_err(|e| Error::storage(format!("bitcoin state seal: {e}")))
    }

    /// `None` when the bytes were not sealed with this key.
    pub fn open(&self, sealed: &[u8]) -> Option<Vec<u8>> {
        decrypt_with_nonce_prefix(&mut cipher_from_key_bytes(self.0), sealed).ok()
    }
}

/// What [`load`] found.
#[derive(Debug, Default)]
pub struct Stored {
    /// The state to load the wallet from.
    pub changeset: Option<ChangeSet>,
    /// A plain copy is still stored and must go.
    pub legacy: bool,
}

/// The state of the wallet of `key`: the sealed one, else the plain one of
/// an earlier release.
///
/// A sealed state that `key` does not open belongs to another wallet, as
/// after a new wallet is created or imported on the device. It reads as no
/// state: the wallet starts fresh, overwrites it, and the first full scan
/// rebuilds it. A plain state that is not JSON is a storage error.
pub async fn load<K: KvStore>(kv: &K, key: &StateKey) -> Result<Stored> {
    let legacy = kv.get(LEGACY_KEY).await?;
    if let Some(plain) = kv.get(STATE_KEY).await?.and_then(|sealed| key.open(&sealed)) {
        let changeset = serde_json::from_slice(&plain).map_err(Error::storage)?;
        return Ok(Stored { changeset: Some(changeset), legacy: legacy.is_some() });
    }
    match legacy {
        Some(plain) => {
            let changeset = serde_json::from_slice(&plain).map_err(Error::storage)?;
            Ok(Stored { changeset: Some(changeset), legacy: true })
        }
        None => Ok(Stored::default()),
    }
}

/// Seals `changeset` under [`STATE_KEY`].
pub async fn save<K: KvStore>(kv: &K, key: &StateKey, changeset: &ChangeSet) -> Result<()> {
    let plain = serde_json::to_vec(changeset).map_err(Error::storage)?;
    kv.put(STATE_KEY, key.seal(&plain)?).await
}

/// Seals `changeset`, checks that the stored copy opens to it, and only then
/// deletes the plain copy. Fails, keeping the plain copy, when the check
/// does not pass.
pub async fn retire_legacy<K: KvStore>(kv: &K, key: &StateKey, changeset: &ChangeSet) -> Result<()> {
    let plain = serde_json::to_vec(changeset).map_err(Error::storage)?;
    kv.put(STATE_KEY, key.seal(&plain)?).await?;
    let stored = kv.get(STATE_KEY).await?.and_then(|sealed| key.open(&sealed));
    if stored.as_deref() != Some(plain.as_slice()) {
        return Err(Error::storage("bitcoin state: the sealed copy does not read back"));
    }
    kv.delete(LEGACY_KEY).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{block_on, MemoryKv};
    use crate::wallet::descriptors::bitcoin_descriptors;

    const ABANDON: &str =
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";
    const ZOO: &str = "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong";

    fn key(phrase: &str, network: AppNetwork) -> StateKey {
        StateKey::of(&bitcoin_descriptors(phrase, network).unwrap(), network).unwrap()
    }

    #[test]
    fn only_the_key_of_the_same_wallet_opens_the_state() {
        let own = key(ABANDON, AppNetwork::Mainnet);
        let sealed = own.seal(b"state").unwrap();
        assert_eq!(key(ABANDON, AppNetwork::Mainnet).open(&sealed).as_deref(), Some(&b"state"[..]));
        assert_eq!(key(ZOO, AppNetwork::Mainnet).open(&sealed), None);
        assert_eq!(key(ABANDON, AppNetwork::Testnet).open(&sealed), None);
        // Damaged bytes do not open either.
        let mut damaged = sealed.clone();
        damaged[20] ^= 1;
        assert_eq!(own.open(&damaged), None);
        assert_eq!(format!("{own:?}"), "StateKey(<redacted>)");
    }

    #[test]
    fn the_sealed_state_of_another_wallet_reads_as_none() {
        let kv = MemoryKv::new();
        block_on(save(&kv, &key(ZOO, AppNetwork::Mainnet), &ChangeSet::default())).unwrap();
        let stored = block_on(load(&kv, &key(ABANDON, AppNetwork::Mainnet))).unwrap();
        assert!(stored.changeset.is_none());
        assert!(!stored.legacy);
    }

    #[test]
    fn a_sealed_state_wins_over_a_plain_copy_left_behind() {
        let kv = MemoryKv::new();
        let own = key(ABANDON, AppNetwork::Mainnet);
        block_on(save(&kv, &own, &ChangeSet::default())).unwrap();
        block_on(kv.put(LEGACY_KEY, b"{not json".to_vec())).unwrap();
        let stored = block_on(load(&kv, &own)).unwrap();
        assert_eq!(stored.changeset, Some(ChangeSet::default()));
        assert!(stored.legacy, "the plain copy must still go");
    }
}
