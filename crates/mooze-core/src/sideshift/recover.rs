//! Transfers of the wallet that the device does not know: made before a
//! reinstall, or on another device with the same seed.
//!
//! The backend's history ([`crate::history`]) gives their ids. The backend
//! gives the whole shift by its id, addresses included, with the last
//! status it saw, often from before the payment. So the live status is read
//! before the record is written ([`super::live`]): a swap that ended months
//! ago never shows as waiting for its deposit.
//!
//! Nothing here pays or creates a shift, and a record of the device is
//! never replaced.

use std::collections::{BTreeMap, BTreeSet};

use super::client::SideshiftClient;
use super::entities::{ShiftStatus, ShiftType, SideshiftShift};
use super::live::{LiveError, LiveReader, LiveStatus};
use super::networks::ROUTES;
use super::order_ref::{OrderRef, OrderRefStore};
use super::rules::{parse_rfc3339_ms, parse_units, send_destination, USDT_LIQUID_DECIMALS};
use super::store::{merge_shift, SideshiftStore, TransferKind, TransferRecord};
use super::swap::SwapPair;
use super::tracker::watch_ended;
use crate::pix::TokenProvider;
use crate::ports::{HttpClient, KvStore, SecureStore};
use crate::Error;

/// What [`recover_transfers`] did.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Recovered {
    /// Records written.
    pub written: usize,
    /// Transfers left out because SideShift did not tell their status now.
    /// Ask for the same ids again later.
    pub undecided: usize,
}

/// Why [`recover_transfers`] stopped.
#[derive(Debug, Clone, PartialEq, thiserror::Error)]
pub enum RecoverError {
    /// The backend did not give the shifts. Try later.
    #[error("the backend did not give the shifts: {0}")]
    Backend(Error),
    #[error(transparent)]
    Storage(Error),
}

/// What a shift is for the app: a send to one of its routes, or a swap of
/// one of its pairs. `None` for any other shift of the user.
fn kind_of(shift: &SideshiftShift) -> Option<TransferKind> {
    send_destination(shift)
        .filter(|to| ROUTES.contains(to))
        .map(TransferKind::from)
        .or_else(|| SwapPair::of_shift(shift).map(TransferKind::from))
}

/// When the outcome of the shift came, as far as it is known: the lists
/// show a finished transfer for some days after it, and an old one must not
/// read as new. `now_ms` while the shift moves.
fn changed_at_ms(shift: &SideshiftShift, now_ms: u64) -> u64 {
    let at = |time: &Option<String>| time.as_deref().and_then(parse_rfc3339_ms);
    let outcome = if shift.status.is_final() {
        parse_rfc3339_ms(&shift.updated_at).max(at(&shift.deposit_received_at))
    } else if shift.status == ShiftStatus::Expired {
        at(&shift.expires_at)
    } else {
        None
    };
    outcome.unwrap_or(now_ms).min(now_ms)
}

/// The record of a shift the device did not know.
fn record_of(wallet_id: &str, kind: TransferKind, shift: SideshiftShift, now_ms: u64) -> TransferRecord {
    // Every asset the wallet pays with has 8 decimals. The amount of a
    // variable shift is what arrived, not what was asked.
    let deposit_units = match shift.shift_type {
        ShiftType::Fixed => shift.deposit_amount.as_deref().and_then(|a| parse_units(a, USDT_LIQUID_DECIMALS).ok()),
        ShiftType::Variable => None,
    };
    let created_at_ms = parse_rfc3339_ms(&shift.created_at).unwrap_or(now_ms).min(now_ms);
    let updated_at_ms = changed_at_ms(&shift, now_ms).max(created_at_ms);
    let (settle, refund) = (shift.settle_address.clone(), shift.refund_address.clone());
    let record = TransferRecord::new(wallet_id, kind, settle, refund, deposit_units, shift, now_ms);
    TransferRecord { created_at_ms, updated_at_ms, ..record }
}

/// Writes the transfers `ids` that `store` does not hold, at most
/// [`super::MAX_STATUS_IDS`], and keeps the order reference of those still
/// to follow.
///
/// A shift whose live status cannot be read now is left out and counted in
/// [`Recovered::undecided`]. With `settle_for_last_seen` it is written with
/// the status of the backend instead, and the tracker corrects it later. An
/// order SideShift does not know is always written that way.
#[allow(clippy::too_many_arguments)]
pub async fn recover_transfers<H, T, K, S>(
    client: &SideshiftClient<H, T>,
    live: &LiveReader<H>,
    store: &SideshiftStore<K>,
    orders: &OrderRefStore<S>,
    ids: &[String],
    settle_for_last_seen: bool,
    now_ms: u64,
) -> Result<Recovered, RecoverError>
where
    H: HttpClient,
    T: TokenProvider,
    K: KvStore,
    S: SecureStore,
{
    let mut unknown = BTreeSet::new();
    for id in ids {
        if store.get(id).await.map_err(RecoverError::Storage)?.is_none() {
            unknown.insert(id.clone());
        }
    }
    let asked: Vec<String> = unknown.iter().cloned().collect();
    let shifts = client.shifts(&asked).await.map_err(RecoverError::Backend)?;
    let shifts: Vec<(TransferKind, SideshiftShift)> = shifts
        .into_iter()
        // A shift that was not asked for would write over a known record.
        .filter(|shift| unknown.remove(&shift.id))
        .filter_map(|shift| Some((kind_of(&shift)?, shift)))
        .collect();

    let reference = |shift: &SideshiftShift| Some((shift.id.clone(), OrderRef::of(shift)?));
    let references: BTreeMap<String, OrderRef> =
        shifts.iter().filter(|(_, s)| !s.status.is_final()).filter_map(|(_, s)| reference(s)).collect();
    let mut replies = live.read_each(&references).await;

    let mut done = Recovered::default();
    for (kind, shift) in shifts {
        let progress: Option<LiveStatus> = match replies.remove(&shift.id) {
            Some(Ok(progress)) => Some(progress),
            Some(Err(LiveError::RateLimited | LiveError::Unavailable)) if !settle_for_last_seen => {
                done.undecided += 1;
                continue;
            }
            Some(Err(_)) | None => None,
        };
        let shift = match progress {
            Some(progress) => merge_shift(&shift, progress.onto(&shift)).unwrap_or(shift),
            None => shift,
        };
        let record = record_of(store.wallet_id(), kind, shift, now_ms);
        let record = store.create(record).await.map_err(RecoverError::Storage)?;
        done.written += 1;
        if let Some(order) = references.get(&record.id).filter(|_| !watch_ended(&record.shift, now_ms)) {
            // Without it the tracker gets it from the backend again.
            let _ = orders.save(&record.id, order).await;
        }
    }
    Ok(done)
}
