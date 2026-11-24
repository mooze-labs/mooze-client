//! The journal of outgoing operations and its reconciler.
//!
//! The wallet, swap and peg paths write the journal as they sign and
//! broadcast. The hosts read it, gate new spends on it, and ask for a
//! check, which runs the reconciler against two public Esplora backends
//! of the chain plus the wallet's own history.

use std::collections::BTreeSet;

use mooze_core::domain::ChainId;
use mooze_core::store::operations::OperationJournal;
use mooze_core::sync::reconcile::{EsploraProbe, ReconcilePolicy, Reconciler};
use mooze_core::wallet::endpoints::default_esplora_urls;

use super::App;
use crate::dto::*;
use crate::{AppError, Platform, Result};

impl<P: Platform> App<P> {
    fn journal(&self) -> OperationJournal<P::Kv, P::Clock> {
        OperationJournal::new(self.inner.platform.kv(), self.inner.platform.clock())
    }

    fn reconciler(&self) -> Reconciler<P::Kv, P::Clock> {
        Reconciler::new(self.inner.platform.kv(), self.inner.platform.clock(), ReconcilePolicy::default())
    }

    /// Every journal record that decodes, oldest first. A record that does
    /// not is left out here but keeps every spend blocked (see
    /// `OperationJournal::list`).
    pub async fn ops_list(&self) -> Result<Vec<OutgoingOperationDto>> {
        Ok(self.journal().readable().await?.iter().map(Into::into).collect())
    }

    /// The oldest operation that blocks new spends from `wallet`, if any.
    /// Fails while the journal holds a record that does not decode.
    pub async fn ops_blocking(&self, wallet: ChainDto) -> Result<Option<OutgoingOperationDto>> {
        Ok(self.journal().blocking(wallet.into()).await?.as_ref().map(Into::into))
    }

    /// Records a successful sync of `wallet`; it counts toward proving that
    /// an unknown broadcast never reached the network.
    pub async fn ops_record_sync(&self, wallet: ChainDto) -> Result<()> {
        Ok(self.journal().record_sync(wallet.into()).await?)
    }

    /// At start: records left signed or submitting by a killed app become
    /// unknown. Returns them.
    pub async fn ops_recover_interrupted(&self) -> Result<Vec<OutgoingOperationDto>> {
        Ok(self.journal().recover_interrupted().await?.iter().map(Into::into).collect())
    }

    /// Settles the open operations of `wallet` that the evidence proves.
    /// Returns the records that moved.
    pub async fn ops_check(&self, wallet: ChainDto) -> Result<Vec<OutgoingOperationDto>> {
        let chain: ChainId = wallet.into();
        let probes = self.probes(chain)?;
        let history = self.wallet_txids(chain).await;
        let moved = self.reconciler().reconcile(chain, &probes, &history).await?;
        Ok(moved.iter().map(Into::into).collect())
    }

    /// Sends the identical signed transaction of an unknown operation
    /// again, through the first Esplora backend of its wallet.
    pub async fn ops_rebroadcast(&self, local_id: String) -> Result<OutgoingOperationDto> {
        let op = self
            .journal()
            .get(&local_id)
            .await?
            .ok_or_else(|| AppError::invalid_state(format!("no operation {local_id}")))?;
        let probes = self.probes(op.kind.wallet())?;
        let first = probes.first().ok_or_else(|| AppError::invalid_state("no backend to broadcast through"))?;
        Ok((&self.reconciler().rebroadcast(&local_id, first).await?).into())
    }

    fn probes(&self, chain: ChainId) -> Result<Vec<EsploraProbe<P::Http>>> {
        let urls = default_esplora_urls(chain, self.inner.network);
        if urls.is_empty() {
            return Err(AppError::invalid_state(format!("no Esplora backend for {chain:?}")));
        }
        Ok(urls.into_iter().map(|url| EsploraProbe::new(self.inner.platform.http(), url)).collect())
    }

    /// The txids the wallet knows, or none when it is not connected. A
    /// replaced transaction is listed too, but it proves no send: another
    /// transaction spent its coins.
    async fn wallet_txids(&self, chain: ChainId) -> BTreeSet<String> {
        let listed = match chain {
            ChainId::Bitcoin => self.bitcoin_transactions().await,
            ChainId::Liquid => self.liquid_transactions().await,
            _ => Ok(Vec::new()),
        };
        let live = |t: &TransactionDto| t.status != StatusDto::Replaced;
        listed.map(|txs| txs.into_iter().filter(live).map(|t| t.id).collect()).unwrap_or_default()
    }
}

#[cfg(test)]
mod tests {
    use mooze_core::ports::HttpMethod;
    use mooze_core::store::operations::{OperationJournal, OperationKind, OperationSummary};
    use mooze_core::testing::block_on;
    use serde_json::json;

    use crate::dto::*;
    use crate::testing::{open_test_app, TestPlatform};

    const BLOCKSTREAM: &str = "https://blockstream.info/api";
    const MEMPOOL: &str = "https://mempool.space/api";

    /// A BTC send whose broadcast of `txid` timed out.
    fn unknown_send(plat: &TestPlatform, txid: &str) -> String {
        let j = OperationJournal::new(plat.kv.clone(), plat.clock.clone());
        block_on(async {
            let op = j
                .begin(
                    OperationKind::BtcSend,
                    OperationSummary { destination: "bc1q".into(), asset_id: None, amount_sat: 5_000, fee_sat: 141 },
                )
                .await
                .unwrap();
            j.record_signed(&op.local_id, txid, vec!["prev:0".into()], "02ff".into()).await.unwrap();
            j.record_submitting(&op.local_id).await.unwrap();
            j.record_unknown(&op.local_id, "timeout").await.unwrap();
            op.local_id
        })
    }

    #[test]
    fn an_unknown_send_blocks_its_wallet_and_a_check_that_finds_it_frees_it() {
        let (app, plat) = open_test_app();
        let id = unknown_send(&plat, "t1");

        let blocking = block_on(app.ops_blocking(ChainDto::Bitcoin)).unwrap().unwrap();
        assert_eq!(blocking.local_id, id);
        assert_eq!(blocking.state, OperationStateDto::Unknown);
        assert!(blocking.blocks_wallet);
        assert_eq!(blocking.wallet, ChainDto::Bitcoin);
        assert!(block_on(app.ops_blocking(ChainDto::Liquid)).unwrap().is_none());

        plat.http.on_json(HttpMethod::Get, &format!("{BLOCKSTREAM}/tx/t1/status"), 404, json!({}));
        plat.http.on_json(HttpMethod::Get, &format!("{MEMPOOL}/tx/t1/status"), 200, json!({"confirmed": false}));
        let moved = block_on(app.ops_check(ChainDto::Bitcoin)).unwrap();

        assert_eq!(moved.len(), 1);
        assert_eq!(moved[0].state, OperationStateDto::Succeeded);
        assert!(block_on(app.ops_blocking(ChainDto::Bitcoin)).unwrap().is_none());
    }

    fn bitcoin_row(id: &str, status: StatusDto) -> TransactionDto {
        TransactionDto {
            id: id.into(),
            chain: ChainDto::Bitcoin,
            direction: DirectionDto::Outgoing,
            status,
            amount_sat: 5_000,
            fee_sat: 141,
            timestamp_ms: 1,
            confirmations: 0,
            asset_id: None,
            address: None,
            label: None,
            from_asset_id: None,
            to_asset_id: None,
            sent_amount_sat: None,
            received_amount_sat: None,
            source: None,
            swap_lockup_tx_id: None,
            swap_claim_tx_id: None,
        }
    }

    // The history lists a send that another transaction replaced, but that
    // row proves no send: only a live row, or a backend, does.
    #[test]
    fn a_replaced_row_in_the_history_is_no_proof_of_a_send() {
        let (app, plat) = open_test_app();
        block_on(app.bitcoin_connect(crate::testing::ABANDON.into())).unwrap();
        let replaced = unknown_send(&plat, "t1");
        let live = unknown_send(&plat, "t2");
        block_on(app.bitcoin_register_external_broadcast(bitcoin_row("t1", StatusDto::Replaced))).unwrap();
        block_on(app.bitcoin_register_external_broadcast(bitcoin_row("t2", StatusDto::Pending))).unwrap();
        for txid in ["t1", "t2"] {
            for base in [BLOCKSTREAM, MEMPOOL] {
                plat.http.on_json(HttpMethod::Get, &format!("{base}/tx/{txid}/status"), 404, json!({}));
            }
        }

        let moved = block_on(app.ops_check(ChainDto::Bitcoin)).unwrap();

        assert_eq!(moved.iter().map(|o| o.local_id.as_str()).collect::<Vec<_>>(), [live.as_str()]);
        let ops = block_on(app.ops_list()).unwrap();
        let state = |id: &str| ops.iter().find(|o| o.local_id == id).unwrap().state;
        assert_eq!((state(&replaced), state(&live)), (OperationStateDto::Unknown, OperationStateDto::Succeeded));
    }

    #[test]
    fn a_rebroadcast_sends_the_same_transaction_through_the_first_backend() {
        let (app, plat) = open_test_app();
        let id = unknown_send(&plat, "t1");
        plat.http.on_raw(HttpMethod::Post, &format!("{BLOCKSTREAM}/tx"), 400, "Transaction already in block chain");

        let after = block_on(app.ops_rebroadcast(id)).unwrap();

        assert_eq!(after.state, OperationStateDto::Succeeded);
        assert_eq!(plat.http.last_request().unwrap().body.as_deref(), Some(&b"02ff"[..]));
    }

    // Nobody can tell what an unreadable record spent: the list shows the
    // others, and no send of either wallet can be prepared.
    #[test]
    fn an_unreadable_record_blocks_every_send_but_hides_no_other_record() {
        let (app, plat) = open_test_app();
        block_on(app.bitcoin_connect(crate::testing::ABANDON.into())).unwrap();
        block_on(app.liquid_connect(crate::testing::ABANDON.into())).unwrap();
        let id = unknown_send(&plat, "t1");
        block_on(mooze_core::ports::KvStore::put(&plat.kv, "ops/0000000000001-broken", b"{\"kind\":".to_vec()))
            .unwrap();

        let ops = block_on(app.ops_list()).unwrap();
        assert_eq!(ops.iter().map(|o| o.local_id.as_str()).collect::<Vec<_>>(), [id.as_str()]);
        for wallet in [ChainDto::Bitcoin, ChainDto::Liquid] {
            assert_eq!(block_on(app.ops_blocking(wallet)).unwrap_err().code, crate::ErrorCode::Storage);
        }
        let liquid_dest =
            block_on(app.liquid_derived_addresses(KeychainDto::External, 1, 1)).unwrap()[0].address.clone();
        let request = |destination: &str, rate: Option<f64>| SendRequestDto {
            destination: destination.to_owned(),
            amount_sat: 1_000,
            asset_id: None,
            fee_priority: FeePriorityDto::Medium,
            label: None,
            subtract_fee_from_amount: false,
            fee_rate_override_sat_per_vbyte: rate,
            drain: false,
        };
        let btc_dest = "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g";
        let btc = block_on(app.bitcoin_prepare_send(request(btc_dest, Some(2.0)))).unwrap_err();
        let liquid = block_on(app.liquid_prepare_send(request(&liquid_dest, None))).unwrap_err();
        for err in [btc, liquid] {
            assert_eq!(err.code, crate::ErrorCode::Storage, "{err}");
            assert!(err.to_string().contains("quarantine/ops/0000000000001-broken"), "{err}");
        }
    }

    #[test]
    fn opening_the_app_turns_interrupted_records_unknown() {
        let (plat, _exec) = TestPlatform::new();
        let j = OperationJournal::new(plat.kv.clone(), plat.clock.clone());
        let id = block_on(async {
            let op = j
                .begin(
                    OperationKind::LiquidSend,
                    OperationSummary { destination: "lq1".into(), asset_id: None, amount_sat: 1, fee_sat: 1 },
                )
                .await
                .unwrap();
            j.record_signed(&op.local_id, "t", vec!["p:0".into()], "00".into()).await.unwrap();
            op.local_id
        });

        let app = block_on(crate::App::open(crate::testing::test_config(), plat.clone())).unwrap();

        let ops = block_on(app.ops_list()).unwrap();
        let op = ops.iter().find(|o| o.local_id == id).unwrap();
        assert_eq!(op.state, OperationStateDto::Unknown);
        assert!(op.blocks_wallet);
    }
}
