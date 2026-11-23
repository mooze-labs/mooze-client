//! The data of the wallet in the key-value store, and how to forget it.
//!
//! Deleting the wallet, or importing another mnemonic, deletes every key
//! under [`WALLET_DATA_PREFIXES`] and every key in [`WALLET_DATA_KEYS`].
//! What stays:
//!
//! - the outgoing operations whose outcome is not settled yet. If the same
//!   wallet comes back, its spends must stay gated until the reconciler
//!   knows whether the money left; it settles them from the backends;
//! - `migration/flutter_v1/completed_at_ms`: without it the next start
//!   would import the Flutter data again;
//! - the settings: node URLs, price source and currency, balance
//!   visibility, the session lock timeout and the merchant mode;
//! - `db/products/`: the merchant's catalog, not tied to a wallet;
//! - `cached_price_*`: public prices;
//! - `device_id`: the device's.

use super::json::{delete_prefix, get_json};
use super::notified::{META_PREFIX, NOTIFIED_PREFIX};
use super::operations::{OutgoingOperation, OPERATIONS_PREFIX};
use super::transactions::TX_PREFIX;
use crate::migration::PREFS_PREFIX;
use crate::ports::KvStore;
use crate::user::STORED_LEVEL_KEY;
use crate::wallet::lifecycle::{BITCOIN_NAMESPACE, LIQUID_NAMESPACE};
use crate::Result;

/// Key prefixes that hold data of the wallet.
pub const WALLET_DATA_PREFIXES: [&str; 12] = [
    // BDK state: descriptors, revealed addresses, history.
    BITCOIN_NAMESPACE,
    // LWK state.
    LIQUID_NAMESPACE,
    TX_PREFIX,
    NOTIFIED_PREFIX,
    META_PREFIX,
    // Outgoing operations, with their signed transactions. The unsettled
    // ones stay.
    OPERATIONS_PREFIX,
    // Pegs, under every wallet id.
    "peg/",
    // Swap audit rows and their sequence.
    "db/swaps/",
    "db/sync_metadata/",
    "db/app_logs/",
    // PIX deposits, favorite payers with their CPF, and the PIX flags.
    "pix/",
    // The preferences copied by the migration. Nothing reads them, and
    // they hold wallet data: the deposit CPF, the support id, pending
    // transactions.
    PREFS_PREFIX,
];

/// Single keys that hold data of the wallet, copied by the migration.
pub const WALLET_DATA_KEYS: [&str; 3] = [STORED_LEVEL_KEY, "pinAttempts", "lastAuthTime"];

/// Outcome of [`wipe_wallet_data`].
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct WalletDataWipe {
    /// Keys deleted.
    pub deleted: usize,
    /// Prefixes and keys that could not be deleted. Some of their keys
    /// may remain.
    pub failed: Vec<String>,
}

impl WalletDataWipe {
    /// True when nothing failed.
    pub fn is_complete(&self) -> bool {
        self.failed.is_empty()
    }
}

/// Deletes the data of the wallet.
///
/// A failed prefix does not stop the others, so one stuck key does not
/// keep the rest of the wallet. Running it again retries what failed.
pub async fn wipe_wallet_data<K: KvStore>(kv: &K) -> WalletDataWipe {
    let mut out = WalletDataWipe::default();
    for prefix in WALLET_DATA_PREFIXES {
        let deleted = if prefix == OPERATIONS_PREFIX {
            delete_settled_operations(kv).await
        } else {
            delete_prefix(kv, prefix).await
        };
        match deleted {
            Ok(n) => out.deleted += n,
            Err(_) => out.failed.push(prefix.to_owned()),
        }
    }
    for key in WALLET_DATA_KEYS {
        let present = match kv.get(key).await {
            Ok(value) => value.is_some(),
            Err(_) => {
                out.failed.push(key.to_owned());
                continue;
            }
        };
        match kv.delete(key).await {
            Ok(()) => out.deleted += usize::from(present),
            Err(_) => out.failed.push(key.to_owned()),
        }
    }
    out
}

/// Deletes the journal records the reconciler has nothing left to do
/// with. One it still has to settle stays, and so does one that does not
/// read: it may stand for money that left.
async fn delete_settled_operations<K: KvStore>(kv: &K) -> Result<usize> {
    let mut deleted = 0;
    for key in kv.list_keys(OPERATIONS_PREFIX).await? {
        let settled = matches!(
            get_json::<_, OutgoingOperation>(kv, &key).await,
            Ok(Some(op)) if !op.state.needs_reconcile()
        );
        if settled {
            kv.delete(&key).await?;
            deleted += 1;
        }
    }
    Ok(deleted)
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use std::future::{ready, Future};
    use std::sync::Arc;

    use futures::future::Either;
    use serde_json::json;

    use super::*;
    use crate::domain::ChainId;
    use crate::migration::{import_flutter_data, parse_snapshot, MIGRATION_DONE_KEY};
    use crate::ports::MaybeSend;
    use crate::prices::PriceSettingsRepository;
    use crate::store::operations::{OperationJournal, OperationKind, OperationSummary};
    use crate::store::records::AppLogRecord;
    use crate::store::{AppLogStore, NodeSettings};
    use crate::testing::{block_on, FixedClock, MemoryKv};
    use crate::wallet::bitcoin::CHANGESET_KEY;
    use crate::wallet::liquid::store::STORE_PREFIX;
    use crate::Result;

    const NOW: u64 = 1_759_686_400_000;

    /// The Flutter data of a wallet, as the app's exporter writes it.
    fn snapshot() -> serde_json::Value {
        json!({
            "version": 1,
            "transactions": [
                {"id": "aa", "chain": "liquid", "direction": "incoming", "status": "confirmed",
                 "amount_sat": 5000, "fee_sat": 0, "timestamp_ms": 1_700_000_000_000u64, "confirmations": 3,
                 "asset_id": "6f0279e9ed041c3d710a9f57d0c02928416460c4b722ae3457a11eec381c526d",
                 "label": "rent", "source": "lwk"}
            ],
            "notified_tx_ids": [{"chain": "liquid", "tx_id": "aa", "notified_at_ms": 1}],
            "notification_meta": {"baseline_completed": "1", "wallet_imported_at_ms": "1690000000000"},
            "swaps": [
                {"id": 7, "send_asset": "LBTC", "receive_asset": "USDT", "send_amount": 1000, "receive_amount": 650,
                 "created_at_ms": 1_700_000_000_000u64, "provider": "sideswap", "status": "completed",
                 "direction": "asset_swap", "tx_id": "cc", "metadata": null, "wallet_id": "w1"}
            ],
            "pegs": [
                {"order_id": "ord1", "peg_in": true, "sideswap_address": "bc1qdeposit", "payout_address": "lq1payout",
                 "amount": 100000, "created_at_ms": 1_700_000_000_000u64, "wallet_id": "w1", "status": "pending",
                 "provider": "sideswap", "funding_tx_id": "ff", "payout_tx_id": null, "error_message": null,
                 "updated_at_ms": 1_700_000_050_000u64, "metadata": null}
            ],
            "deposits": [
                {"deposit_id": "dep1", "asset_id": "02f22f8d9c76ab41661a2729e4752e2c5d1a263012141b86ea98af5472df5189",
                 "amount_in_cents": 2500, "created_at_ms": 1_700_000_000_000u64, "status": "finished",
                 "asset_amount": 2500000000i64, "blockchain_txid": "dd", "pix_key": "000201..."}
            ],
            "products": [{"id": 3, "name": "Café", "price": 7.5, "created_at_ms": 1_700_000_000_000u64}],
            "sync_metadata": [
                {"datasource": "lwk", "last_sync_time_ms": 1_700_000_000_000u64, "transaction_count": 42,
                 "sync_status": "ok"}
            ],
            "favorite_payers": [{"id": 4, "label": "Ana", "cpf": "12345678901", "created_at_ms": 1_700_000_000_000u64}],
            "preferences": {
                "hasSeenPixTutorial": true,
                "merchant_mode_active": true,
                "merchant_mode_origin": "settings",
                "storeMode": false,
                "device_id": "dev-123",
                "user_verification_level": 2,
                "sessionLockTimeout": "300",
                "pinAttempts": "1",
                "lastAuthTime": "1700000000000",
                "bitcoin_node_url": "ssl://my.node:50002",
                "pix_deposit_tax_id": "12345678901",
                "user_support_id": "u-42",
                "pending_transactions": "[]",
                "appThemeMode": "dark",
                "cached_price_btc": "{}"
            }
        })
    }

    /// A store with the data of one wallet, written through the stores
    /// that write it in the app, and some settings. Also returns the keys
    /// of the journal records still to settle: one unknown, one unreadable.
    fn wallet_kv() -> (MemoryKv, Vec<String>) {
        let kv = MemoryKv::new();
        let clock = Arc::new(FixedClock::new(NOW));
        let snapshot = parse_snapshot(&serde_json::to_vec(&snapshot()).unwrap()).unwrap();
        let unsettled = block_on(async {
            import_flutter_data(&kv, &clock, &snapshot).await.unwrap();
            kv.put(CHANGESET_KEY, b"{}".to_vec()).await.unwrap();
            kv.put(&format!("{STORE_PREFIX}0"), vec![1]).await.unwrap();
            let journal = OperationJournal::new(kv.clone(), clock.clone());
            let summary =
                OperationSummary { destination: "bc1qdest".into(), asset_id: None, amount_sat: 10_000, fee_sat: 150 };
            let failed = journal.begin(OperationKind::BtcSend, summary.clone()).await.unwrap();
            journal.record_failed_before_submit(&failed.local_id, "fee above the bound").await.unwrap();
            let unknown = journal.begin(OperationKind::LiquidSend, summary).await.unwrap();
            journal.record_signed(&unknown.local_id, "txid", vec!["in:0".into()], "00".into()).await.unwrap();
            journal.record_unknown(&unknown.local_id, "timeout").await.unwrap();
            journal.record_sync(ChainId::Liquid).await.unwrap();
            kv.put("ops/unreadable", b"not json".to_vec()).await.unwrap();
            let log = AppLogRecord {
                id: 0,
                timestamp_ms: NOW,
                level: "warning".into(),
                tag: "Send".into(),
                message: "sent".into(),
                error: None,
                stack_trace: None,
            };
            AppLogStore::new(kv.clone()).insert(log).await.unwrap();
            PriceSettingsRepository::new(kv.clone()).set_balance_visibility(false).await.unwrap();
            NodeSettings::new(kv.clone()).set_node_url(ChainId::Liquid, "ssl://liquid.node:50002").await.unwrap();
            kv.put("cached_price_btc_usd", b"{}".to_vec()).await.unwrap();
            let mut unsettled = vec![format!("{OPERATIONS_PREFIX}{}", unknown.local_id), "ops/unreadable".to_owned()];
            unsettled.sort();
            unsettled
        });
        (kv, unsettled)
    }

    fn keys(kv: &MemoryKv) -> Vec<String> {
        block_on(kv.list_keys("")).unwrap()
    }

    #[test]
    fn a_wipe_leaves_no_wallet_data_and_keeps_the_settings() {
        let (kv, unsettled) = wallet_kv();
        let before = keys(&kv);
        for prefix in WALLET_DATA_PREFIXES {
            assert!(before.iter().any(|k| k.starts_with(prefix)), "the fixture writes nothing under {prefix}");
        }

        let wipe = block_on(wipe_wallet_data(&kv));

        assert!(wipe.is_complete(), "{wipe:?}");
        let after = keys(&kv);
        assert_eq!(wipe.deleted, before.len() - after.len());
        let mut kept: Vec<String> = [
            "balance_visibility",
            "bitcoin_node_url",
            "cached_price_btc_usd",
            "db/products/row/00000000000000000003",
            "db/products/seq",
            "device_id",
            "liquid_node_url",
            "merchant_mode_active",
            "merchant_mode_origin",
            MIGRATION_DONE_KEY,
            "sessionLockTimeout",
            "storeMode",
        ]
        .map(String::from)
        .into();
        kept.extend(unsettled);
        kept.sort();
        assert_eq!(after, kept);
    }

    #[test]
    fn the_operations_still_to_settle_stay() {
        let (kv, unsettled) = wallet_kv();
        assert_eq!(block_on(kv.list_keys(OPERATIONS_PREFIX)).unwrap().len(), 3);

        block_on(wipe_wallet_data(&kv));

        assert_eq!(block_on(kv.list_keys(OPERATIONS_PREFIX)).unwrap(), unsettled);
    }

    #[test]
    fn a_second_wipe_finds_nothing() {
        let (kv, _) = wallet_kv();
        block_on(wipe_wallet_data(&kv));
        let again = block_on(wipe_wallet_data(&kv));
        assert_eq!(again, WalletDataWipe::default());
    }

    /// A store whose deletes fail under one prefix.
    #[derive(Clone)]
    struct StuckKv {
        kv: MemoryKv,
        stuck: &'static str,
    }

    impl KvStore for StuckKv {
        fn get(&self, key: &str) -> impl Future<Output = Result<Option<Vec<u8>>>> + MaybeSend {
            self.kv.get(key)
        }

        fn put(&self, key: &str, value: Vec<u8>) -> impl Future<Output = Result<()>> + MaybeSend {
            self.kv.put(key, value)
        }

        fn delete(&self, key: &str) -> impl Future<Output = Result<()>> + MaybeSend {
            if key.starts_with(self.stuck) {
                Either::Left(ready(Err(crate::Error::storage("disk refused"))))
            } else {
                Either::Right(self.kv.delete(key))
            }
        }

        fn list_keys(&self, prefix: &str) -> impl Future<Output = Result<Vec<String>>> + MaybeSend {
            self.kv.list_keys(prefix)
        }
    }

    #[test]
    fn a_failed_prefix_is_reported_and_the_others_are_still_deleted() {
        for stuck in [OPERATIONS_PREFIX, "pix/", STORED_LEVEL_KEY] {
            let (kv, unsettled) = wallet_kv();
            let wipe = block_on(wipe_wallet_data(&StuckKv { kv: kv.clone(), stuck }));

            assert_eq!(wipe.failed, [stuck], "{stuck}");
            let left: Vec<String> = keys(&kv)
                .into_iter()
                .filter(|k| (WALLET_DATA_KEYS.contains(&k.as_str()) || is_wallet_data(k)) && !unsettled.contains(k))
                .collect();
            assert!(!left.is_empty() && left.iter().all(|k| k.starts_with(stuck)), "{stuck}: {left:?}");
        }
    }

    fn is_wallet_data(key: &str) -> bool {
        WALLET_DATA_PREFIXES.iter().any(|p| key.starts_with(p))
    }
}
