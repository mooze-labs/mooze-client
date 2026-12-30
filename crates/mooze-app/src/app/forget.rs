//! Forgetting a deleted wallet.

use mooze_core::pix::FavoritePayerStore;
use mooze_core::ports::KvStore;
use mooze_core::sideshift::clear_order_refs;
use mooze_core::store::{wipe_wallet_data, MNEMONIC_KEY};

use super::App;
use crate::{AppError, ErrorCode, Platform, Result};

impl<P: Platform> App<P> {
    /// Forgets the deleted wallet: drops both wallets, stops the PIX polls,
    /// the peg tracking, the cross-chain tracking and the restore of the
    /// history, drops the session manager, and deletes the wallet's data
    /// from the key-value store, its whole journal of outgoing operations
    /// included (see `mooze_core::store::wallet_data`),
    /// and the favorite payers and the SideShift order references from the
    /// secure store. Returns the count of keys deleted from the key-value
    /// store.
    ///
    /// Refuses while the secure store holds a mnemonic: the wallet could
    /// still spend, and its journal of outgoing operations must stay.
    /// Tries every namespace, then fails with `Storage` naming the ones it
    /// could not delete. Safe to run again.
    pub async fn wallet_forget(&self) -> Result<u32> {
        if self.inner.platform.secure().get(MNEMONIC_KEY).await?.is_some() {
            return Err(AppError::invalid_state("the wallet mnemonic is still stored"));
        }
        // An open wallet would write its state back after the wipe, and a
        // tracked peg, transfer or PIX poll would write its record back.
        self.bitcoin_disconnect().await?;
        self.liquid_disconnect().await?;
        self.pix_cancel_polls().await?;
        {
            let mut pegs = self.inner.sideswap.pegs.lock().await;
            let tracked: Vec<String> = pegs.current().iter().map(|p| p.order_id.clone()).collect();
            for order_id in tracked {
                pegs.untrack(&order_id);
            }
        }
        self.inner.sideshift.tracker.lock().await.clear();
        // A restore that runs would write the old wallet's records back.
        let _no_restore = self.inner.history.hold().await;
        self.inner.reset_auth().await;

        let wipe = wipe_wallet_data(&self.inner.platform.kv()).await;
        let mut failed = wipe.failed.clone();
        // The documents of the favorite payers are kept with the secrets.
        if FavoritePayerStore::new(self.inner.platform.secure()).clear_all().await.is_err() {
            failed.push("secure favorite payers".to_owned());
        }
        if clear_order_refs(&self.inner.platform.secure()).await.is_err() {
            failed.push("secure order references".to_owned());
        }
        if !failed.is_empty() {
            return Err(AppError::new(ErrorCode::Storage, format!("could not delete {}", failed.join(", "))));
        }
        Ok(u32::try_from(wipe.deleted).unwrap_or(u32::MAX))
    }
}

#[cfg(test)]
mod tests {
    use mooze_core::domain::DEPIX_ASSET_ID;
    use mooze_core::migration::MIGRATION_DONE_KEY;
    use mooze_core::ports::{HttpMethod, KvStore};
    use mooze_core::store::operations::{OperationJournal, OperationKind, OperationSummary};
    use mooze_core::store::wallet_data::WALLET_DATA_PREFIXES;
    use mooze_core::testing::block_on;
    use mooze_core::wallet::bitcoin::STATE_KEY;
    use serde_json::json;

    use crate::dto::{ChainDto, SpendKindDto};
    use crate::testing::{open_test_app, TestPlatform, ABANDON, JWT_1};
    use crate::ErrorCode;

    /// A wallet with its two chains open, a pending peg tracked and a PIX
    /// deposit polled.
    fn wallet_in_use() -> (crate::App<TestPlatform>, TestPlatform) {
        let (app, plat) = open_test_app();
        plat.secure_insert(super::MNEMONIC_KEY, ABANDON);
        plat.secure_insert("jwt", JWT_1);
        plat.secure_insert("refresh_token", "rt");
        let snapshot = json!({
            "version": 1,
            "pegs": [
                {"order_id": "ord1", "peg_in": true, "sideswap_address": "bc1qdeposit", "payout_address": "lq1payout",
                 "amount": 100000, "created_at_ms": 1_799_999_000_000u64, "wallet_id": "w1", "status": "pending",
                 "provider": "sideswap", "funding_tx_id": "ff", "payout_tx_id": null, "error_message": null,
                 "updated_at_ms": null, "metadata": null}
            ]
        });
        block_on(app.import_flutter_snapshot(snapshot.to_string())).unwrap();
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        assert_eq!(block_on(app.peg_restore("w1".into())).unwrap().len(), 1);
        let base = mooze_core::api::DEFAULT_BASE_URL;
        plat.http.on_json(
            HttpMethod::Post,
            &format!("{base}/v2/transactions"),
            200,
            json!({"data": {"transaction_id": "dep-1", "qr_copy_paste": "qr-copy", "qr_image_url": "https://img"}}),
        );
        block_on(app.pix_create_deposit(1000, DEPIX_ASSET_ID.into(), None, None)).unwrap();
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 1);
        (app, plat)
    }

    fn keys(plat: &TestPlatform) -> Vec<String> {
        block_on(plat.kv.list_keys("")).unwrap()
    }

    #[test]
    fn refuses_while_the_mnemonic_is_stored() {
        let (app, plat) = wallet_in_use();
        let before = keys(&plat);

        let err = block_on(app.wallet_forget()).unwrap_err();

        assert_eq!(err.code, ErrorCode::InvalidState);
        assert_eq!(keys(&plat), before);
        assert!(block_on(app.bitcoin_balance()).is_ok());
        assert_eq!(block_on(app.peg_tracked()).unwrap().len(), 1);
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 1);
    }

    #[test]
    fn forgets_the_wallet_once_its_mnemonic_is_gone() {
        let (app, plat) = wallet_in_use();
        block_on(app.favorite_payer_save(None, "Ana".into(), "52998224725".into())).unwrap();
        assert!(keys(&plat).iter().any(|k| k == STATE_KEY));
        block_on(app.secure_delete(super::MNEMONIC_KEY.into())).unwrap();

        let deleted = block_on(app.wallet_forget()).unwrap();

        assert!(deleted > 0);
        let left = keys(&plat);
        for prefix in WALLET_DATA_PREFIXES {
            assert!(!left.iter().any(|k| k.starts_with(prefix)), "{prefix}: {left:?}");
        }
        // Without it the next start would import the Flutter data again.
        assert!(left.iter().any(|k| k == MIGRATION_DONE_KEY));
        assert_eq!(block_on(app.bitcoin_balance()).unwrap_err().code, ErrorCode::InvalidState);
        assert_eq!(block_on(app.liquid_balance()).unwrap_err().code, ErrorCode::InvalidState);
        assert!(block_on(app.peg_tracked()).unwrap().is_empty());
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 0);
        // The documents of the payers go too.
        assert!(block_on(plat.secure.list_keys("pix/favorite_payer/")).unwrap().is_empty());

        // Nothing is left to forget.
        assert_eq!(block_on(app.wallet_forget()).unwrap(), 0);
    }

    #[test]
    fn the_wallet_imported_again_is_not_gated_by_its_old_send() {
        let (app, plat) = open_test_app();
        let journal = OperationJournal::new(plat.kv.clone(), plat.clock.clone());
        block_on(async {
            let summary =
                OperationSummary { destination: "bc1qdest".into(), asset_id: None, amount_sat: 10_000, fee_sat: 150 };
            let send = journal.begin(OperationKind::BtcSend, summary).await.unwrap();
            let input = format!("{}:0", "ab".repeat(32));
            journal.record_signed(&send.local_id, "txid", vec![input], "00".into()).await.unwrap();
            journal.record_unknown(&send.local_id, "timeout").await.unwrap();
        });
        assert!(block_on(app.ops_blocking(ChainDto::Bitcoin, SpendKindDto::Send)).unwrap().is_some());

        block_on(app.wallet_forget()).unwrap();

        // The same mnemonic, imported again.
        plat.secure_insert(super::MNEMONIC_KEY, ABANDON);
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        assert!(block_on(app.ops_blocking(ChainDto::Bitcoin, SpendKindDto::Send)).unwrap().is_none());
        assert!(block_on(app.ops_list()).unwrap().is_empty());
    }
}
