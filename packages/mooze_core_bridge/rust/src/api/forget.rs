//! Forgetting a deleted wallet. Thin wrapper over `mooze_app`.

use super::core::{delegate, MoozeCore};
pub use super::types::*;
use crate::ports::on_runtime;

impl MoozeCore {
    /// Forgets the deleted wallet: drops both wallets, stops the PIX polls
    /// and the peg tracking, and deletes the wallet's data from the
    /// key-value store (transactions, the settled operations, pegs, swaps,
    /// PIX records, the BDK and LWK state). Settings, the merchant catalog,
    /// the migration marker and the operations still to settle stay: if
    /// the wallet is imported again, its spends stay gated until their
    /// outcome is known. Returns the count of keys deleted.
    ///
    /// Call it after the mnemonic is deleted: while one is stored it
    /// throws `CoreErrorKind.invalidState`. It tries every namespace, then
    /// throws `CoreErrorKind.storage` if one failed. Safe to call again.
    pub async fn wallet_forget(&self) -> Result<u32, CoreError> {
        delegate!(self.wallet_forget())
    }
}

#[cfg(test)]
mod tests {
    use std::path::Path;

    use crate::api::core::tests::{open_core, with_memory_store, ABANDON};
    use crate::ports::runtime;

    use super::*;

    /// The files of the key-value store, which hold one key each.
    fn kv_files(core_dir: &Path) -> usize {
        std::fs::read_dir(core_dir.join("core_kv")).map(|d| d.count()).unwrap_or(0)
    }

    #[test]
    fn forgets_the_wallet_state_on_disk_once_the_mnemonic_is_gone() {
        let core = open_core("forget");
        let map = with_memory_store(&core);
        map.lock().unwrap().insert("mnemonic_mainWallet".into(), ABANDON.into());
        runtime().block_on(core.bitcoin_connect(ABANDON.into())).unwrap();
        let dir = std::env::temp_dir().join(format!("mooze-ffi-core-forget-{}", std::process::id()));
        let before = kv_files(&dir);
        assert!(before > 0);

        let err = runtime().block_on(core.wallet_forget()).unwrap_err();
        assert_eq!(err.kind, CoreErrorKind::InvalidState);
        assert_eq!(kv_files(&dir), before);

        map.lock().unwrap().remove("mnemonic_mainWallet");
        let deleted = runtime().block_on(core.wallet_forget()).unwrap();
        assert!(deleted > 0);
        assert_eq!(kv_files(&dir), before - deleted as usize);
        let err = runtime().block_on(core.bitcoin_balance()).unwrap_err();
        assert_eq!(err.kind, CoreErrorKind::InvalidState);
    }

    #[cfg(unix)]
    #[test]
    fn a_key_the_disk_keeps_is_reported_and_a_retry_deletes_it() {
        use std::os::unix::fs::PermissionsExt;

        let core = open_core("forget-stuck");
        with_memory_store(&core);
        runtime().block_on(core.bitcoin_connect(ABANDON.into())).unwrap();
        let kv =
            std::env::temp_dir().join(format!("mooze-ffi-core-forget-stuck-{}", std::process::id())).join("core_kv");
        let set_mode = |mode| std::fs::set_permissions(&kv, std::fs::Permissions::from_mode(mode)).unwrap();

        // No file can leave a read-only directory.
        set_mode(0o555);
        let err = runtime().block_on(core.wallet_forget());
        set_mode(0o755);
        let err = err.unwrap_err();
        assert_eq!(err.kind, CoreErrorKind::Storage);
        assert!(err.message.contains("wallet/bitcoin/"), "{}", err.message);

        assert!(runtime().block_on(core.wallet_forget()).unwrap() > 0);
    }
}
