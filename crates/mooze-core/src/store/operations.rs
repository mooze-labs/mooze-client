//! Write-ahead journal of outgoing operations: sends, swaps and pegs.
//!
//! A send whose broadcast times out may or may not have reached the
//! network. Before this journal the app read every such case as "failed",
//! and the user could pay twice. Now every operation gets a record before
//! it is signed, and each step is written before the next one starts:
//!
//! ```text
//! preparing → signed → submitting → submitted → succeeded → replaced
//!                          ↘ unknown → (succeeded | not_sent | replaced)
//!                          ↘ rejected → (succeeded | not_sent | replaced)
//! failed_before_submit
//! ```
//!
//! A killed app leaves a truthful record: a `signed` or `submitting`
//! record found at start is read as `unknown`. Only the reconciler
//! (`sync::reconcile`) moves an unknown operation on, and only `not_sent`
//! frees its inputs for a new send.
//!
//! `succeeded` means the transaction reached the network, not that it
//! confirmed: a fee bump, or another spend of its coins, can still replace
//! it. The Bitcoin wallet records `replaced` once the transaction that
//! replaced it confirms.

use serde::{Deserialize, Serialize};

use crate::domain::ChainId;
use crate::ports::{Clock, KvStore};
use crate::{Error, Result};

use super::json::{get_json, list_json, put_json, scan_json};
use super::quarantine::quarantine_key;

/// Key prefix of the journal records.
pub const OPERATIONS_PREFIX: &str = "ops/";

/// What an operation does.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OperationKind {
    BtcSend,
    LiquidSend,
    AssetSwap,
    PegIn,
    PegOut,
    /// A fee bump of a Bitcoin send: it replaces that send's transaction
    /// with one that pays a higher fee from the same coins.
    BtcFeeBump,
}

impl OperationKind {
    /// The wallet whose coins the operation spends.
    pub fn wallet(self) -> ChainId {
        match self {
            Self::BtcSend | Self::PegIn | Self::BtcFeeBump => ChainId::Bitcoin,
            Self::LiquidSend | Self::AssetSwap | Self::PegOut => ChainId::Liquid,
        }
    }
}

/// Where an operation stands.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OperationState {
    /// Recorded before signing.
    Preparing,
    /// Signed: the txid, inputs and raw transaction are known. Nothing was
    /// sent yet.
    Signed,
    /// The broadcast started.
    Submitting,
    /// A backend accepted the broadcast.
    Submitted,
    /// The transaction is in the wallet history or a mempool. Until it
    /// confirms, another transaction can still replace it.
    Succeeded,
    /// The broadcast may or may not have reached the network.
    Unknown,
    /// Proven not sent: inputs unspent and the txid absent from two
    /// backends for the whole window. Its inputs are free again.
    NotSent,
    /// An input was spent by another transaction: a fee bump of it, or
    /// another spend of its coins.
    Replaced,
    /// Failed before anything was broadcast (build, fee bound, signing).
    FailedBeforeSubmit,
    /// A node refused the broadcast explicitly. The inputs stay reserved
    /// until the reconciler proves `not_sent`.
    Rejected,
}

impl OperationState {
    /// No later state exists.
    pub fn is_final(self) -> bool {
        matches!(self, Self::NotSent | Self::Replaced | Self::FailedBeforeSubmit)
    }

    /// The reconciler still has to settle it.
    pub fn needs_reconcile(self) -> bool {
        matches!(self, Self::Signed | Self::Submitting | Self::Submitted | Self::Unknown | Self::Rejected)
    }

    /// While it lasts, no new operation may spend from the same wallet: it
    /// could spend the same coins a second time.
    pub fn blocks_wallet(self) -> bool {
        matches!(self, Self::Signed | Self::Submitting | Self::Unknown)
    }

    /// Whether `self → next` is a legal step.
    pub fn can_move_to(self, next: Self) -> bool {
        use OperationState::*;
        matches!(
            (self, next),
            (Preparing, Signed)
                | (Preparing, FailedBeforeSubmit)
                | (Signed, Submitting)
                | (Signed, FailedBeforeSubmit)
                | (Signed, Unknown)
                | (Submitting, Submitted)
                | (Submitting, Unknown)
                | (Submitting, Rejected)
                | (Submitted, Succeeded)
                | (Submitted, Replaced)
                | (Succeeded, Replaced)
                | (Unknown, Submitted)
                | (Unknown, Succeeded)
                | (Unknown, NotSent)
                | (Unknown, Replaced)
                | (Rejected, Succeeded)
                | (Rejected, NotSent)
                | (Rejected, Replaced)
        )
    }
}

/// What the user approved.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OperationSummary {
    pub destination: String,
    /// `None` for the chain's native coin.
    pub asset_id: Option<String>,
    pub amount_sat: u64,
    pub fee_sat: u64,
}

/// One journal record.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OutgoingOperation {
    pub local_id: String,
    pub kind: OperationKind,
    pub created_at_ms: u64,
    pub summary: OperationSummary,
    pub state: OperationState,
    pub txid: Option<String>,
    /// Spent outpoints, as `txid:vout`.
    pub inputs: Vec<String>,
    /// The signed transaction, hex. Not secret, but private: it stays in
    /// the app's own storage.
    pub raw_signed_tx: Option<String>,
    pub quote_id: Option<String>,
    pub peg_order_id: Option<String>,
    /// For a fee bump: the txid of the transaction it replaces.
    #[serde(default)]
    pub replaces_txid: Option<String>,
    /// When the last broadcast started.
    pub last_attempt_ms: Option<u64>,
    /// Successful wallet syncs since the last broadcast.
    pub syncs_since_attempt: u32,
    pub last_checked_ms: Option<u64>,
    pub check_count: u32,
    /// The last error, for support.
    pub detail: Option<String>,
    pub updated_at_ms: u64,
}

/// A [`Clock`] frozen at one instant: a wallet journals one step with the
/// time it read from its own clock, without lending the clock out.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct At(pub u64);

impl Clock for At {
    fn now_ms(&self) -> u64 {
        self.0
    }
}

impl OperationState {
    /// The inputs of an operation in this state may already be on the
    /// network, or are about to be: no new transaction may spend them.
    pub fn reserves_inputs(self) -> bool {
        matches!(self, Self::Signed | Self::Submitting | Self::Submitted | Self::Unknown | Self::Rejected)
    }
}

/// The journal over a [`KvStore`].
#[derive(Debug, Clone)]
pub struct OperationJournal<K: KvStore, C: Clock> {
    kv: K,
    clock: C,
}

fn key(local_id: &str) -> String {
    format!("{OPERATIONS_PREFIX}{local_id}")
}

impl<K: KvStore, C: Clock> OperationJournal<K, C> {
    pub fn new(kv: K, clock: C) -> Self {
        Self { kv, clock }
    }

    /// Records a new operation, before anything is signed. Its id sorts by
    /// creation time.
    pub async fn begin(&self, kind: OperationKind, summary: OperationSummary) -> Result<OutgoingOperation> {
        let now = self.clock.now_ms();
        let salt: u64 = bdk_wallet::bitcoin::secp256k1::rand::random();
        let op = OutgoingOperation {
            local_id: format!("{now:013}-{salt:016x}"),
            kind,
            created_at_ms: now,
            summary,
            state: OperationState::Preparing,
            txid: None,
            inputs: Vec::new(),
            raw_signed_tx: None,
            quote_id: None,
            peg_order_id: None,
            replaces_txid: None,
            last_attempt_ms: None,
            syncs_since_attempt: 0,
            last_checked_ms: None,
            check_count: 0,
            detail: None,
            updated_at_ms: now,
        };
        put_json(&self.kv, &key(&op.local_id), &op).await?;
        Ok(op)
    }

    /// The record of `local_id`.
    pub async fn get(&self, local_id: &str) -> Result<Option<OutgoingOperation>> {
        get_json(&self.kv, &key(local_id)).await
    }

    /// Every record, oldest first.
    ///
    /// Fails with [`Error::Storage`] while the journal holds a record that
    /// does not decode. Nobody can tell which wallet that operation spent
    /// from, which coins, or whether it reached the network, so the gates
    /// that read this list stay shut for both wallets: [`Self::blocking`]
    /// and the coin reservations of every send. The record stays in place
    /// (a newer app version may read it) and a copy is set aside under
    /// `quarantine/ops/` (see `store::quarantine`). The gates open again
    /// once support removes it, or a wallet wipe does.
    pub async fn list(&self) -> Result<Vec<OutgoingOperation>> {
        let scan = scan_json(&self.kv, OPERATIONS_PREFIX).await?;
        if let Some(key) = scan.unreadable.first() {
            return Err(Error::Storage(format!(
                "unreadable journal record at {key}, copied to {}: a payment of either wallet may be in \
                 flight, so new spends stay blocked",
                quarantine_key(key)
            )));
        }
        Ok(scan.readable.into_iter().map(|(_, op)| op).collect())
    }

    /// Every record that decodes, oldest first. A record that does not is
    /// set aside and skipped (see [`Self::list`]).
    ///
    /// For the paths that act on each record by itself: the reconciler,
    /// the recovery at start, the sync count and the list on screen. None
    /// of them may free a coin of a record it cannot read.
    pub async fn readable(&self) -> Result<Vec<OutgoingOperation>> {
        Ok(list_json(&self.kv, OPERATIONS_PREFIX).await?.into_iter().map(|(_, op)| op).collect())
    }

    /// The records the reconciler still has to settle, oldest first.
    pub async fn open(&self) -> Result<Vec<OutgoingOperation>> {
        Ok(self.readable().await?.into_iter().filter(|op| op.state.needs_reconcile()).collect())
    }

    /// The oldest operation that blocks new spends from `wallet`, if any.
    /// Fails while a record does not decode: see [`Self::list`].
    pub async fn blocking(&self, wallet: ChainId) -> Result<Option<OutgoingOperation>> {
        Ok(self.list().await?.into_iter().find(|op| op.kind.wallet() == wallet && op.state.blocks_wallet()))
    }

    /// Signed: written before any network call.
    pub async fn record_signed(
        &self,
        local_id: &str,
        txid: &str,
        inputs: Vec<String>,
        raw_signed_tx: String,
    ) -> Result<OutgoingOperation> {
        self.step(local_id, OperationState::Signed, |op, _| {
            op.txid = Some(txid.to_owned());
            op.inputs = inputs;
            op.raw_signed_tx = Some(raw_signed_tx);
        })
        .await
    }

    /// A swap signed by the wallet, before it goes to SideSwap. SideSwap
    /// completes and broadcasts its transaction, so the record keeps none:
    /// the swap cannot be broadcast again from here.
    pub async fn record_swap_signed(
        &self,
        local_id: &str,
        txid: &str,
        inputs: Vec<String>,
    ) -> Result<OutgoingOperation> {
        self.step(local_id, OperationState::Signed, |op, _| {
            op.txid = Some(txid.to_owned());
            op.inputs = inputs;
        })
        .await
    }

    /// The broadcast starts now.
    pub async fn record_submitting(&self, local_id: &str) -> Result<OutgoingOperation> {
        self.step(local_id, OperationState::Submitting, |op, now| {
            op.last_attempt_ms = Some(now);
            op.syncs_since_attempt = 0;
        })
        .await
    }

    /// A backend accepted the broadcast.
    pub async fn record_submitted(&self, local_id: &str) -> Result<OutgoingOperation> {
        self.step(local_id, OperationState::Submitted, |_, _| {}).await
    }

    /// The broadcast may or may not have reached the network.
    pub async fn record_unknown(&self, local_id: &str, detail: &str) -> Result<OutgoingOperation> {
        self.step(local_id, OperationState::Unknown, |op, _| op.detail = Some(detail.to_owned())).await
    }

    /// A node refused the broadcast explicitly.
    pub async fn record_rejected(&self, local_id: &str, detail: &str) -> Result<OutgoingOperation> {
        self.step(local_id, OperationState::Rejected, |op, _| op.detail = Some(detail.to_owned())).await
    }

    /// Failed before anything was broadcast.
    pub async fn record_failed_before_submit(&self, local_id: &str, detail: &str) -> Result<OutgoingOperation> {
        self.step(local_id, OperationState::FailedBeforeSubmit, |op, _| op.detail = Some(detail.to_owned())).await
    }

    /// The SideSwap quote or the peg order of an operation.
    pub async fn attach(
        &self,
        local_id: &str,
        quote_id: Option<String>,
        peg_order_id: Option<String>,
    ) -> Result<OutgoingOperation> {
        let mut op = self.load(local_id).await?;
        if quote_id.is_some() {
            op.quote_id = quote_id;
        }
        if peg_order_id.is_some() {
            op.peg_order_id = peg_order_id;
        }
        op.updated_at_ms = self.clock.now_ms();
        put_json(&self.kv, &key(local_id), &op).await?;
        Ok(op)
    }

    /// The transaction a fee bump replaces. Written before the bump is
    /// signed, so the record of a bump always names what it replaces.
    pub async fn record_replaces(&self, local_id: &str, txid: &str) -> Result<OutgoingOperation> {
        let mut op = self.load(local_id).await?;
        op.replaces_txid = Some(txid.to_owned());
        op.updated_at_ms = self.clock.now_ms();
        put_json(&self.kv, &key(local_id), &op).await?;
        Ok(op)
    }

    /// A settled outcome of the reconciler.
    pub async fn record_outcome(&self, local_id: &str, state: OperationState) -> Result<OutgoingOperation> {
        self.step(local_id, state, |_, _| {}).await
    }

    /// The reconciler looked at the record now.
    pub async fn record_checked(&self, local_id: &str) -> Result<OutgoingOperation> {
        let mut op = self.load(local_id).await?;
        let now = self.clock.now_ms();
        op.last_checked_ms = Some(now);
        op.check_count = op.check_count.saturating_add(1);
        op.updated_at_ms = now;
        put_json(&self.kv, &key(local_id), &op).await?;
        Ok(op)
    }

    /// A sync of `wallet` succeeded: it counts toward proving that an
    /// unknown broadcast never reached the network.
    pub async fn record_sync(&self, wallet: ChainId) -> Result<()> {
        let now = self.clock.now_ms();
        for mut op in self.open().await? {
            if op.kind.wallet() != wallet || op.last_attempt_ms.is_none() {
                continue;
            }
            op.syncs_since_attempt = op.syncs_since_attempt.saturating_add(1);
            op.updated_at_ms = now;
            put_json(&self.kv, &key(&op.local_id), &op).await?;
        }
        Ok(())
    }

    /// At start: a record left `signed` or `submitting` by a killed app may
    /// have been broadcast. It becomes `unknown`, never `failed`.
    pub async fn recover_interrupted(&self) -> Result<Vec<OutgoingOperation>> {
        let mut moved = Vec::new();
        for op in self.readable().await? {
            if matches!(op.state, OperationState::Signed | OperationState::Submitting) {
                moved.push(self.record_unknown(&op.local_id, "interrupted before the outcome was known").await?);
            }
        }
        Ok(moved)
    }

    async fn load(&self, local_id: &str) -> Result<OutgoingOperation> {
        self.get(local_id).await?.ok_or_else(|| Error::InvalidState(format!("no operation {local_id}")))
    }

    async fn step(
        &self,
        local_id: &str,
        next: OperationState,
        apply: impl FnOnce(&mut OutgoingOperation, u64),
    ) -> Result<OutgoingOperation> {
        let mut op = self.load(local_id).await?;
        if !op.state.can_move_to(next) {
            return Err(Error::InvalidState(format!("operation {local_id}: {:?} → {next:?} is not allowed", op.state)));
        }
        let now = self.clock.now_ms();
        op.state = next;
        apply(&mut op, now);
        op.updated_at_ms = now;
        put_json(&self.kv, &key(local_id), &op).await?;
        Ok(op)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{block_on, FixedClock, MemoryKv};
    use std::sync::Arc;
    use OperationState::*;

    const ALL: [OperationState; 10] =
        [Preparing, Signed, Submitting, Submitted, Succeeded, Unknown, NotSent, Replaced, FailedBeforeSubmit, Rejected];

    fn summary() -> OperationSummary {
        OperationSummary { destination: "bc1qdest".into(), asset_id: None, amount_sat: 10_000, fee_sat: 150 }
    }

    fn journal() -> (OperationJournal<MemoryKv, Arc<FixedClock>>, MemoryKv, Arc<FixedClock>) {
        let kv = MemoryKv::new();
        let clock = Arc::new(FixedClock::new(1_700_000_000_000));
        (OperationJournal::new(kv.clone(), clock.clone()), kv, clock)
    }

    #[test]
    fn every_legal_step_and_only_those() {
        let legal = [
            (Preparing, Signed),
            (Preparing, FailedBeforeSubmit),
            (Signed, Submitting),
            (Signed, FailedBeforeSubmit),
            (Signed, Unknown),
            (Submitting, Submitted),
            (Submitting, Unknown),
            (Submitting, Rejected),
            (Submitted, Succeeded),
            (Submitted, Replaced),
            (Succeeded, Replaced),
            (Unknown, Submitted),
            (Unknown, Succeeded),
            (Unknown, NotSent),
            (Unknown, Replaced),
            (Rejected, Succeeded),
            (Rejected, NotSent),
            (Rejected, Replaced),
        ];
        for from in ALL {
            for to in ALL {
                assert_eq!(from.can_move_to(to), legal.contains(&(from, to)), "{from:?} → {to:?}");
            }
        }
    }

    #[test]
    fn final_states_never_move() {
        for from in ALL.into_iter().filter(|s| s.is_final()) {
            assert!(ALL.iter().all(|to| !from.can_move_to(*to)), "{from:?}");
            assert!(!from.needs_reconcile() && !from.blocks_wallet());
        }
    }

    #[test]
    fn only_a_possible_double_spend_blocks_the_wallet() {
        let blocking: Vec<_> = ALL.into_iter().filter(|s| s.blocks_wallet()).collect();
        assert_eq!(blocking, vec![Signed, Submitting, Unknown]);
    }

    #[test]
    fn a_send_walks_the_happy_path_and_each_step_is_stored() {
        let (j, kv, clock) = journal();
        block_on(async {
            let op = j.begin(OperationKind::BtcSend, summary()).await.unwrap();
            assert_eq!(op.state, Preparing);

            j.record_signed(&op.local_id, "tx1", vec!["prev:0".into()], "0200".into()).await.unwrap();
            clock.advance(1_000);
            let submitting = j.record_submitting(&op.local_id).await.unwrap();
            assert_eq!(submitting.last_attempt_ms, Some(1_700_000_001_000));
            j.record_submitted(&op.local_id).await.unwrap();
            j.record_outcome(&op.local_id, Succeeded).await.unwrap();

            // A new journal over the same storage reads the same record.
            let again = OperationJournal::new(kv.clone(), clock.clone()).get(&op.local_id).await.unwrap().unwrap();
            assert_eq!(again.state, Succeeded);
            assert_eq!(again.txid.as_deref(), Some("tx1"));
            assert_eq!(again.inputs, vec!["prev:0".to_string()]);
            assert_eq!(again.raw_signed_tx.as_deref(), Some("0200"));
        });
    }

    #[test]
    fn an_illegal_step_is_refused_and_changes_nothing() {
        let (j, _, _) = journal();
        block_on(async {
            let op = j.begin(OperationKind::LiquidSend, summary()).await.unwrap();
            let err = j.record_submitting(&op.local_id).await.unwrap_err();
            assert!(matches!(err, Error::InvalidState(_)), "{err:?}");
            assert_eq!(j.get(&op.local_id).await.unwrap().unwrap().state, Preparing);

            j.record_failed_before_submit(&op.local_id, "fee bound").await.unwrap();
            assert!(j.record_signed(&op.local_id, "t", vec![], "00".into()).await.is_err());
            assert!(j.record_outcome("missing", Succeeded).await.is_err());
        });
    }

    #[test]
    fn a_kill_between_signed_and_the_outcome_leaves_an_unknown_record() {
        let (j, kv, clock) = journal();
        block_on(async {
            let a = j.begin(OperationKind::BtcSend, summary()).await.unwrap();
            j.record_signed(&a.local_id, "ta", vec!["p:0".into()], "aa".into()).await.unwrap();
            let b = j.begin(OperationKind::LiquidSend, summary()).await.unwrap();
            j.record_signed(&b.local_id, "tb", vec!["q:1".into()], "bb".into()).await.unwrap();
            j.record_submitting(&b.local_id).await.unwrap();
            let c = j.begin(OperationKind::BtcSend, summary()).await.unwrap();

            // The app is killed; a new process opens the same storage.
            let restarted = OperationJournal::new(kv, clock);
            let moved = restarted.recover_interrupted().await.unwrap();
            assert_eq!(moved.len(), 2);
            assert_eq!(restarted.get(&a.local_id).await.unwrap().unwrap().state, Unknown);
            assert_eq!(restarted.get(&b.local_id).await.unwrap().unwrap().state, Unknown);
            assert_eq!(restarted.get(&c.local_id).await.unwrap().unwrap().state, Preparing);
        });
    }

    #[test]
    fn the_wallet_gate_follows_the_funding_wallet() {
        let (j, _, _) = journal();
        block_on(async {
            assert!(j.blocking(ChainId::Liquid).await.unwrap().is_none());
            let swap = j.begin(OperationKind::AssetSwap, summary()).await.unwrap();
            j.record_signed(&swap.local_id, "t", vec![], "00".into()).await.unwrap();
            j.record_submitting(&swap.local_id).await.unwrap();
            j.record_unknown(&swap.local_id, "timeout").await.unwrap();

            assert_eq!(j.blocking(ChainId::Liquid).await.unwrap().unwrap().local_id, swap.local_id);
            assert!(j.blocking(ChainId::Bitcoin).await.unwrap().is_none());

            j.record_outcome(&swap.local_id, NotSent).await.unwrap();
            assert!(j.blocking(ChainId::Liquid).await.unwrap().is_none());
        });
    }

    #[test]
    fn syncs_count_only_for_open_records_of_the_wallet_after_an_attempt() {
        let (j, _, _) = journal();
        block_on(async {
            let btc = j.begin(OperationKind::PegIn, summary()).await.unwrap();
            j.record_signed(&btc.local_id, "t", vec![], "00".into()).await.unwrap();
            j.record_submitting(&btc.local_id).await.unwrap();
            j.record_unknown(&btc.local_id, "timeout").await.unwrap();
            let liquid = j.begin(OperationKind::PegOut, summary()).await.unwrap();

            j.record_sync(ChainId::Bitcoin).await.unwrap();
            j.record_sync(ChainId::Bitcoin).await.unwrap();
            j.record_sync(ChainId::Liquid).await.unwrap();

            assert_eq!(j.get(&btc.local_id).await.unwrap().unwrap().syncs_since_attempt, 2);
            assert_eq!(j.get(&liquid.local_id).await.unwrap().unwrap().syncs_since_attempt, 0);
        });
    }

    // A send that reached the network can still lose to a fee bump of it
    // (or to another spend of its coins) until it confirms.
    #[test]
    fn a_succeeded_send_can_still_be_replaced() {
        let (j, _, _) = journal();
        block_on(async {
            let op = j.begin(OperationKind::BtcSend, summary()).await.unwrap();
            j.record_signed(&op.local_id, "t0", vec!["p:0".into()], "00".into()).await.unwrap();
            j.record_submitting(&op.local_id).await.unwrap();
            j.record_submitted(&op.local_id).await.unwrap();
            j.record_outcome(&op.local_id, Succeeded).await.unwrap();

            let replaced = j.record_outcome(&op.local_id, Replaced).await.unwrap();

            assert_eq!(replaced.state, Replaced);
            assert!(!Succeeded.is_final() && Replaced.is_final());
            assert!(!Succeeded.needs_reconcile() && !Succeeded.blocks_wallet() && !Succeeded.reserves_inputs());
        });
    }

    #[test]
    fn a_fee_bump_names_the_transaction_it_replaces() {
        let (j, kv, clock) = journal();
        block_on(async {
            let op = j.begin(OperationKind::BtcFeeBump, summary()).await.unwrap();
            assert_eq!(op.kind.wallet(), ChainId::Bitcoin);
            assert_eq!(op.replaces_txid, None);

            j.record_replaces(&op.local_id, "t0").await.unwrap();

            let stored = OperationJournal::new(kv, clock).get(&op.local_id).await.unwrap().unwrap();
            assert_eq!((stored.state, stored.replaces_txid.as_deref()), (Preparing, Some("t0")));
            assert!(j.record_replaces("missing", "t0").await.is_err());
        });
    }

    // Records written before the field existed still read.
    #[test]
    fn a_record_without_a_replaced_txid_reads_as_none() {
        let (j, _, _) = journal();
        let op = block_on(j.begin(OperationKind::BtcSend, summary())).unwrap();
        let mut json = serde_json::to_value(&op).unwrap();
        json.as_object_mut().unwrap().remove("replaces_txid");
        let old: OutgoingOperation = serde_json::from_value(json).unwrap();
        assert_eq!(old.replaces_txid, None);
        assert_eq!(serde_json::to_value(OperationKind::BtcFeeBump).unwrap(), "btc_fee_bump");
    }

    #[test]
    fn ids_sort_by_creation() {
        let (j, _, clock) = journal();
        block_on(async {
            let first = j.begin(OperationKind::BtcSend, summary()).await.unwrap();
            clock.advance(1);
            let second = j.begin(OperationKind::BtcSend, summary()).await.unwrap();
            let ids: Vec<_> = j.list().await.unwrap().into_iter().map(|o| o.local_id).collect();
            assert_eq!(ids, vec![first.local_id, second.local_id]);
        });
    }

    #[test]
    fn an_unreadable_record_keeps_both_wallets_blocked_and_hides_no_other_record() {
        const BROKEN: &str = "ops/0000000000001-broken";
        let (j, kv, clock) = journal();
        block_on(async {
            let open = j.begin(OperationKind::LiquidSend, summary()).await.unwrap();
            j.record_signed(&open.local_id, "tl", vec!["l:0".into()], "aa".into()).await.unwrap();
            j.record_submitting(&open.local_id).await.unwrap();
            j.record_unknown(&open.local_id, "timeout").await.unwrap();
            clock.advance(1);
            let settled = j.begin(OperationKind::BtcSend, summary()).await.unwrap();
            j.record_failed_before_submit(&settled.local_id, "fee bound").await.unwrap();
            kv.put(BROKEN, br#"{"kind":"btc_send","state":"#.to_vec()).await.unwrap();

            // The paths that act on each record go on with the others.
            let ids = |ops: Vec<OutgoingOperation>| ops.into_iter().map(|o| o.local_id).collect::<Vec<_>>();
            assert_eq!(ids(j.readable().await.unwrap()), [open.local_id.clone(), settled.local_id.clone()]);
            assert_eq!(ids(j.open().await.unwrap()), std::slice::from_ref(&open.local_id));
            j.record_sync(ChainId::Liquid).await.unwrap();
            assert_eq!(j.get(&open.local_id).await.unwrap().unwrap().syncs_since_attempt, 1);
            assert!(j.recover_interrupted().await.unwrap().is_empty());

            // Nobody can tell what it spent: neither wallet looks free.
            for wallet in [ChainId::Bitcoin, ChainId::Liquid] {
                let err = j.blocking(wallet).await.unwrap_err();
                assert!(
                    matches!(&err, Error::Storage(m) if m.contains(&format!("quarantine/{BROKEN}"))),
                    "{wallet:?}: {err:?}"
                );
            }
            assert!(matches!(j.list().await, Err(Error::Storage(_))));

            // Kept in place, and copied aside.
            assert_eq!(kv.get(BROKEN).await.unwrap().unwrap(), br#"{"kind":"btc_send","state":"#);
            let copies = crate::store::quarantine::quarantined(&kv).await.unwrap();
            assert_eq!(copies.iter().map(|c| c.key.as_str()).collect::<Vec<_>>(), [BROKEN]);

            // Once support removes it, the gate reads the records again.
            kv.delete(BROKEN).await.unwrap();
            assert_eq!(j.blocking(ChainId::Liquid).await.unwrap().map(|o| o.local_id), Some(open.local_id));
            assert!(j.blocking(ChainId::Bitcoin).await.unwrap().is_none());
        });
    }
}
