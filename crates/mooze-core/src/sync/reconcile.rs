//! Settles operations whose outcome the app does not know.
//!
//! For each open record of the journal (`store::operations`) the
//! reconciler gathers evidence and moves the record only on proof:
//!
//! - **succeeded**: the txid is in the wallet history or a backend knows it;
//! - **replaced**: an input was spent by another transaction;
//! - **not sent**: all of these hold, and only then do the inputs free up:
//!   - every input is unspent;
//!   - at least two backends answer "no such transaction";
//!   - at least two wallet syncs succeeded since the broadcast;
//!   - the window (30 minutes) passed since the last broadcast.
//!
//! Anything less leaves the record where it is. While a record is
//! unknown, the only retry is [`Reconciler::rebroadcast`] of the identical
//! signed transaction: the same txid cannot pay twice.

use std::collections::BTreeSet;
use std::future::Future;

use crate::domain::ChainId;
use crate::ports::{Clock, HttpClient, HttpMethod, HttpRequest, KvStore, MaybeSend, MaybeSync};
use crate::store::operations::{OperationJournal, OperationState, OutgoingOperation};
use crate::Result;

/// What a backend says about a txid.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TxSighting {
    Found,
    NotFound,
    /// No answer, an error, or an answer that proves nothing.
    Unavailable,
}

/// What a backend says about an outpoint.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum InputState {
    Unspent,
    SpentBy(String),
    Unavailable,
}

/// One backend the reconciler asks.
pub trait ChainProbe: MaybeSend + MaybeSync {
    /// Whether the backend knows `txid`, in a mempool or a block.
    fn find_tx(&self, txid: &str) -> impl Future<Output = TxSighting> + MaybeSend;

    /// Whether `outpoint` (`txid:vout`) is spent, and by what.
    fn input_state(&self, outpoint: &str) -> impl Future<Output = InputState> + MaybeSend;
}

/// What a broadcast of a raw transaction gave.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BroadcastOutcome {
    Accepted,
    /// The node already has it, in its mempool or a block.
    AlreadyKnown,
    /// An explicit refusal of the node.
    Rejected(String),
    /// A transport error or a timeout: it may have arrived.
    Unknown(String),
}

/// A backend that broadcasts a raw transaction.
pub trait Broadcaster: MaybeSend + MaybeSync {
    fn broadcast(&self, raw_hex: &str) -> impl Future<Output = BroadcastOutcome> + MaybeSend;
}

/// When an unknown operation counts as not sent.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ReconcilePolicy {
    /// Time since the last broadcast attempt (W).
    pub not_sent_window_ms: u64,
    /// Backends that must answer "no such transaction".
    pub min_not_found_backends: usize,
    /// Successful wallet syncs since the last attempt.
    pub min_syncs: u32,
}

impl Default for ReconcilePolicy {
    fn default() -> Self {
        Self { not_sent_window_ms: 30 * 60 * 1000, min_not_found_backends: 2, min_syncs: 2 }
    }
}

/// The evidence about one operation.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Evidence {
    pub in_wallet_history: bool,
    /// One answer per backend.
    pub sightings: Vec<TxSighting>,
    /// One answer per input, in order.
    pub inputs: Vec<InputState>,
}

/// The state the evidence proves for `op`, or `None` to leave it.
pub fn decide(
    op: &OutgoingOperation,
    evidence: &Evidence,
    policy: &ReconcilePolicy,
    now_ms: u64,
) -> Option<OperationState> {
    let txid = op.txid.as_deref()?;
    if evidence.in_wallet_history || evidence.sightings.contains(&TxSighting::Found) {
        return Some(OperationState::Succeeded);
    }
    let replaced = evidence.inputs.iter().any(|i| matches!(i, InputState::SpentBy(by) if by != txid));
    if replaced {
        return Some(OperationState::Replaced);
    }
    let not_found = evidence.sightings.iter().filter(|s| **s == TxSighting::NotFound).count();
    let all_unspent = !op.inputs.is_empty()
        && evidence.inputs.len() == op.inputs.len()
        && evidence.inputs.iter().all(|i| *i == InputState::Unspent);
    let attempt = op.last_attempt_ms.unwrap_or(op.created_at_ms);
    let waited = now_ms >= attempt.saturating_add(policy.not_sent_window_ms);
    if all_unspent && not_found >= policy.min_not_found_backends && op.syncs_since_attempt >= policy.min_syncs && waited
    {
        return Some(OperationState::NotSent);
    }
    None
}

/// Runs [`decide`] over the journal.
#[derive(Debug, Clone)]
pub struct Reconciler<K: KvStore, C: Clock> {
    journal: OperationJournal<K, C>,
    clock: C,
    policy: ReconcilePolicy,
}

impl<K: KvStore + Clone, C: Clock + Clone> Reconciler<K, C> {
    pub fn new(kv: K, clock: C, policy: ReconcilePolicy) -> Self {
        Self { journal: OperationJournal::new(kv, clock.clone()), clock, policy }
    }

    pub fn journal(&self) -> &OperationJournal<K, C> {
        &self.journal
    }

    /// Settles the open operations of `wallet` that the evidence proves.
    /// `wallet_history` holds the txids the wallet knows after its last
    /// sync. Returns the records that moved.
    pub async fn reconcile<P: ChainProbe>(
        &self,
        wallet: ChainId,
        probes: &[P],
        wallet_history: &BTreeSet<String>,
    ) -> Result<Vec<OutgoingOperation>> {
        let mut moved = Vec::new();
        for op in self.journal.open().await? {
            // A broadcast in flight is its sender's to finish.
            let settleable =
                matches!(op.state, OperationState::Unknown | OperationState::Submitted | OperationState::Rejected);
            if op.kind.wallet() != wallet || !settleable {
                continue;
            }
            let Some(txid) = op.txid.clone() else { continue };
            let evidence = gather(&op, &txid, probes, wallet_history).await;
            self.journal.record_checked(&op.local_id).await?;
            let Some(next) = decide(&op, &evidence, &self.policy, self.clock.now_ms()) else { continue };
            if op.state.can_move_to(next) {
                moved.push(self.journal.record_outcome(&op.local_id, next).await?);
            }
        }
        Ok(moved)
    }

    /// Sends the identical signed transaction of an unknown operation
    /// again. "Already known" settles it as succeeded; an acceptance makes
    /// it submitted; anything else leaves it unknown.
    pub async fn rebroadcast<B: Broadcaster>(&self, local_id: &str, broadcaster: &B) -> Result<OutgoingOperation> {
        let op = self
            .journal
            .get(local_id)
            .await?
            .ok_or_else(|| crate::Error::InvalidState(format!("no operation {local_id}")))?;
        if op.state != OperationState::Unknown {
            return Err(crate::Error::InvalidState(format!("operation {local_id} is {:?}, not unknown", op.state)));
        }
        let Some(raw) = op.raw_signed_tx.as_deref() else {
            return Err(crate::Error::InvalidState(format!("operation {local_id} has no signed transaction")));
        };
        match broadcaster.broadcast(raw).await {
            BroadcastOutcome::Accepted => self.journal.record_outcome(local_id, OperationState::Submitted).await,
            BroadcastOutcome::AlreadyKnown => self.journal.record_outcome(local_id, OperationState::Succeeded).await,
            BroadcastOutcome::Rejected(_) | BroadcastOutcome::Unknown(_) => self.journal.record_checked(local_id).await,
        }
    }
}

async fn gather<P: ChainProbe>(
    op: &OutgoingOperation,
    txid: &str,
    probes: &[P],
    wallet_history: &BTreeSet<String>,
) -> Evidence {
    let mut sightings = Vec::with_capacity(probes.len());
    for probe in probes {
        sightings.push(probe.find_tx(txid).await);
    }
    let mut inputs = Vec::with_capacity(op.inputs.len());
    for outpoint in &op.inputs {
        let mut state = InputState::Unavailable;
        for probe in probes {
            state = probe.input_state(outpoint).await;
            if state != InputState::Unavailable {
                break;
            }
        }
        inputs.push(state);
    }
    Evidence { in_wallet_history: wallet_history.contains(txid), sightings, inputs }
}

/// An Esplora backend (`GET /tx/{txid}/status`, `GET /tx/{txid}/outspend/{vout}`,
/// `POST /tx`) as probe and broadcaster.
#[derive(Debug, Clone)]
pub struct EsploraProbe<H: HttpClient> {
    http: H,
    base: String,
}

/// Each request waits this long at most.
const PROBE_TIMEOUT_MS: u64 = 15_000;

impl<H: HttpClient> EsploraProbe<H> {
    pub fn new(http: H, base: impl Into<String>) -> Self {
        Self { http, base: base.into().trim_end_matches('/').to_owned() }
    }

    async fn get(&self, path: &str) -> Option<crate::ports::HttpResponse> {
        let mut request = HttpRequest::get(format!("{}{path}", self.base));
        request.timeout_ms = Some(PROBE_TIMEOUT_MS);
        self.http.send(request).await.ok()
    }
}

impl<H: HttpClient> ChainProbe for EsploraProbe<H> {
    async fn find_tx(&self, txid: &str) -> TxSighting {
        match self.get(&format!("/tx/{txid}/status")).await {
            Some(r) if r.is_success() => TxSighting::Found,
            Some(r) if r.status == 404 => TxSighting::NotFound,
            _ => TxSighting::Unavailable,
        }
    }

    async fn input_state(&self, outpoint: &str) -> InputState {
        let Some((txid, vout)) = outpoint.rsplit_once(':') else { return InputState::Unavailable };
        let Some(r) = self.get(&format!("/tx/{txid}/outspend/{vout}")).await else { return InputState::Unavailable };
        if !r.is_success() {
            return InputState::Unavailable;
        }
        let Ok(body) = serde_json::from_slice::<serde_json::Value>(&r.body) else { return InputState::Unavailable };
        match (body.get("spent").and_then(|v| v.as_bool()), body.get("txid").and_then(|v| v.as_str())) {
            (Some(false), _) => InputState::Unspent,
            (Some(true), Some(by)) => InputState::SpentBy(by.to_owned()),
            _ => InputState::Unavailable,
        }
    }
}

/// Node answers that mean the transaction is already there.
const ALREADY_KNOWN: [&str; 5] = [
    "already in block chain",
    "already in mempool",
    "txn-already-known",
    "txn-already-in-mempool",
    "transaction already exists",
];

impl<H: HttpClient> Broadcaster for EsploraProbe<H> {
    async fn broadcast(&self, raw_hex: &str) -> BroadcastOutcome {
        let request = HttpRequest {
            method: HttpMethod::Post,
            url: format!("{}/tx", self.base),
            headers: [("Content-Type".to_owned(), "text/plain".to_owned())].into_iter().collect(),
            body: Some(raw_hex.as_bytes().to_vec()),
            timeout_ms: Some(PROBE_TIMEOUT_MS),
        };
        match self.http.send(request).await {
            Err(e) => BroadcastOutcome::Unknown(e.to_string()),
            Ok(r) if r.is_success() => BroadcastOutcome::Accepted,
            Ok(r) => {
                let body = String::from_utf8_lossy(&r.body).to_lowercase();
                if ALREADY_KNOWN.iter().any(|m| body.contains(m)) {
                    BroadcastOutcome::AlreadyKnown
                } else if (400..500).contains(&r.status) {
                    BroadcastOutcome::Rejected(body)
                } else {
                    BroadcastOutcome::Unknown(format!("http {}: {body}", r.status))
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::operations::{OperationKind, OperationSummary, SpendKind};
    use crate::testing::{block_on, FixedClock, MemoryKv, MockHttp};
    use crate::Error;
    use serde_json::json;
    use std::sync::Arc;

    const A: &str = "https://a.example/api";
    const B: &str = "https://b.example/api";
    const T0: u64 = 1_700_000_000_000;
    const WINDOW: u64 = 30 * 60 * 1000;

    struct World {
        http: MockHttp,
        clock: Arc<FixedClock>,
        kv: MemoryKv,
        reconciler: Reconciler<MemoryKv, Arc<FixedClock>>,
    }

    fn world() -> World {
        let http = MockHttp::new();
        let clock = Arc::new(FixedClock::new(T0));
        let kv = MemoryKv::new();
        let reconciler = Reconciler::new(kv.clone(), clock.clone(), ReconcilePolicy::default());
        World { http, clock, kv, reconciler }
    }

    impl World {
        fn probes(&self) -> Vec<EsploraProbe<MockHttp>> {
            vec![EsploraProbe::new(self.http.clone(), A), EsploraProbe::new(self.http.clone(), B)]
        }

        /// An operation whose broadcast of `txid` spending `prev:0` timed out.
        fn unknown(&self, kind: OperationKind, txid: &str) -> OutgoingOperation {
            let j = self.reconciler.journal();
            block_on(async {
                let op = j
                    .begin(
                        kind,
                        OperationSummary { destination: "dest".into(), asset_id: None, amount_sat: 1, fee_sat: 1 },
                    )
                    .await
                    .unwrap();
                j.record_signed(&op.local_id, txid, vec!["prev:0".into()], "02ab".into()).await.unwrap();
                j.record_submitting(&op.local_id).await.unwrap();
                j.record_unknown(&op.local_id, "timeout").await.unwrap()
            })
        }

        fn tx(&self, base: &str, txid: &str, status: u16) {
            self.http.on_json(HttpMethod::Get, &format!("{base}/tx/{txid}/status"), status, json!({}));
        }

        fn outspend(&self, base: &str, body: serde_json::Value) {
            self.http.on_json(HttpMethod::Get, &format!("{base}/tx/prev/outspend/0"), 200, body);
        }

        fn syncs(&self, n: u32) {
            block_on(async {
                for _ in 0..n {
                    self.reconciler.journal().record_sync(ChainId::Bitcoin).await.unwrap();
                }
            });
        }

        fn reconcile(&self) -> Vec<OutgoingOperation> {
            block_on(self.reconciler.reconcile(ChainId::Bitcoin, &self.probes(), &BTreeSet::new())).unwrap()
        }

        fn state(&self, op: &OutgoingOperation) -> OperationState {
            block_on(self.reconciler.journal().get(&op.local_id)).unwrap().unwrap().state
        }
    }

    #[test]
    fn a_txid_seen_in_a_mempool_succeeded() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        w.tx(A, "t1", 404);
        w.tx(B, "t1", 200);

        assert_eq!(w.reconcile().len(), 1);
        assert_eq!(w.state(&op), OperationState::Succeeded);
    }

    #[test]
    fn a_txid_in_the_wallet_history_succeeded() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        let history: BTreeSet<String> = ["t1".to_string()].into();
        block_on(w.reconciler.reconcile(ChainId::Bitcoin, &w.probes(), &history)).unwrap();
        assert_eq!(w.state(&op), OperationState::Succeeded);
    }

    #[test]
    fn absent_from_two_backends_with_unspent_inputs_after_the_window_and_two_syncs_is_not_sent() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        w.tx(A, "t1", 404);
        w.tx(B, "t1", 404);
        w.outspend(A, json!({"spent": false}));

        // Each condition alone is not enough.
        w.syncs(2);
        w.clock.advance(WINDOW - 1);
        assert!(w.reconcile().is_empty(), "window not over");
        assert_eq!(w.state(&op), OperationState::Unknown);

        w.clock.advance(1);
        assert_eq!(w.reconcile().len(), 1);
        assert_eq!(w.state(&op), OperationState::NotSent);
        assert!(block_on(w.reconciler.journal().blocking(ChainId::Bitcoin, SpendKind::Send)).unwrap().is_none());
    }

    #[test]
    fn one_sync_is_not_enough_to_prove_not_sent() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        w.tx(A, "t1", 404);
        w.tx(B, "t1", 404);
        w.outspend(A, json!({"spent": false}));
        w.syncs(1);
        w.clock.advance(WINDOW);
        w.reconcile();
        assert_eq!(w.state(&op), OperationState::Unknown);
    }

    #[test]
    fn an_input_spent_by_another_transaction_is_replaced() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        w.tx(A, "t1", 404);
        w.tx(B, "t1", 404);
        w.outspend(A, json!({"spent": true, "txid": "t2"}));

        w.reconcile();
        assert_eq!(w.state(&op), OperationState::Replaced);
    }

    #[test]
    fn an_input_spent_by_its_own_transaction_is_not_replaced() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        w.tx(A, "t1", 404);
        w.tx(B, "t1", 404);
        w.outspend(A, json!({"spent": true, "txid": "t1"}));
        w.syncs(2);
        w.clock.advance(WINDOW);
        w.reconcile();
        assert_eq!(w.state(&op), OperationState::Unknown);
    }

    #[test]
    fn one_backend_saying_absent_is_not_enough() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        w.tx(A, "t1", 404);
        w.http.on_error(HttpMethod::Get, &format!("{B}/tx/t1/status"), Error::Network("down".into()));
        w.outspend(A, json!({"spent": false}));
        w.syncs(5);
        w.clock.advance(WINDOW * 4);

        w.reconcile();
        assert_eq!(w.state(&op), OperationState::Unknown);
    }

    #[test]
    fn unknown_inputs_never_prove_not_sent() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        w.tx(A, "t1", 404);
        w.tx(B, "t1", 404);
        w.syncs(2);
        w.clock.advance(WINDOW);
        w.reconcile();
        assert_eq!(w.state(&op), OperationState::Unknown);
    }

    #[test]
    fn a_rebroadcast_answered_already_known_succeeded() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        w.http.on_raw(
            HttpMethod::Post,
            &format!("{A}/tx"),
            400,
            "sendrawtransaction RPC error: txn-already-in-mempool",
        );

        let probe = EsploraProbe::new(w.http.clone(), A);
        let after = block_on(w.reconciler.rebroadcast(&op.local_id, &probe)).unwrap();

        assert_eq!(after.state, OperationState::Succeeded);
        let sent = w.http.last_request().unwrap();
        assert_eq!(sent.body.as_deref(), Some(&b"02ab"[..]), "the identical signed transaction");
    }

    #[test]
    fn a_rebroadcast_accepted_is_submitted_and_a_timeout_stays_unknown() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        let probe = EsploraProbe::new(w.http.clone(), A);

        w.http.on_error(HttpMethod::Post, &format!("{A}/tx"), Error::Network("timeout".into()));
        assert_eq!(block_on(w.reconciler.rebroadcast(&op.local_id, &probe)).unwrap().state, OperationState::Unknown);

        w.http.on_raw(HttpMethod::Post, &format!("{A}/tx"), 200, "t1");
        assert_eq!(block_on(w.reconciler.rebroadcast(&op.local_id, &probe)).unwrap().state, OperationState::Submitted);
    }

    #[test]
    fn only_an_unknown_operation_is_rebroadcast() {
        let w = world();
        let op = w.unknown(OperationKind::BtcSend, "t1");
        block_on(w.reconciler.journal().record_outcome(&op.local_id, OperationState::Succeeded)).unwrap();
        let probe = EsploraProbe::new(w.http.clone(), A);
        assert!(block_on(w.reconciler.rebroadcast(&op.local_id, &probe)).is_err());
        assert!(w.http.requests().is_empty());
    }

    #[test]
    fn a_kill_after_signing_is_reconciled_after_restart() {
        let w = world();
        let j = w.reconciler.journal();
        let op = block_on(async {
            let op = j
                .begin(
                    OperationKind::BtcSend,
                    OperationSummary { destination: "d".into(), asset_id: None, amount_sat: 1, fee_sat: 1 },
                )
                .await
                .unwrap();
            j.record_signed(&op.local_id, "t9", vec!["prev:0".into()], "02".into()).await.unwrap()
        });

        // A new process over the same storage.
        let restarted = Reconciler::new(w.kv.clone(), w.clock.clone(), ReconcilePolicy::default());
        block_on(restarted.journal().recover_interrupted()).unwrap();
        w.tx(A, "t9", 200);
        let moved = block_on(restarted.reconcile(ChainId::Bitcoin, &w.probes(), &BTreeSet::new())).unwrap();

        assert_eq!(moved.len(), 1);
        assert_eq!(block_on(restarted.journal().get(&op.local_id)).unwrap().unwrap().state, OperationState::Succeeded);
    }

    #[test]
    fn a_broadcast_in_flight_and_other_wallets_are_left_alone() {
        let w = world();
        let liquid = w.unknown(OperationKind::LiquidSend, "tl");
        let j = w.reconciler.journal();
        let flight = block_on(async {
            let op = j
                .begin(
                    OperationKind::BtcSend,
                    OperationSummary { destination: "d".into(), asset_id: None, amount_sat: 1, fee_sat: 1 },
                )
                .await
                .unwrap();
            j.record_signed(&op.local_id, "tf", vec!["prev:0".into()], "02".into()).await.unwrap();
            j.record_submitting(&op.local_id).await.unwrap()
        });
        w.tx(A, "tl", 200);
        w.tx(A, "tf", 200);

        assert!(w.reconcile().is_empty());
        assert_eq!(w.state(&liquid), OperationState::Unknown);
        assert_eq!(w.state(&flight), OperationState::Submitting);
    }
}
