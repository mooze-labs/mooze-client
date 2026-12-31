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
//! While the outcome of an operation is unknown, the user must not start
//! another one of the same kind from the same wallet ([`SpendKind`]): it
//! could pay the same thing twice. Other kinds go on, and never spend its
//! coins: they stay reserved ([`OperationState::reserves_inputs`]).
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

/// What a send pays for. A Pix withdrawal is a send of DePix to the
/// deposit address of the withdrawal, and a SideShift deposit a send to the
/// deposit address of a shift: only the caller knows it is one. Bitcoin
/// sends carry a purpose only when they are a SideShift deposit.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SendPurpose {
    /// A payment the user sends.
    Payment,
    /// The DePix deposit that funds a Pix withdrawal.
    PixWithdrawal,
    /// The deposit of a SideShift shift: the USDT of a cross-chain send, or
    /// what a swap gives (BTC from the Bitcoin wallet, USDT or DePix from
    /// the Liquid wallet).
    CrossChain,
}

/// A kind of new spend, as an operation with an unknown outcome blocks it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum SpendKind {
    /// A send of any asset, and a fee bump, which replaces a send.
    Send,
    /// The deposit of a Pix withdrawal.
    PixWithdrawal,
    /// The deposit of a SideShift shift: a cross-chain send or a swap.
    CrossChain,
    /// A SideSwap asset swap.
    Swap,
    /// The Bitcoin deposit of a peg-in.
    PegIn,
    /// The Liquid deposit of a peg-out.
    PegOut,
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

    /// The operation may or may not be on the network. While it lasts, it
    /// blocks new spends of its kind from its wallet
    /// ([`OutgoingOperation::blocks`]).
    pub fn outcome_unknown(self) -> bool {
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

/// A blinded output of a Liquid transaction and the factors that open it.
/// Not secret, but private: whoever has them sees the amount.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BlindedOutput {
    pub vout: u32,
    pub amount_sat: u64,
    pub asset_id: String,
    pub amount_blinder: String,
    pub asset_blinder: String,
}

/// One journal record.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OutgoingOperation {
    pub local_id: String,
    pub kind: OperationKind,
    /// What a Liquid send pays for. `None` for the other kinds, and for a
    /// Liquid send journaled before the journal told the two apart.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub purpose: Option<SendPurpose>,
    pub created_at_ms: u64,
    pub summary: OperationSummary,
    pub state: OperationState,
    pub txid: Option<String>,
    /// Spent outpoints, as `txid:vout`.
    pub inputs: Vec<String>,
    /// The signed transaction, hex. Not secret, but private: it stays in
    /// the app's own storage.
    pub raw_signed_tx: Option<String>,
    /// The output of the recipient of a Liquid send, for the explorer link
    /// that shows its amount. `None` for a send journaled before the app
    /// kept it: nothing can recover it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub receiver: Option<BlindedOutput>,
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

impl OutgoingOperation {
    /// The kinds of new spend from its wallet that the operation blocks
    /// while its outcome is unknown: those that could pay the same thing
    /// twice. None once the outcome is known.
    pub fn blocks(&self) -> &'static [SpendKind] {
        if !self.state.outcome_unknown() {
            return &[];
        }
        match (self.kind, self.purpose) {
            (OperationKind::BtcSend, Some(SendPurpose::CrossChain)) => &[SpendKind::CrossChain],
            (OperationKind::BtcSend | OperationKind::BtcFeeBump, _) => &[SpendKind::Send],
            (OperationKind::LiquidSend, Some(SendPurpose::Payment)) => &[SpendKind::Send],
            (OperationKind::LiquidSend, Some(SendPurpose::PixWithdrawal)) => &[SpendKind::PixWithdrawal],
            (OperationKind::LiquidSend, Some(SendPurpose::CrossChain)) => &[SpendKind::CrossChain],
            // Journaled before the journal told them apart: it is either.
            (OperationKind::LiquidSend, None) => &[SpendKind::Send, SpendKind::PixWithdrawal],
            (OperationKind::AssetSwap, _) => &[SpendKind::Swap],
            (OperationKind::PegIn, _) => &[SpendKind::PegIn],
            (OperationKind::PegOut, _) => &[SpendKind::PegOut],
        }
    }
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
    /// creation time. A Liquid send is a payment: see
    /// [`Self::begin_liquid_send`].
    pub async fn begin(&self, kind: OperationKind, summary: OperationSummary) -> Result<OutgoingOperation> {
        let purpose = (kind == OperationKind::LiquidSend).then_some(SendPurpose::Payment);
        self.start(kind, purpose, summary).await
    }

    /// Records a new Bitcoin send that pays for `purpose`, before anything
    /// is signed.
    pub async fn begin_btc_send(&self, purpose: SendPurpose, summary: OperationSummary) -> Result<OutgoingOperation> {
        self.start(OperationKind::BtcSend, Some(purpose), summary).await
    }

    /// Records a new Liquid send that pays for `purpose`, before anything
    /// is signed.
    pub async fn begin_liquid_send(
        &self,
        purpose: SendPurpose,
        summary: OperationSummary,
    ) -> Result<OutgoingOperation> {
        self.start(OperationKind::LiquidSend, Some(purpose), summary).await
    }

    async fn start(
        &self,
        kind: OperationKind,
        purpose: Option<SendPurpose>,
        summary: OperationSummary,
    ) -> Result<OutgoingOperation> {
        let now = self.clock.now_ms();
        let salt: u64 = bdk_wallet::bitcoin::secp256k1::rand::random();
        let op = OutgoingOperation {
            local_id: format!("{now:013}-{salt:016x}"),
            kind,
            purpose,
            created_at_ms: now,
            summary,
            state: OperationState::Preparing,
            txid: None,
            inputs: Vec::new(),
            raw_signed_tx: None,
            receiver: None,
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

    /// Every record that decodes, oldest first.
    ///
    /// A record that does not decode is skipped, and a copy is set aside
    /// under `quarantine/ops/` for support (see `store::quarantine`); the
    /// record stays in place, as a newer app version may read it.
    /// [`Self::unreadable`] names it. Nobody can tell which coins it spent
    /// or whether it reached the network, but it stops no spend: holding
    /// every spend of both wallets for good, with no way out in the app,
    /// would leave the user's funds stuck. The host tells the user instead.
    pub async fn list(&self) -> Result<Vec<OutgoingOperation>> {
        Ok(list_json(&self.kv, OPERATIONS_PREFIX).await?.into_iter().map(|(_, op)| op).collect())
    }

    /// The keys of the records that do not decode, in key order. See
    /// [`Self::list`].
    pub async fn unreadable(&self) -> Result<Vec<String>> {
        Ok(scan_json::<_, OutgoingOperation>(&self.kv, OPERATIONS_PREFIX).await?.unreadable)
    }

    /// The records the reconciler still has to settle, oldest first.
    pub async fn open(&self) -> Result<Vec<OutgoingOperation>> {
        Ok(self.list().await?.into_iter().filter(|op| op.state.needs_reconcile()).collect())
    }

    /// The oldest operation that blocks a new `kind` spend from `wallet`,
    /// if any (see [`OutgoingOperation::blocks`]).
    pub async fn blocking(&self, wallet: ChainId, kind: SpendKind) -> Result<Option<OutgoingOperation>> {
        Ok(self.list().await?.into_iter().find(|op| op.kind.wallet() == wallet && op.blocks().contains(&kind)))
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

    /// The output of the recipient, known only while the send is built.
    pub async fn record_receiver(&self, local_id: &str, receiver: BlindedOutput) -> Result<OutgoingOperation> {
        let mut op = self.load(local_id).await?;
        op.receiver = Some(receiver);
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
        for op in self.list().await? {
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
            assert!(!from.needs_reconcile() && !from.outcome_unknown());
        }
    }

    #[test]
    fn only_a_possible_double_spend_has_an_unknown_outcome() {
        let unknown: Vec<_> = ALL.into_iter().filter(|s| s.outcome_unknown()).collect();
        assert_eq!(unknown, vec![Signed, Submitting, Unknown]);
    }

    /// An operation of `kind` (a Liquid send for `purpose`) whose broadcast
    /// timed out.
    async fn unknown(
        j: &OperationJournal<MemoryKv, Arc<FixedClock>>,
        kind: OperationKind,
        purpose: Option<SendPurpose>,
    ) -> OutgoingOperation {
        let op = match purpose {
            Some(purpose) => j.begin_liquid_send(purpose, summary()).await.unwrap(),
            None => j.begin(kind, summary()).await.unwrap(),
        };
        j.record_signed(&op.local_id, "t", vec!["p:0".into()], "00".into()).await.unwrap();
        j.record_submitting(&op.local_id).await.unwrap();
        j.record_unknown(&op.local_id, "timeout").await.unwrap()
    }

    // An unknown outcome blocks a new operation of its own kind, never of
    // another: the user can still move the rest of the funds.
    #[test]
    fn an_unknown_outcome_blocks_only_its_own_kind() {
        use SpendKind as K;
        let cases = [
            (OperationKind::BtcSend, None, K::Send),
            (OperationKind::BtcFeeBump, None, K::Send),
            (OperationKind::PegIn, None, K::PegIn),
            (OperationKind::LiquidSend, Some(SendPurpose::Payment), K::Send),
            (OperationKind::LiquidSend, Some(SendPurpose::PixWithdrawal), K::PixWithdrawal),
            (OperationKind::LiquidSend, Some(SendPurpose::CrossChain), K::CrossChain),
            (OperationKind::AssetSwap, None, K::Swap),
            (OperationKind::PegOut, None, K::PegOut),
        ];
        for (kind, purpose, blocked) in cases {
            let (j, _, _) = journal();
            block_on(async {
                let op = unknown(&j, kind, purpose).await;
                assert_eq!(op.blocks(), [blocked], "{kind:?} {purpose:?}");
                for wallet in [ChainId::Bitcoin, ChainId::Liquid] {
                    for spend in [K::Send, K::PixWithdrawal, K::CrossChain, K::Swap, K::PegIn, K::PegOut] {
                        let found = j.blocking(wallet, spend).await.unwrap().map(|o| o.local_id);
                        let expected = (wallet == kind.wallet() && spend == blocked).then(|| op.local_id.clone());
                        assert_eq!(found, expected, "{kind:?} {purpose:?} -> {wallet:?} {spend:?}");
                    }
                }
            });
        }
    }

    #[test]
    fn an_operation_with_a_known_outcome_blocks_nothing() {
        let (j, _, _) = journal();
        block_on(async {
            let op = j.begin(OperationKind::LiquidSend, summary()).await.unwrap();
            assert_eq!((op.purpose, op.blocks()), (Some(SendPurpose::Payment), &[][..]));
            j.record_signed(&op.local_id, "t", vec!["p:0".into()], "00".into()).await.unwrap();
            let signed = j.blocking(ChainId::Liquid, SpendKind::Send).await.unwrap();
            assert_eq!(signed.map(|o| o.local_id), Some(op.local_id.clone()));
            j.record_submitting(&op.local_id).await.unwrap();
            let submitted = j.record_submitted(&op.local_id).await.unwrap();
            for state in ALL.into_iter().filter(|s| !s.outcome_unknown()) {
                let known = OutgoingOperation { state, ..submitted.clone() };
                assert!(known.blocks().is_empty(), "{state:?}");
            }
        });
    }

    // Only a Liquid send carries a purpose, so a record of another kind
    // writes the same JSON as before, and an older app reads a Pix
    // withdrawal as a Liquid send: serde skips a field it does not know.
    #[test]
    fn only_a_liquid_send_writes_its_purpose() {
        let (j, _, _) = journal();
        block_on(async {
            let json = |op: &OutgoingOperation| serde_json::to_value(op).unwrap();
            let btc = j.begin(OperationKind::BtcSend, summary()).await.unwrap();
            assert!(json(&btc).get("purpose").is_none());
            let swap = j.begin(OperationKind::AssetSwap, summary()).await.unwrap();
            assert!(json(&swap).get("purpose").is_none());
            let send = j.begin(OperationKind::LiquidSend, summary()).await.unwrap();
            assert_eq!(json(&send)["purpose"], "payment");
            let pix = j.begin_liquid_send(SendPurpose::PixWithdrawal, summary()).await.unwrap();
            assert_eq!((pix.kind, json(&pix)["purpose"].as_str()), (OperationKind::LiquidSend, Some("pix_withdrawal")));
            assert_eq!(j.get(&pix.local_id).await.unwrap().unwrap().purpose, Some(SendPurpose::PixWithdrawal));
            let cross = j.begin_liquid_send(SendPurpose::CrossChain, summary()).await.unwrap();
            assert_eq!(json(&cross)["purpose"], "cross_chain");
            assert_eq!(j.get(&cross.local_id).await.unwrap().unwrap().purpose, Some(SendPurpose::CrossChain));
        });
    }

    // Records written before the gate went by kind still read. A Liquid
    // send of then may have been a Pix withdrawal: it blocks both.
    #[test]
    fn a_record_written_before_the_kinds_still_reads_and_blocks_its_kind() {
        use SpendKind as K;
        let (j, kv, _) = journal();
        block_on(async {
            let cases = [
                (OperationKind::LiquidSend, &[K::Send, K::PixWithdrawal][..]),
                (OperationKind::BtcSend, &[K::Send][..]),
                (OperationKind::AssetSwap, &[K::Swap][..]),
                (OperationKind::PegOut, &[K::PegOut][..]),
            ];
            for (kind, blocks) in cases {
                let op = unknown(&j, kind, None).await;
                let mut json = serde_json::to_value(&op).unwrap();
                json.as_object_mut().unwrap().remove("purpose");
                let key = format!("{OPERATIONS_PREFIX}{}", op.local_id);
                kv.put(&key, serde_json::to_vec(&json).unwrap()).await.unwrap();

                let old = j.get(&op.local_id).await.unwrap().unwrap();
                assert_eq!((old.purpose, old.blocks()), (None, blocks), "{kind:?}");
                j.record_outcome(&op.local_id, NotSent).await.unwrap();
            }
            assert!(j.unreadable().await.unwrap().is_empty());
        });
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
    fn the_gate_follows_the_funding_wallet_and_opens_on_the_outcome() {
        let (j, _, _) = journal();
        block_on(async {
            assert!(j.blocking(ChainId::Liquid, SpendKind::Swap).await.unwrap().is_none());
            let swap = j.begin(OperationKind::AssetSwap, summary()).await.unwrap();
            j.record_signed(&swap.local_id, "t", vec![], "00".into()).await.unwrap();
            j.record_submitting(&swap.local_id).await.unwrap();
            j.record_unknown(&swap.local_id, "timeout").await.unwrap();

            assert_eq!(j.blocking(ChainId::Liquid, SpendKind::Swap).await.unwrap().unwrap().local_id, swap.local_id);
            assert!(j.blocking(ChainId::Bitcoin, SpendKind::Swap).await.unwrap().is_none());

            j.record_outcome(&swap.local_id, NotSent).await.unwrap();
            assert!(j.blocking(ChainId::Liquid, SpendKind::Swap).await.unwrap().is_none());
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
            assert!(!Succeeded.needs_reconcile() && !Succeeded.outcome_unknown() && !Succeeded.reserves_inputs());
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

    // An unreadable record stops no spend: holding every spend of both
    // wallets for good would leave the funds stuck with no way out. It is
    // named for the host, and copied aside for support.
    #[test]
    fn an_unreadable_record_blocks_nothing_and_is_named() {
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

            // Every path goes on with the readable records.
            let ids = |ops: Vec<OutgoingOperation>| ops.into_iter().map(|o| o.local_id).collect::<Vec<_>>();
            assert_eq!(ids(j.list().await.unwrap()), [open.local_id.clone(), settled.local_id.clone()]);
            assert_eq!(ids(j.open().await.unwrap()), std::slice::from_ref(&open.local_id));
            j.record_sync(ChainId::Liquid).await.unwrap();
            assert_eq!(j.get(&open.local_id).await.unwrap().unwrap().syncs_since_attempt, 1);
            assert!(j.recover_interrupted().await.unwrap().is_empty());

            // Only the readable unknown send blocks, and only sends.
            let sends = j.blocking(ChainId::Liquid, SpendKind::Send).await.unwrap();
            assert_eq!(sends.map(|o| o.local_id), Some(open.local_id));
            for kind in [SpendKind::Send, SpendKind::PegIn] {
                assert!(j.blocking(ChainId::Bitcoin, kind).await.unwrap().is_none(), "{kind:?}");
            }
            assert!(j.blocking(ChainId::Liquid, SpendKind::Swap).await.unwrap().is_none());
            assert_eq!(j.unreadable().await.unwrap(), [BROKEN]);

            // Kept in place, and copied aside.
            assert_eq!(kv.get(BROKEN).await.unwrap().unwrap(), br#"{"kind":"btc_send","state":"#);
            let copies = crate::store::quarantine::quarantined(&kv).await.unwrap();
            assert_eq!(copies.iter().map(|c| c.key.as_str()).collect::<Vec<_>>(), [BROKEN]);

            kv.delete(BROKEN).await.unwrap();
            assert!(j.unreadable().await.unwrap().is_empty());
        });
    }
}
