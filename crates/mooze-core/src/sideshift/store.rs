//! Cross-chain transfers over [`KvStore`].
//!
//! One JSON record per transfer at `sideshift/<wallet_id>/<id>`, where `id`
//! is the Mooze id of the shift. A send is recorded before the wallet signs
//! anything for it, so a restart always finds the deposit to follow.
//!
//! The record keeps the last shift the backend returned, merged so that it
//! never moves back ([`merge_shift`]). Its JSON keeps the direction with the
//! network only, and the coin beside it: a record written before USDC
//! existed has no `coin` and reads as USDT. The SideShift order reference
//! (`provider_id`, `order_url`) is never stored here, in plain: anyone with
//! it can open the order. The id goes to the encrypted store
//! ([`super::order_ref`]).
//!
//! Two kinds of transfer share the store and the tracker ([`TransferKind`]):
//! a send of USDT-Liquid to another network, and a swap between the
//! wallet's Bitcoin and Liquid wallets ([`SwapPair`]). A swap is stored with
//! the direction `swap` and its pair in place of the network; a build older
//! than the swaps cannot read it and sets it aside.
//!
//! The app does not receive from other networks. A receive, recorded by a
//! test build before the receive was dropped, still decodes but is left out
//! of [`SideshiftStore::get`] and [`SideshiftStore::list`], so it is neither
//! shown nor tracked. It is no corrupt record: it is not quarantined.

use std::fmt;

use serde::{Deserialize, Serialize};

use super::entities::{ShiftStatus, ShiftType, SideshiftShift};
use super::networks::{StableAsset, StableCoin, StableNetwork};
use super::rules::{parse_rfc3339_ms, phase_of, TransferPhase};
use super::swap::{SwapAsset, SwapPair};
use crate::ports::KvStore;
use crate::store::json::{get_json, list_json, put_json};
use crate::{Error, Result};

/// Key prefix of the transfer records, under every wallet id.
pub const SIDESHIFT_PREFIX: &str = "sideshift/";

/// Longest wallet id or transfer id a key takes.
const MAX_SEGMENT_LEN: usize = 128;

/// Rank of a status on the way to its end. An observation of a lower rank
/// than the stored one is older than it, and is ignored.
///
/// `expired` sits between `waiting` and `pending`: a deposit that arrives
/// late still moves the shift on. The refund branch can start from any
/// state before the settlement: `refund` shares the rank of `settling`.
pub fn progress_rank(status: ShiftStatus) -> u8 {
    match status {
        ShiftStatus::Creating | ShiftStatus::Uncertain => 0,
        ShiftStatus::Waiting => 10,
        ShiftStatus::Expired => 15,
        ShiftStatus::Pending => 20,
        ShiftStatus::Processing | ShiftStatus::Review | ShiftStatus::Multiple | ShiftStatus::Unknown => 30,
        ShiftStatus::Settling | ShiftStatus::Refund => 40,
        ShiftStatus::Refunding => 45,
        ShiftStatus::Settled | ShiftStatus::Refunded | ShiftStatus::Rejected => 50,
    }
}

/// Merges a new observation of a shift into the stored one. `None` when it
/// changes nothing: another shift, a stored final status, an older status
/// (see [`progress_rank`]), or the same content.
///
/// What was checked before the shift was funded or shown keeps its stored
/// value whatever a later reply says: type, pair, addresses, memos, the
/// exact amount of a fixed shift. A deposit address may only go away, when
/// SideShift releases it; it never changes. A refund address, once known,
/// never changes either. No known value is lost to a reply without it.
pub fn merge_shift(current: &SideshiftShift, next: SideshiftShift) -> Option<SideshiftShift> {
    if next.id != current.id || current.status.is_final() || progress_rank(next.status) < progress_rank(current.status)
    {
        return None;
    }
    let keep = |old: &Option<String>, new: Option<String>| new.or_else(|| old.clone());
    let (refund_address, refund_memo) = match &current.refund_address {
        Some(_) => (current.refund_address.clone(), current.refund_memo.clone()),
        None => (next.refund_address, next.refund_memo),
    };
    let deposit_amount = match current.shift_type {
        ShiftType::Fixed => current.deposit_amount.clone(),
        ShiftType::Variable => keep(&current.deposit_amount, next.deposit_amount),
    };
    let merged = SideshiftShift {
        id: current.id.clone(),
        provider_id: None,
        shift_type: current.shift_type,
        status: next.status,
        quote_id: current.quote_id.clone(),
        deposit_coin: current.deposit_coin.clone(),
        deposit_network: current.deposit_network.clone(),
        settle_coin: current.settle_coin.clone(),
        settle_network: current.settle_network.clone(),
        settle_address: current.settle_address.clone(),
        settle_memo: current.settle_memo.clone(),
        refund_address,
        refund_memo,
        deposit_address: next.deposit_address.and_then(|_| current.deposit_address.clone()),
        deposit_memo: current.deposit_memo.clone(),
        deposit_min: keep(&current.deposit_min, next.deposit_min),
        deposit_max: keep(&current.deposit_max, next.deposit_max),
        deposit_amount,
        settle_amount: keep(&current.settle_amount, next.settle_amount),
        rate: keep(&current.rate, next.rate),
        settle_coin_network_fee: keep(&current.settle_coin_network_fee, next.settle_coin_network_fee),
        network_fee_usd: keep(&current.network_fee_usd, next.network_fee_usd),
        issue: next.issue,
        failure_code: next.failure_code,
        expires_at: keep(&current.expires_at, next.expires_at),
        deposit_hash: keep(&current.deposit_hash, next.deposit_hash),
        settle_hash: keep(&current.settle_hash, next.settle_hash),
        deposit_received_at: keep(&current.deposit_received_at, next.deposit_received_at),
        deposits: next.deposits.or_else(|| current.deposits.clone()),
        order_url: None,
        created_at: current.created_at.clone(),
        updated_at: next.updated_at,
    };
    // A reply that only moved `updated_at` changes nothing the user sees.
    let unchanged = SideshiftShift { updated_at: current.updated_at.clone(), ..merged.clone() }
        == without_order_reference(current.clone());
    (!unchanged).then_some(merged)
}

/// The shift without the SideShift order reference.
fn without_order_reference(mut shift: SideshiftShift) -> SideshiftShift {
    shift.provider_id = None;
    shift.order_url = None;
    shift
}

/// The reason of a review to keep, now that `shift` was seen: its `issue`,
/// or the one `kept` when it has none. An `issue` that asks for a refund
/// address says how the review ended, not why it started, so it never takes
/// the place of a reason.
fn kept_issue(kept: Option<String>, shift: &SideshiftShift) -> Option<String> {
    let seen = shift.issue.clone().filter(|issue| !issue.trim().is_empty());
    let asks_for_address = seen.as_deref().is_some_and(|issue| issue.to_ascii_lowercase().contains("refund"));
    if asks_for_address {
        return kept.or(seen);
    }
    seen.or(kept)
}

/// What a transfer does.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TransferKind {
    /// USDT-Liquid sent as `to`, a stablecoin on another network.
    Send { to: StableAsset },
    /// A swap between the wallet's Bitcoin and Liquid wallets.
    Swap { pair: SwapPair },
}

impl From<StableAsset> for TransferKind {
    fn from(to: StableAsset) -> Self {
        Self::Send { to }
    }
}

impl From<SwapPair> for TransferKind {
    fn from(pair: SwapPair) -> Self {
        Self::Swap { pair }
    }
}

/// One stored transfer: a send or a swap.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "StoredRecord", into = "StoredRecord")]
pub struct TransferRecord {
    /// Mooze id of the shift.
    pub id: String,
    pub wallet_id: String,
    pub kind: TransferKind,
    /// Where the shift settles: the external destination of a send, the
    /// wallet's own address on the chain of arrival of a swap.
    pub counterparty_address: String,
    /// Where SideShift returns the deposit: the wallet's own address on the
    /// chain the deposit leaves (Liquid for a send).
    pub refund_address: Option<String>,
    /// The base units the wallet pays: USDT-Liquid for a send, the
    /// deposited asset for a swap (8 decimals each).
    pub deposit_units: Option<u64>,
    /// Journal record of the funding.
    pub funding_op_id: Option<String>,
    pub funding_txid: Option<String>,
    /// Last shift seen, merged by [`merge_shift`].
    pub shift: SideshiftShift,
    /// Why SideShift stopped the shift to review it, in its words. Kept for
    /// good: SideShift drops the `issue` of the shift once the review ends.
    /// See [`Self::issue`].
    pub review_issue: Option<String>,
    /// [`phase_of`] the stored shift.
    pub phase: TransferPhase,
    pub created_at_ms: u64,
    pub updated_at_ms: u64,
}

/// Direction as stored: the network on the other side, without the coin,
/// or the pair of a swap. A receive is only read, to leave it out (see the
/// module documentation).
#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(tag = "direction", content = "network", rename_all = "snake_case")]
enum StoredDirection {
    Send { to: StableNetwork },
    Receive { from: StableNetwork },
    Swap { from: SwapAsset, to: SwapAsset },
}

/// A stored record the app does not offer: a receive from another network,
/// or a swap of a pair outside [`SwapPair::ALL`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
#[error("a receive from another network is no transfer of the app")]
pub struct NotASend;

/// JSON form of [`TransferRecord`]. The fields keep the names and the order
/// of the first version; `coin` came with USDC.
#[derive(Serialize, Deserialize)]
struct StoredRecord {
    id: String,
    wallet_id: String,
    direction: StoredDirection,
    /// Coin on the other side of a send. Absent before USDC (USDT), and
    /// for a swap.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    coin: Option<StableCoin>,
    counterparty_address: String,
    refund_address: Option<String>,
    deposit_units: Option<u64>,
    #[serde(default)]
    funding_op_id: Option<String>,
    #[serde(default)]
    funding_txid: Option<String>,
    shift: SideshiftShift,
    /// Absent before the reason was kept, and without a review.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    review_issue: Option<String>,
    phase: TransferPhase,
    created_at_ms: u64,
    updated_at_ms: u64,
}

impl TryFrom<StoredRecord> for TransferRecord {
    type Error = NotASend;

    fn try_from(r: StoredRecord) -> std::result::Result<Self, NotASend> {
        let kind = match r.direction {
            StoredDirection::Send { to } => TransferKind::Send { to: StableAsset::new(r.coin.unwrap_or_default(), to) },
            StoredDirection::Swap { from, to } => TransferKind::Swap { pair: SwapPair::new(from, to).ok_or(NotASend)? },
            StoredDirection::Receive { .. } => return Err(NotASend),
        };
        Ok(Self {
            id: r.id,
            wallet_id: r.wallet_id,
            kind,
            counterparty_address: r.counterparty_address,
            refund_address: r.refund_address,
            deposit_units: r.deposit_units,
            funding_op_id: r.funding_op_id,
            funding_txid: r.funding_txid,
            review_issue: kept_issue(r.review_issue, &r.shift),
            shift: r.shift,
            phase: r.phase,
            created_at_ms: r.created_at_ms,
            updated_at_ms: r.updated_at_ms,
        })
    }
}

impl From<TransferRecord> for StoredRecord {
    fn from(r: TransferRecord) -> Self {
        let (direction, coin) = match r.kind {
            TransferKind::Send { to } => (StoredDirection::Send { to: to.network }, Some(to.coin)),
            TransferKind::Swap { pair } => (StoredDirection::Swap { from: pair.from, to: pair.to }, None),
        };
        Self {
            id: r.id,
            wallet_id: r.wallet_id,
            direction,
            coin,
            counterparty_address: r.counterparty_address,
            refund_address: r.refund_address,
            deposit_units: r.deposit_units,
            funding_op_id: r.funding_op_id,
            funding_txid: r.funding_txid,
            shift: r.shift,
            review_issue: r.review_issue,
            phase: r.phase,
            created_at_ms: r.created_at_ms,
            updated_at_ms: r.updated_at_ms,
        }
    }
}

impl fmt::Debug for TransferRecord {
    // Addresses stay out of logs.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TransferRecord")
            .field("id", &self.id)
            .field("kind", &self.kind)
            .field("phase", &self.phase)
            .field("deposit_units", &self.deposit_units)
            .field("funding_txid", &self.funding_txid)
            .field("shift", &self.shift)
            .field("created_at_ms", &self.created_at_ms)
            .field("updated_at_ms", &self.updated_at_ms)
            .finish_non_exhaustive()
    }
}

impl TransferRecord {
    /// A new record of a verified shift, at `now_ms`: a send to a
    /// [`StableAsset`], or a swap of a [`SwapPair`].
    pub fn new(
        wallet_id: impl Into<String>,
        kind: impl Into<TransferKind>,
        counterparty_address: impl Into<String>,
        refund_address: Option<String>,
        deposit_units: Option<u64>,
        shift: SideshiftShift,
        now_ms: u64,
    ) -> Self {
        let shift = without_order_reference(shift);
        Self {
            id: shift.id.clone(),
            wallet_id: wallet_id.into(),
            kind: kind.into(),
            counterparty_address: counterparty_address.into(),
            refund_address,
            deposit_units,
            funding_op_id: None,
            funding_txid: None,
            review_issue: kept_issue(None, &shift),
            phase: phase_of(&shift),
            shift,
            created_at_ms: now_ms,
            updated_at_ms: now_ms,
        }
    }

    /// The destination of a send. `None` for a swap.
    pub fn send_to(&self) -> Option<StableAsset> {
        match self.kind {
            TransferKind::Send { to } => Some(to),
            TransferKind::Swap { .. } => None,
        }
    }

    /// The pair of a swap. `None` for a send.
    pub fn swap_pair(&self) -> Option<SwapPair> {
        match self.kind {
            TransferKind::Swap { pair } => Some(pair),
            TransferKind::Send { .. } => None,
        }
    }

    /// No later status can change the outcome.
    pub fn is_final(&self) -> bool {
        self.shift.status.is_final()
    }

    /// The problem SideShift reports, in its words. Once the deposit is on
    /// its way back, the reason of the review that led to it.
    pub fn issue(&self) -> Option<&str> {
        match self.phase {
            TransferPhase::Refunding | TransferPhase::Refunded => self.review_issue.as_deref(),
            _ => self.shift.issue.as_deref(),
        }
    }

    /// `expires_at` of the shift, in ms.
    pub fn expires_at_ms(&self) -> Option<u64> {
        self.shift.expires_at.as_deref().and_then(parse_rfc3339_ms)
    }

    /// Replaces the shift with a merged one.
    fn set_shift(&mut self, shift: SideshiftShift, now_ms: u64) {
        let shift = without_order_reference(shift);
        if shift.refund_address.is_some() {
            self.refund_address = shift.refund_address.clone();
        }
        self.review_issue = kept_issue(self.review_issue.take(), &shift);
        self.phase = phase_of(&shift);
        self.shift = shift;
        self.updated_at_ms = now_ms;
    }
}

/// What [`SideshiftStore::apply`] did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Applied {
    /// The record as stored now.
    pub record: TransferRecord,
    /// False when the observation was older or brought nothing new.
    pub changed: bool,
}

/// The transfers of one wallet.
#[derive(Debug, Clone)]
pub struct SideshiftStore<K> {
    kv: K,
    wallet_id: String,
}

/// A wallet or transfer id as one key segment: a slash would reach the
/// records of another wallet.
pub(super) fn segment<'a>(kind: &str, value: &'a str) -> Result<&'a str> {
    if value.is_empty() || value.len() > MAX_SEGMENT_LEN || value.contains('/') {
        return Err(Error::invalid(format!("invalid {kind} for a transfer record")));
    }
    Ok(value)
}

impl<K: KvStore> SideshiftStore<K> {
    /// Store of `wallet_id`.
    pub fn new(kv: K, wallet_id: impl Into<String>) -> Self {
        Self { kv, wallet_id: wallet_id.into() }
    }

    /// The wallet id.
    pub fn wallet_id(&self) -> &str {
        &self.wallet_id
    }

    /// Fails when the wallet id cannot be a key segment. Check it before
    /// creating anything the store must then hold.
    pub fn check_wallet_id(&self) -> Result<()> {
        self.prefix().map(|_| ())
    }

    fn prefix(&self) -> Result<String> {
        Ok(format!("{SIDESHIFT_PREFIX}{}/", segment("wallet id", &self.wallet_id)?))
    }

    fn key(&self, id: &str) -> Result<String> {
        Ok(format!("{}{}", self.prefix()?, segment("transfer id", id)?))
    }

    /// One record. `None` for a receive (see the module documentation).
    pub async fn get(&self, id: &str) -> Result<Option<TransferRecord>> {
        let stored: Option<StoredRecord> = get_json(&self.kv, &self.key(id)?).await?;
        Ok(stored.and_then(|r| TransferRecord::try_from(r).ok()))
    }

    async fn put(&self, record: &TransferRecord) -> Result<()> {
        put_json(&self.kv, &self.key(&record.id)?, record).await
    }

    /// Stores a new record. Idempotent: a record with the same id stays as
    /// it is and is returned.
    pub async fn create(&self, record: TransferRecord) -> Result<TransferRecord> {
        if record.wallet_id != self.wallet_id {
            return Err(Error::invalid("the transfer belongs to another wallet"));
        }
        if let Some(existing) = self.get(&record.id).await? {
            return Ok(existing);
        }
        let record = TransferRecord { shift: without_order_reference(record.shift.clone()), ..record };
        self.put(&record).await?;
        Ok(record)
    }

    /// Merges a new observation of a stored shift ([`merge_shift`]).
    /// `None` when no record has its id.
    pub async fn apply(&self, shift: SideshiftShift, now_ms: u64) -> Result<Option<Applied>> {
        let Some(mut record) = self.get(&shift.id).await? else { return Ok(None) };
        let Some(merged) = merge_shift(&record.shift, shift) else {
            return Ok(Some(Applied { record, changed: false }));
        };
        record.set_shift(merged, now_ms);
        self.put(&record).await?;
        Ok(Some(Applied { record, changed: true }))
    }

    /// Notes the Liquid funding of a send. A funding already noted stays:
    /// a shift is funded once. `None` when no record has this id.
    pub async fn record_funding(
        &self,
        id: &str,
        op_id: Option<&str>,
        txid: &str,
        now_ms: u64,
    ) -> Result<Option<TransferRecord>> {
        let Some(mut record) = self.get(id).await? else { return Ok(None) };
        if record.funding_txid.is_some() {
            return Ok(Some(record));
        }
        record.funding_txid = Some(txid.to_owned());
        record.funding_op_id = op_id.map(str::to_owned);
        record.updated_at_ms = now_ms;
        self.put(&record).await?;
        Ok(Some(record))
    }

    /// Every record that decodes, most recent first. A record that does
    /// not is skipped and set aside (see `store::quarantine`); a receive is
    /// skipped and stays where it is (see the module documentation).
    pub async fn list(&self) -> Result<Vec<TransferRecord>> {
        let stored: Vec<(String, StoredRecord)> = list_json(&self.kv, &self.prefix()?).await?;
        let mut out: Vec<TransferRecord> =
            stored.into_iter().filter_map(|(_, rec)| TransferRecord::try_from(rec).ok()).collect();
        out.sort_by(|a, b| b.created_at_ms.cmp(&a.created_at_ms).then_with(|| b.id.cmp(&a.id)));
        Ok(out)
    }

    /// Records whose outcome can still change, most recent first.
    pub async fn active(&self) -> Result<Vec<TransferRecord>> {
        Ok(self.list().await?.into_iter().filter(|r| !r.is_final()).collect())
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
pub(crate) mod tests {
    use serde_json::{json, Value};

    use super::*;
    use crate::sideshift::entities::tests::shift_json;
    use crate::testing::{block_on, MemoryKv};

    pub(crate) const ID: &str = "6f1c3a4e-1b2c-4d5e-8f90-123456789abc";

    /// The fixture shift with `patch` applied.
    pub(crate) fn shift_with(patch: Value) -> SideshiftShift {
        let mut raw = shift_json();
        for (k, v) in patch.as_object().unwrap() {
            raw[k] = v.clone();
        }
        serde_json::from_value(raw).unwrap()
    }

    pub(crate) fn send_record(id: &str, now_ms: u64) -> TransferRecord {
        TransferRecord::new(
            "w1",
            StableAsset::usdt(StableNetwork::Tron),
            "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t",
            Some("lq1-refund".into()),
            Some(10_050_000_000),
            shift_with(json!({"id": id})),
            now_ms,
        )
    }

    fn store(kv: &MemoryKv) -> SideshiftStore<MemoryKv> {
        SideshiftStore::new(kv.clone(), "w1")
    }

    #[test]
    fn create_is_idempotent_and_never_stores_the_order_reference() {
        let kv = MemoryKv::new();
        let s = store(&kv);
        block_on(async {
            let first = s.create(send_record(ID, 1_000)).await.unwrap();
            assert_eq!(first.phase, TransferPhase::AwaitingDeposit);
            let mut other = send_record(ID, 2_000);
            other.deposit_units = Some(1);
            assert_eq!(s.create(other).await.unwrap(), first, "the first record stays");
            assert_eq!(s.get(ID).await.unwrap().unwrap().deposit_units, Some(10_050_000_000));

            let raw = String::from_utf8(kv.get(&format!("sideshift/w1/{ID}")).await.unwrap().unwrap()).unwrap();
            assert!(!raw.contains("c3a4e1b2c4d5"), "{raw}");
            assert!(!raw.contains("sideshift.ai/orders"), "{raw}");
            let debug = format!("{first:?}");
            assert!(!debug.contains("TR7NHq") && !debug.contains("lq1-"), "{debug}");
        });
    }

    #[test]
    fn a_record_keeps_its_coin_and_one_without_it_is_usdt() {
        let kv = MemoryKv::new();
        let s = store(&kv);
        block_on(async {
            let base = StableAsset::usdc(StableNetwork::Base);
            let usdc = TransferRecord { kind: base.into(), ..send_record("u", 1_000) };
            assert_eq!((usdc.send_to(), usdc.swap_pair()), (Some(base), None));
            s.create(usdc.clone()).await.unwrap();
            let raw: Value = serde_json::from_slice(&kv.get("sideshift/w1/u").await.unwrap().unwrap()).unwrap();
            assert_eq!(raw["direction"], json!({"direction": "send", "network": {"to": "base"}}));
            assert_eq!(raw["coin"], "usdc");
            assert_eq!(s.get("u").await.unwrap().unwrap(), usdc);

            // A record of the first version has no coin: USDT.
            let mut v1 = raw;
            v1.as_object_mut().unwrap().remove("coin");
            v1["id"] = json!("v1");
            v1["direction"] = json!({"direction": "send", "network": {"to": "tron"}});
            kv.put("sideshift/w1/v1", serde_json::to_vec(&v1).unwrap()).await.unwrap();
            let read = s.get("v1").await.unwrap().unwrap();
            assert_eq!(read.send_to(), Some(StableAsset::usdt(StableNetwork::Tron)));
            assert_eq!(s.list().await.unwrap().len(), 2, "both decode");
        });
    }

    #[test]
    fn a_receive_a_test_build_recorded_is_left_out_and_kept_as_it_is() {
        let kv = MemoryKv::new();
        let s = store(&kv);
        block_on(async {
            s.create(send_record("send", 1_000)).await.unwrap();
            let mut receive: Value = serde_json::to_value(send_record("receive", 2_000)).unwrap();
            receive["direction"] = json!({"direction": "receive", "network": {"from": "tron"}});
            let bytes = serde_json::to_vec(&receive).unwrap();
            kv.put("sideshift/w1/receive", bytes.clone()).await.unwrap();

            assert!(s.get("receive").await.unwrap().is_none());
            let ids: Vec<_> = s.list().await.unwrap().into_iter().map(|r| r.id).collect();
            assert_eq!(ids, ["send"]);
            assert!(s.active().await.unwrap().iter().all(|r| r.id == "send"));
            assert!(serde_json::from_slice::<TransferRecord>(&bytes).is_err());
            // Neither deleted nor quarantined: it is no corrupt record.
            assert_eq!(kv.get("sideshift/w1/receive").await.unwrap(), Some(bytes));
            assert!(kv.list_keys("quarantine/").await.unwrap().is_empty());
        });
    }

    #[test]
    fn a_swap_is_stored_with_its_pair_and_tracked_like_a_send() {
        let kv = MemoryKv::new();
        let s = store(&kv);
        block_on(async {
            let pair = SwapPair { from: SwapAsset::Btc, to: SwapAsset::Depix };
            let swap = TransferRecord::new(
                "w1",
                pair,
                "lq1-settle",
                Some("bc1-refund".into()),
                Some(100_000),
                shift_with(json!({"id": "swap"})),
                1_000,
            );
            assert_eq!((swap.swap_pair(), swap.send_to()), (Some(pair), None));
            s.create(swap.clone()).await.unwrap();
            let raw: Value = serde_json::from_slice(&kv.get("sideshift/w1/swap").await.unwrap().unwrap()).unwrap();
            assert_eq!(raw["direction"], json!({"direction": "swap", "network": {"from": "btc", "to": "depix"}}));
            assert!(raw.get("coin").is_none(), "{raw}");
            assert_eq!(s.get("swap").await.unwrap().unwrap(), swap);
            assert_eq!(s.active().await.unwrap().len(), 1);

            // A pair the app does not offer is left out, and kept as it is.
            let mut odd = raw;
            odd["id"] = json!("odd");
            odd["direction"] = json!({"direction": "swap", "network": {"from": "usdt", "to": "depix"}});
            kv.put("sideshift/w1/odd", serde_json::to_vec(&odd).unwrap()).await.unwrap();
            assert!(s.get("odd").await.unwrap().is_none());
            assert_eq!(s.list().await.unwrap().len(), 1);
            assert!(kv.list_keys("quarantine/").await.unwrap().is_empty());
        });
    }

    #[test]
    fn ids_stay_inside_their_wallet() {
        let kv = MemoryKv::new();
        block_on(async {
            store(&kv).create(send_record(ID, 1)).await.unwrap();
            let other = SideshiftStore::new(kv.clone(), "w2");
            assert!(other.list().await.unwrap().is_empty());
            assert!(other.get(ID).await.unwrap().is_none());
            assert!(matches!(other.create(send_record("x", 1)).await, Err(Error::InvalidInput(_))));
            for bad in ["", "a/b", "../w2"] {
                assert!(matches!(store(&kv).get(bad).await, Err(Error::InvalidInput(_))), "{bad}");
            }
            assert!(matches!(SideshiftStore::new(kv.clone(), "w/1").list().await, Err(Error::InvalidInput(_))));
        });
    }

    #[test]
    fn list_is_most_recent_first_and_active_leaves_out_final_ones() {
        let kv = MemoryKv::new();
        let s = store(&kv);
        block_on(async {
            s.create(send_record("a", 1_000)).await.unwrap();
            s.create(send_record("c", 3_000)).await.unwrap();
            s.create(send_record("b", 2_000)).await.unwrap();
            s.apply(shift_with(json!({"id": "a", "status": "settled"})), 4_000).await.unwrap();
            kv.put("sideshift/w1/broken", b"{\"id\": 1}".to_vec()).await.unwrap();

            let ids: Vec<_> = s.list().await.unwrap().into_iter().map(|r| r.id).collect();
            assert_eq!(ids, ["c", "b", "a"]);
            let active: Vec<_> = s.active().await.unwrap().into_iter().map(|r| r.id).collect();
            assert_eq!(active, ["c", "b"]);
        });
    }

    #[test]
    fn a_status_never_moves_back_and_a_final_one_never_changes() {
        let kv = MemoryKv::new();
        let s = store(&kv);
        block_on(async {
            s.create(send_record(ID, 1_000)).await.unwrap();
            let step = |status: &str, hash: Option<&str>| {
                shift_with(json!({"status": status, "deposit_hash": hash, "updated_at": format!("t-{status}")}))
            };
            let applied = s.apply(step("processing", Some("dh")), 2_000).await.unwrap().unwrap();
            assert!(applied.changed);
            assert_eq!((applied.record.phase, applied.record.updated_at_ms), (TransferPhase::Processing, 2_000));

            // An older reply arrives late: nothing moves, not even the hash.
            let late = s.apply(step("pending", None), 3_000).await.unwrap().unwrap();
            assert!(!late.changed);
            assert_eq!(late.record.shift.status, ShiftStatus::Processing);
            assert_eq!(late.record.shift.deposit_hash.as_deref(), Some("dh"));

            // Same rank, without the hash: the hash stays.
            let review = s.apply(step("review", None), 3_000).await.unwrap().unwrap();
            assert!(review.changed);
            assert_eq!(review.record.shift.deposit_hash.as_deref(), Some("dh"));

            assert!(s.apply(step("settled", None), 4_000).await.unwrap().unwrap().changed);
            for status in ["refunded", "refund", "settled", "waiting"] {
                let after = s.apply(step(status, None), 5_000).await.unwrap().unwrap();
                assert!(!after.changed, "{status}");
                assert_eq!(after.record.phase, TransferPhase::Completed);
            }
            assert!(s.apply(shift_with(json!({"id": "unknown"})), 1).await.unwrap().is_none());
        });
    }

    #[test]
    fn the_reason_of_a_review_stays_until_the_refund() {
        let kv = MemoryKv::new();
        let s = store(&kv);
        block_on(async {
            s.create(send_record(ID, 1_000)).await.unwrap();
            let step = |status: &str, issue: Option<&str>| shift_with(json!({"status": status, "issue": issue}));
            let apply = |shift| async { s.apply(shift, 2_000).await.unwrap().unwrap().record };

            let review = apply(step("review", Some("amount over max"))).await;
            assert_eq!(review.issue(), Some("amount over max"));
            // The review ended, and the deposit is converted after all.
            assert_eq!(apply(step("processing", None)).await.issue(), None);
            // SideShift asks where to return it, which is not why it does.
            let asked = apply(step("refund", Some("refund address required"))).await;
            assert_eq!(asked.shift.issue.as_deref(), Some("refund address required"));

            for status in ["refunding", "refunded"] {
                assert_eq!(apply(step(status, None)).await.issue(), Some("amount over max"), "{status}");
            }
            assert_eq!(s.get(ID).await.unwrap().unwrap().issue(), Some("amount over max"), "and after a restart");
        });
    }

    #[test]
    fn a_record_without_the_kept_reason_still_reads() {
        let kv = MemoryKv::new();
        let s = store(&kv);
        block_on(async {
            // A build older than the kept reason stored a transfer in review.
            let mut record = send_record(ID, 1_000);
            record.shift = shift_with(json!({"status": "review", "issue": "under min"}));
            let mut old = serde_json::to_value(&record).unwrap();
            old.as_object_mut().unwrap().remove("review_issue");
            kv.put(&format!("sideshift/w1/{ID}"), serde_json::to_vec(&old).unwrap()).await.unwrap();

            let refunded = shift_with(json!({"status": "refunded", "issue": null}));
            let applied = s.apply(refunded, 2_000).await.unwrap().unwrap();
            assert_eq!(applied.record.issue(), Some("under min"));
        });
    }

    #[test]
    fn a_late_reply_cannot_swap_what_was_checked() {
        let current = shift_with(json!({}));
        let swapped = shift_with(json!({
            "status": "pending",
            "deposit_address": "lq1-attacker",
            "settle_address": "TXLAQ63Xg1NAzckPwKHvzw7CSEmLMEqcdj",
            "refund_address": "lq1-attacker",
            "deposit_amount": "1",
            "settle_network": "solana",
            "type": "variable",
            "deposit_memo": "m",
            "settle_memo": "m",
        }));
        let merged = merge_shift(&current, swapped).unwrap();
        assert_eq!(merged.status, ShiftStatus::Pending);
        assert_eq!(merged.deposit_address, current.deposit_address);
        assert_eq!(merged.settle_address, current.settle_address);
        assert_eq!(merged.refund_address, current.refund_address);
        assert_eq!(merged.deposit_amount, current.deposit_amount);
        assert_eq!(merged.settle_network, current.settle_network);
        assert_eq!(merged.shift_type, current.shift_type);
        assert_eq!((merged.deposit_memo, merged.settle_memo), (None, None));

        // Released by SideShift: the address goes, and never comes back.
        let released = merge_shift(&current, shift_with(json!({"status": "expired", "deposit_address": null})));
        let released = released.unwrap();
        assert_eq!(released.deposit_address, None);
        let back = merge_shift(&released, shift_with(json!({"status": "expired", "deposit_address": "lq1-new"})));
        assert!(back.is_none());

        // A refund address arrives once, then stays.
        let none = shift_with(json!({"refund_address": null, "status": "refund"}));
        let set = merge_shift(&none, shift_with(json!({"refund_address": "T1", "status": "refunding"}))).unwrap();
        assert_eq!(set.refund_address.as_deref(), Some("T1"));
        let moved = merge_shift(&set, shift_with(json!({"refund_address": "T2", "status": "refunded"}))).unwrap();
        assert_eq!(moved.refund_address.as_deref(), Some("T1"));

        // Another shift, or nothing but `updated_at`: no change.
        assert!(merge_shift(&current, shift_with(json!({"id": "other", "status": "pending"}))).is_none());
        assert!(merge_shift(&current, shift_with(json!({"updated_at": "later"}))).is_none());
    }

    #[test]
    fn a_variable_shift_learns_its_amounts() {
        let current = shift_with(json!({"type": "variable", "deposit_amount": null, "settle_amount": null}));
        let seen = shift_with(json!({"type": "variable", "status": "pending", "deposit_amount": "25.1",
                                     "settle_amount": "24.6"}));
        let merged = merge_shift(&current, seen).unwrap();
        assert_eq!((merged.deposit_amount.as_deref(), merged.settle_amount.as_deref()), (Some("25.1"), Some("24.6")));
    }

    #[test]
    fn ranks_follow_the_two_branches() {
        use ShiftStatus as S;
        let forward = [S::Waiting, S::Pending, S::Processing, S::Settling, S::Settled];
        let refund = [S::Refund, S::Refunding, S::Refunded];
        for path in [&forward[..], &refund[..]] {
            for pair in path.windows(2) {
                assert!(progress_rank(pair[0]) < progress_rank(pair[1]), "{pair:?}");
            }
        }
        assert_eq!(progress_rank(S::Review), progress_rank(S::Processing));
        assert!(progress_rank(S::Waiting) < progress_rank(S::Expired));
        assert!(progress_rank(S::Expired) < progress_rank(S::Pending), "a late deposit moves it on");
        assert!(progress_rank(S::Processing) < progress_rank(S::Refund));
        for status in ShiftStatus::ALL.into_iter().filter(|s| s.is_final()) {
            assert_eq!(progress_rank(status), 50, "{status:?}");
        }
    }

    #[test]
    fn the_funding_is_noted_once() {
        let kv = MemoryKv::new();
        let s = store(&kv);
        block_on(async {
            s.create(send_record(ID, 1_000)).await.unwrap();
            let rec = s.record_funding(ID, Some("op-1"), "tx-1", 2_000).await.unwrap().unwrap();
            assert_eq!((rec.funding_op_id.as_deref(), rec.funding_txid.as_deref()), (Some("op-1"), Some("tx-1")));
            let again = s.record_funding(ID, None, "tx-2", 3_000).await.unwrap().unwrap();
            assert_eq!(again.funding_txid.as_deref(), Some("tx-1"));
            assert!(s.record_funding("nope", None, "tx", 1).await.unwrap().is_none());
        });
    }
}
