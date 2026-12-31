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
    /// not is left out, and stops no spend: see [`Self::ops_unreadable_count`].
    pub async fn ops_list(&self) -> Result<Vec<OutgoingOperationDto>> {
        Ok(self.journal().list().await?.iter().map(Into::into).collect())
    }

    /// The oldest operation that blocks a new `kind` spend from `wallet`,
    /// if any.
    pub async fn ops_blocking(&self, wallet: ChainDto, kind: SpendKindDto) -> Result<Option<OutgoingOperationDto>> {
        Ok(self.journal().blocking(wallet.into(), kind.into()).await?.as_ref().map(Into::into))
    }

    /// How many journal records do not decode. Nobody can tell what such a
    /// record spent, but it stops no spend: the host tells the user and
    /// leads to support, where a copy of it waits
    /// (`mooze_core::store::quarantine`).
    pub async fn ops_unreadable_count(&self) -> Result<u32> {
        Ok(u32::try_from(self.journal().unreadable().await?.len()).unwrap_or(u32::MAX))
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
    fn a_swap_is_listed_with_its_quote_and_a_send_without_one() {
        let (app, plat) = open_test_app();
        unknown_send(&plat, "t1");
        let j = OperationJournal::new(plat.kv.clone(), plat.clock.clone());
        let summary =
            OperationSummary { destination: "SideSwap".into(), asset_id: None, amount_sat: 5_000, fee_sat: 141 };
        let swap = block_on(j.begin(OperationKind::AssetSwap, summary)).unwrap();
        block_on(j.attach(&swap.local_id, Some("8123".into()), None)).unwrap();

        let ops = block_on(app.ops_list()).unwrap();
        let quote_of = |kind| ops.iter().find(|o| o.kind == kind).unwrap().quote_id.as_deref();
        assert_eq!(quote_of(OperationKindDto::AssetSwap), Some("8123"));
        assert_eq!(quote_of(OperationKindDto::BtcSend), None);
    }

    #[test]
    fn an_unknown_send_blocks_sends_of_its_wallet_and_a_check_that_finds_it_frees_it() {
        let (app, plat) = open_test_app();
        let id = unknown_send(&plat, "t1");

        let blocking = block_on(app.ops_blocking(ChainDto::Bitcoin, SpendKindDto::Send)).unwrap().unwrap();
        assert_eq!(blocking.local_id, id);
        assert_eq!(blocking.state, OperationStateDto::Unknown);
        assert_eq!(blocking.blocks, [SpendKindDto::Send]);
        assert_eq!(blocking.wallet, ChainDto::Bitcoin);
        assert!(block_on(app.ops_blocking(ChainDto::Bitcoin, SpendKindDto::PegIn)).unwrap().is_none());
        assert!(block_on(app.ops_blocking(ChainDto::Liquid, SpendKindDto::Send)).unwrap().is_none());

        plat.http.on_json(HttpMethod::Get, &format!("{BLOCKSTREAM}/tx/t1/status"), 404, json!({}));
        plat.http.on_json(HttpMethod::Get, &format!("{MEMPOOL}/tx/t1/status"), 200, json!({"confirmed": false}));
        let moved = block_on(app.ops_check(ChainDto::Bitcoin)).unwrap();

        assert_eq!(moved.len(), 1);
        assert_eq!(moved[0].state, OperationStateDto::Succeeded);
        assert!(moved[0].blocks.is_empty());
        assert!(block_on(app.ops_blocking(ChainDto::Bitcoin, SpendKindDto::Send)).unwrap().is_none());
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

    // Nobody can tell what an unreadable record spent, but it stops no
    // spend: holding every spend for good would leave the funds stuck. The
    // host counts it, to tell the user. (A Liquid send syncs over the
    // network before it reads the journal, so only the Bitcoin one runs
    // here.)
    #[test]
    fn an_unreadable_record_blocks_no_send_and_is_counted() {
        let (app, plat) = open_test_app();
        block_on(app.bitcoin_connect(crate::testing::ABANDON.into())).unwrap();
        assert_eq!(block_on(app.ops_unreadable_count()).unwrap(), 0);
        let id = unknown_send(&plat, "t1");
        block_on(mooze_core::ports::KvStore::put(&plat.kv, "ops/0000000000001-broken", b"{\"kind\":".to_vec()))
            .unwrap();

        let ops = block_on(app.ops_list()).unwrap();
        assert_eq!(ops.iter().map(|o| o.local_id.as_str()).collect::<Vec<_>>(), [id.as_str()]);
        assert_eq!(block_on(app.ops_unreadable_count()).unwrap(), 1);
        let sends = block_on(app.ops_blocking(ChainDto::Bitcoin, SpendKindDto::Send)).unwrap();
        assert_eq!(sends.map(|o| o.local_id), Some(id));
        for (wallet, kind) in [(ChainDto::Bitcoin, SpendKindDto::PegIn), (ChainDto::Liquid, SpendKindDto::Send)] {
            assert!(block_on(app.ops_blocking(wallet, kind)).unwrap().is_none(), "{wallet:?} {kind:?}");
        }
        let request = SendRequestDto {
            destination: "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g".into(),
            amount_sat: 1_000,
            asset_id: None,
            fee_priority: FeePriorityDto::Medium,
            label: None,
            subtract_fee_from_amount: false,
            fee_rate_override_sat_per_vbyte: Some(2.0),
            drain: false,
        };
        // The journal no longer stops it: the empty wallet does.
        let err = block_on(app.bitcoin_prepare_send(request)).unwrap_err();
        assert_eq!(err.code, crate::ErrorCode::Service, "{err}");
        assert!(err.to_string().contains("Insufficient funds"), "{err}");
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
        assert_eq!(op.blocks, [SpendKindDto::Send]);
    }
}
