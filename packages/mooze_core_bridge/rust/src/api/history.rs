//! The user's lists read back from the backend. Thin wrapper over
//! `mooze_app`.

use super::core::{delegate, MoozeCore};
pub use super::types::*;
use crate::ports::on_runtime;

impl MoozeCore {
    /// Fills an empty device with the user's PIX deposits and cross-chain
    /// transfers from the backend: after a reinstall, or on a new device
    /// with the same seed.
    ///
    /// Call it once the wallet is open, and again at `retryAtMs` while
    /// `done` is false. A call too soon, on a device that had records, or
    /// after the list is complete asks nothing. A restored deposit has an
    /// empty PIX code. It throws only when the storage fails.
    pub async fn history_restore(&self, wallet_id: String) -> Result<HistoryRestoreDto, CoreError> {
        delegate!(self.history_restore(wallet_id))
    }
}

#[cfg(test)]
mod tests {
    use crate::api::core::tests::{open_core, with_memory_store};
    use crate::ports::runtime;

    #[test]
    fn a_device_with_a_deposit_asks_nothing() {
        let core = open_core("history");
        with_memory_store(&core);
        let snapshot = r#"{"version": 1, "deposits": [{"deposit_id": "p1",
            "asset_id": "02f22f8d9c76ab41661a2729e4752e2c5d1a263012141b86ea98af5472df5189", "amount_in_cents": 2500,
            "created_at_ms": 1700000000000, "status": "finished", "asset_amount": null, "blockchain_txid": null,
            "pix_key": "000201"}]}"#;
        runtime().block_on(core.import_flutter_snapshot(snapshot.into())).unwrap();
        let got = runtime().block_on(core.history_restore("w1".into())).unwrap();
        assert_eq!((got.done, got.deposits, got.transfers, got.retry_at_ms), (true, 0, 0, None));
    }
}
