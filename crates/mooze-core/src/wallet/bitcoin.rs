//! On-chain bitcoin wallet.
//!
//! The BDK wallet lives in memory. Its `ChangeSet` is serialized to JSON and
//! sealed in a [`KvStore`] after every change (see [`state`]), so the wallet
//! reloads without a full scan. Network calls use `bdk_esplora` with a no-op
//! sleeper: wasm has no timer runtime, and retry pacing belongs to the
//! platform.

use std::collections::{HashMap, HashSet};
use std::str::FromStr;
use std::time::Duration;

use bdk_esplora::esplora_client::{self, r#async::Sleeper, AsyncClient};
use bdk_esplora::EsploraAsyncExt;
use bdk_wallet::bitcoin::secp256k1::Secp256k1;
use bdk_wallet::bitcoin::{Address, Amount, FeeRate, Psbt, ScriptBuf, TxOut, Txid};
use bdk_wallet::chain::{ChainPosition, Merge};
use bdk_wallet::descriptor::IntoWalletDescriptor;
use bdk_wallet::error::{BuildFeeBumpError, CreateTxError};
use bdk_wallet::signer::SignersContainer;
use bdk_wallet::{ChangeSet, KeychainKind, LoadError, SignOptions, Wallet};

use super::backend::ChainBackend;
#[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
use super::backend::{BitcoinElectrum, Downloads, ElectrumConfig};
#[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
use super::broadcast::electrum_refusal;
use super::broadcast::{classify_broadcast, BroadcastFailure};
use super::descriptors::{bitcoin_descriptors, bitcoin_network, bitcoin_network_kind, BitcoinDescriptors};
use super::drafts::{stale, DraftBook};
use super::endpoints::EndpointResolver;
use super::explorer::{
    hex, index_range, AddressOwnership, DerivedAddressInfo, Keychain, NextUnusedAddress, WalletUtxoInfo,
};
use super::fee_bump::{self, FeeBumpDraft, FeeBumpQuote, FeeBumpRefusal};
use super::fees::{bitcoin_fee_rate, BitcoinFeeEstimate};
use super::progress::{ScanProgress, ScanStep};
use super::tracker::{confirmations, sort_newest_first, TxTracker};
use super::unless_stopped;
use crate::domain::{
    AppNetwork, AssetBalance, Balance, BroadcastResult, ChainId, FeeEstimate, ReceiveAddress, SendDraft, SendRequest,
    ServiceLifecycle, ServiceState, SyncOutcome, Transaction, TransactionDirection, TransactionEvent,
    TransactionSource, TransactionStatus, WalletCredentials,
};
use crate::ports::{Clock, KvStore};
use crate::store::operations::{
    At, OperationJournal, OperationKind, OperationState, OperationSummary, SendPurpose, SpendKind,
};
use crate::{Error, Result};

mod state;

pub use state::{LEGACY_KEY as CHANGESET_KEY, STATE_KEY};

/// Depth at which a transaction counts as settled. The confirmation count
/// stops there, so a new block does not change every old transaction.
pub const SETTLED_CONFIRMATIONS: u32 = 6;
/// Addresses BDK derives ahead of the last revealed index.
pub const LOOKAHEAD: u32 = 25;
/// Unused scripts a full scan walks past before it stops.
pub const DEFAULT_STOP_GAP: usize = 20;
/// Concurrent esplora requests during a scan.
pub const PARALLEL_REQUESTS: usize = 5;
/// Receive-address walk limit (`nextFreshReceiveAddress(cap: 100)`).
pub const FRESH_ADDRESS_CAP: u32 = 100;

const CHAIN: ChainId = ChainId::Bitcoin;

fn svc(e: impl std::fmt::Display) -> Error {
    Error::service(CHAIN, e)
}

/// Fails for Electrum when the build cannot run it.
pub(crate) fn ensure_backend_supported(backend: &ChainBackend) -> Result<()> {
    let electrum_built = cfg!(all(feature = "electrum", not(target_arch = "wasm32")));
    if backend.is_electrum() && !electrum_built {
        return Err(Error::InvalidState(
            "the Electrum backend needs the `electrum` feature and a native target".into(),
        ));
    }
    Ok(())
}

/// Sleeper that returns at once. Esplora retries then run back to back.
#[derive(Debug, Clone, Copy, Default)]
pub struct NoopSleeper;

impl Sleeper for NoopSleeper {
    type Sleep = std::future::Ready<()>;
    fn sleep(_dur: Duration) -> Self::Sleep {
        std::future::ready(())
    }
}

/// Builds an async esplora client for `url`.
pub fn esplora_client(url: &str) -> Result<AsyncClient<NoopSleeper>> {
    esplora_client::Builder::new(url)
        .build_async_with_sleeper::<NoopSleeper>()
        .map_err(|e| Error::Network(e.to_string()))
}

/// Flat view of one wallet transaction.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BdkTxView {
    pub txid: String,
    pub sent_sat: u64,
    pub received_sat: u64,
    /// `None` when BDK cannot compute the fee (a previous output is missing).
    pub fee_sat: Option<u64>,
    /// Block time (seconds) of the confirming block; `None` while unconfirmed.
    pub confirmation_time_s: Option<u64>,
    pub confirmation_height: Option<u32>,
}

impl BdkTxView {
    /// True when confirmed.
    pub fn is_confirmed(&self) -> bool {
        self.confirmation_time_s.is_some()
    }
}

/// Classifies a BDK transaction, with the chain at `tip`.
///
/// Order: self-transfer (sent and received, delta within slack of the fee),
/// outgoing, incoming, internal. Slack is `max(1, fee / 100)` for fees over 100.
pub fn map_tx(t: &BdkTxView, now_ms: u64, tip: u32) -> Transaction {
    let received = t.received_sat as i64;
    let sent = t.sent_sat as i64;
    let fee = t.fee_sat.unwrap_or(0) as i64;

    let (direction, amount) = if sent > 0 && received > 0 {
        let delta = sent - received;
        let slack = if fee > 100 { fee / 100 } else { 1 };
        if (delta - fee).abs() <= slack {
            (TransactionDirection::SelfTransfer, fee)
        } else if sent > received {
            (TransactionDirection::Outgoing, delta.abs())
        } else {
            (TransactionDirection::Incoming, (received - sent).abs())
        }
    } else if sent > 0 {
        (TransactionDirection::Outgoing, sent)
    } else if received > 0 {
        (TransactionDirection::Incoming, received)
    } else {
        (TransactionDirection::Internal, 0)
    };

    let (status, ts) = match t.confirmation_time_s {
        Some(s) => (TransactionStatus::Confirmed, s * 1000),
        None => (TransactionStatus::Pending, now_ms),
    };
    let mut tx = Transaction::new(t.txid.clone(), CHAIN, direction, status, amount, fee, ts);
    tx.confirmations = match t.confirmation_time_s {
        // A confirmed transaction has at least its own block.
        Some(_) => confirmations(t.confirmation_height, tip, SETTLED_CONFIRMATIONS).max(1),
        None => 0,
    };
    tx.source = Some(TransactionSource::Bdk);
    tx
}

/// Maps a BDK balance.
///
/// NOTE: `amount_sat` is the BDK total. It already includes the pending
/// amounts that `pending_sat` also reports. This is by design.
pub fn map_balance(b: &bdk_wallet::Balance, now_ms: u64) -> Balance {
    let pending = b.trusted_pending.to_sat() + b.untrusted_pending.to_sat() + b.immature.to_sat();
    Balance {
        assets: vec![AssetBalance {
            chain: CHAIN,
            asset_id: None,
            amount_sat: b.total().to_sat(),
            precision: 8,
            ticker: Some("BTC".to_owned()),
            pending_sat: pending,
        }],
        snapshot_at_ms: now_ms,
    }
}

/// Every canonical wallet transaction as a [`BdkTxView`].
pub fn tx_views(wallet: &Wallet) -> Vec<BdkTxView> {
    wallet
        .transactions()
        .map(|c| {
            let tx = &c.tx_node.tx;
            let (sent, received) = wallet.sent_and_received(tx);
            let fee = wallet.calculate_fee(tx).ok().map(|a| a.to_sat());
            let (time, height) = match &c.chain_position {
                ChainPosition::Confirmed { anchor, .. } => {
                    (Some(anchor.confirmation_time), Some(anchor.block_id.height))
                }
                ChainPosition::Unconfirmed { .. } => (None, None),
            };
            BdkTxView {
                txid: c.tx_node.txid.to_string(),
                sent_sat: sent.to_sat(),
                received_sat: received.to_sat(),
                fee_sat: fee,
                confirmation_time_s: time,
                confirmation_height: height,
            }
        })
        .collect()
}

/// A send of the wallet that another transaction replaced: a fee bump of
/// it, or another spend of one of its coins. The wallet no longer counts
/// it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReplacedTx {
    pub view: BdkTxView,
    /// When the wallet last saw it unconfirmed (seconds), if it did.
    pub seen_s: Option<u64>,
    /// The transaction that replaced it is in a block: it will not come
    /// back.
    pub replacement_confirmed: bool,
}

impl ReplacedTx {
    /// The history row: a [`TransactionStatus::Replaced`] transaction.
    pub fn to_transaction(&self, now_ms: u64) -> Transaction {
        // Never in a block: the tip does not matter.
        let mut tx = map_tx(&self.view, now_ms, 0);
        tx.status = TransactionStatus::Replaced;
        if let Some(s) = self.seen_s {
            tx.timestamp_ms = s * 1000;
        }
        tx
    }
}

/// Wallet sends that lost to a live transaction spending one of their
/// coins.
///
/// BDK keeps every transaction it saw, and lists only the live ones: those
/// in a block, or in the mempool without a newer conflict. A send that a
/// fee bump replaced drops out of that list; without this, it would stay
/// pending in the history forever, next to its bump.
pub fn replaced_txs(wallet: &Wallet) -> Vec<ReplacedTx> {
    let live: HashMap<Txid, bool> =
        wallet.transactions().map(|c| (c.tx_node.txid, c.chain_position.is_confirmed())).collect();
    let graph = wallet.tx_graph();
    graph
        .full_txs()
        .filter(|node| !live.contains_key(&node.txid))
        .filter_map(|node| {
            let tx = node.tx.as_ref();
            let (sent, received) = wallet.sent_and_received(tx);
            if sent == Amount::ZERO {
                return None;
            }
            let replacement_confirmed = tx
                .input
                .iter()
                .flat_map(|i| graph.outspends(i.previous_output))
                .filter(|by| **by != node.txid)
                .find_map(|by| live.get(by).copied())?;
            Some(ReplacedTx {
                view: BdkTxView {
                    txid: node.txid.to_string(),
                    sent_sat: sent.to_sat(),
                    received_sat: received.to_sat(),
                    fee_sat: wallet.calculate_fee(tx).ok().map(|a| a.to_sat()),
                    confirmation_time_s: None,
                    confirmation_height: None,
                },
                seen_s: node.last_seen.or(node.first_seen),
                replacement_confirmed,
            })
        })
        .collect()
}

/// Scripts that ever received funds: UTXOs plus every output of every
/// wallet transaction.
fn used_scripts(wallet: &Wallet) -> HashSet<ScriptBuf> {
    let mut used: HashSet<ScriptBuf> = wallet.list_unspent().map(|u| u.txout.script_pubkey).collect();
    for c in wallet.transactions() {
        for out in &c.tx_node.tx.output {
            used.insert(out.script_pubkey.clone());
        }
    }
    used
}

/// Next receive address with no on-chain history. Starts at BDK's first
/// unused address, walks past used scripts and reveals up to the chosen
/// index. Stages changes.
/// Returns the address and its external index.
pub fn next_fresh_receive_address(wallet: &mut Wallet, cap: u32) -> Result<(u32, Address)> {
    let used = used_scripts(wallet);
    let mut info = wallet.next_unused_address(KeychainKind::External);
    let mut walked = 0;
    while used.contains(&info.address.script_pubkey()) && walked < cap {
        walked += 1;
        info = wallet.peek_address(KeychainKind::External, info.index + 1);
    }
    if used.contains(&info.address.script_pubkey()) {
        return Err(svc(format!("no unused receive address found within {cap}-index window")));
    }
    let _ = wallet.reveal_addresses_to(KeychainKind::External, info.index);
    Ok((info.index, info.address))
}

fn to_keychain(k: KeychainKind) -> Keychain {
    match k {
        KeychainKind::External => Keychain::External,
        KeychainKind::Internal => Keychain::Internal,
    }
}

fn to_bdk_keychain(k: Keychain) -> KeychainKind {
    match k {
        Keychain::External => KeychainKind::External,
        Keychain::Internal => KeychainKind::Internal,
    }
}

/// Addresses of `keychain` at `start..start + count`, without revealing them.
/// An address is used if its script holds a UTXO or appears in any wallet
/// transaction output.
pub fn derived_addresses(wallet: &Wallet, keychain: Keychain, start: u32, count: u32) -> Vec<DerivedAddressInfo> {
    let used = used_scripts(wallet);
    index_range(start, count)
        .map(|i| {
            let info = wallet.peek_address(to_bdk_keychain(keychain), i);
            let script = info.address.script_pubkey();
            DerivedAddressInfo {
                keychain,
                index: i,
                address: info.address.to_string(),
                unconfidential: None,
                script_hex: hex(script.as_bytes()),
                used: used.contains(&script),
            }
        })
        .collect()
}

/// Unspent wallet outputs with their address and derivation.
pub fn unspent_outputs(wallet: &Wallet) -> Vec<WalletUtxoInfo> {
    wallet
        .list_unspent()
        .filter(|u| !u.is_spent)
        .map(|u| {
            let (height, time) = match &u.chain_position {
                ChainPosition::Confirmed { anchor, .. } => {
                    (Some(anchor.block_id.height), Some(anchor.confirmation_time))
                }
                ChainPosition::Unconfirmed { .. } => (None, None),
            };
            let address = Address::from_script(&u.txout.script_pubkey, wallet.network())
                .map(|a| a.to_string())
                .unwrap_or_default();
            WalletUtxoInfo {
                txid: u.outpoint.txid.to_string(),
                vout: u.outpoint.vout,
                address,
                unconfidential: None,
                script_hex: hex(u.txout.script_pubkey.as_bytes()),
                keychain: to_keychain(u.keychain),
                index: u.derivation_index,
                amount_sat: u.txout.value.to_sat(),
                asset_id: None,
                confirmation_height: height,
                confirmation_time_s: time,
            }
        })
        .collect()
}

/// Derivation of `address` if the wallet owns it.
///
/// BDK knows the scripts up to the last revealed index plus the lookahead,
/// so an owned address past that window reports `None`.
/// Fails for an unparseable address or one of another network.
pub fn address_ownership(wallet: &Wallet, address: &str) -> Result<Option<AddressOwnership>> {
    let parsed = Address::from_str(address.trim())
        .and_then(|a| a.require_network(wallet.network()))
        .map_err(|e| Error::invalid(format!("invalid bitcoin address: {e}")))?;
    Ok(wallet
        .derivation_of_spk(parsed.script_pubkey())
        .map(|(k, index)| AddressOwnership { keychain: to_keychain(k), index }))
}

/// Signers for the receive and change descriptors.
fn build_signers(desc: &BitcoinDescriptors, network: AppNetwork) -> Result<Vec<SignersContainer>> {
    let secp = Secp256k1::new();
    [&*desc.external, &*desc.internal]
        .into_iter()
        .map(|d| {
            let (public, keymap) = d.into_wallet_descriptor(&secp, bitcoin_network_kind(network)).map_err(svc)?;
            Ok(SignersContainer::build(keymap, &public, &secp))
        })
        .collect()
}

/// Rejects requests this service cannot handle.
fn check_request(request: &SendRequest, verb: &str) -> Result<()> {
    if request.chain != CHAIN {
        return Err(svc(format!(
            "bitcoin service only handles Bitcoin on-chain {verb} (got: {})",
            request.chain.as_str()
        )));
    }
    if let Some(a) = &request.asset_id {
        return Err(svc(format!("bitcoin service does not handle asset sends (got assetId: {a})")));
    }
    Ok(())
}

/// Builds an unsigned PSBT.
///
/// `drain` drains the whole wallet to the destination and ignores
/// `amount_sat`. The fee rate keeps its fraction
/// (see [`fee_rate_from_sat_per_vb`]). A request without one fails with
/// [`Error::FeeRateRequired`] before anything is built: BDK would use its
/// default of 1 sat/vB, a rate the user never saw. A rate outside
/// [`bitcoin_fee_rate`]'s bounds fails with [`Error::InvalidFeeRate`], also
/// before anything is built.
///
/// `subtract_fee_from_amount` fails with [`Error::InvalidInput`] before
/// anything is built. BDK cannot take the fee out of one recipient's
/// amount, and building it as a drain sent the whole wallet instead of the
/// amount asked.
///
/// `reserved` holds the outpoints of sends that may already be on the
/// network: they are never selected, even for a drain.
pub fn build_psbt(
    wallet: &mut Wallet,
    request: &SendRequest,
    reserved: &[bdk_wallet::bitcoin::OutPoint],
) -> Result<Psbt> {
    if request.subtract_fee_from_amount {
        return Err(Error::invalid("subtract_fee_from_amount is not supported; drain sends the whole balance"));
    }
    let script = destination_script(wallet, request)?;
    let rate = request.fee_rate_override_sat_per_vbyte.ok_or(Error::FeeRateRequired)?;
    let rate = fee_rate_from_sat_per_vb(rate)?;
    let mut builder = wallet.build_tx();
    if !reserved.is_empty() {
        builder.unspendable(reserved.to_vec());
    }
    if request.drain {
        builder.drain_wallet().drain_to(script);
    } else {
        builder.add_recipient(script, Amount::from_sat(request.amount_sat));
    }
    builder.fee_rate(rate);
    builder.finish().map_err(|e| svc(format!("bdk build PSBT failed: {e}")))
}

/// The smallest amount, in sats, a send to `address` may pay. Below it the
/// output is dust: nodes do not relay it, and BDK refuses to build it
/// (`CreateTxError::OutputBelowDustLimit`). The limit depends only on the
/// address type, so the network is not checked here. `None` for text that
/// is not a Bitcoin address.
pub fn min_send_sat(address: &str) -> Option<u64> {
    let address = Address::from_str(address.trim()).ok()?.assume_checked();
    Some(address.script_pubkey().minimal_non_dust().to_sat())
}

/// The output script of the request's destination, on the wallet's network.
fn destination_script(wallet: &Wallet, request: &SendRequest) -> Result<ScriptBuf> {
    Address::from_str(request.destination.trim())
        .and_then(|a| a.require_network(wallet.network()))
        .map(|a| a.script_pubkey())
        .map_err(|e| svc(format!("invalid address: {e}")))
}

/// What `psbt` pays to `script`.
fn paid_to(psbt: &Psbt, script: &ScriptBuf) -> Result<u64> {
    psbt.unsigned_tx
        .output
        .iter()
        .filter(|o| &o.script_pubkey == script)
        .try_fold(0u64, |sum, o| sum.checked_add(o.value.to_sat()))
        .ok_or_else(|| svc("amount overflow"))
}

fn refused(reason: FeeBumpRefusal) -> Error {
    Error::FeeBumpRefused { reason }
}

/// An unconfirmed send of the wallet, as a fee bump would replace it.
struct BumpTarget {
    txid: Txid,
    tx: bdk_wallet::bitcoin::Transaction,
    fee_sat: u64,
    /// The outputs a bump keeps: every one but the change.
    recipients: Vec<TxOut>,
    /// The change, which pays the extra fee.
    change_sat: Option<u64>,
}

/// The unconfirmed send `txid` of `wallet`, or why a fee bump cannot
/// replace it.
fn bump_target(wallet: &Wallet, txid: &str) -> Result<BumpTarget> {
    let txid = Txid::from_str(txid.trim()).map_err(|_| refused(FeeBumpRefusal::NotFound))?;
    // Only the live transactions: one already replaced is not found.
    let live = wallet.get_tx(txid).ok_or(refused(FeeBumpRefusal::NotFound))?;
    if live.chain_position.is_confirmed() {
        return Err(refused(FeeBumpRefusal::Confirmed));
    }
    let tx = live.tx_node.tx.as_ref().clone();
    if !tx.is_explicitly_rbf() {
        return Err(refused(FeeBumpRefusal::NotReplaceable));
    }
    let graph = wallet.tx_graph();
    let own_coin = |input: &bdk_wallet::bitcoin::TxIn| {
        graph.get_txout(input.previous_output).is_some_and(|out| wallet.is_mine(out.script_pubkey.clone()))
    };
    if tx.input.is_empty() || !tx.input.iter().all(own_coin) {
        return Err(refused(FeeBumpRefusal::NotOutgoing));
    }
    let fee_sat = wallet.calculate_fee(&tx).map_err(|_| refused(FeeBumpRefusal::NotOutgoing))?.to_sat();
    // A live transaction that spends one of its outputs, such as a later
    // send from its change, would drop out with it: BDK does not check.
    let spends_an_output = |vout: usize| {
        let output = bdk_wallet::bitcoin::OutPoint::new(txid, vout as u32);
        graph.outspends(output).iter().any(|by| wallet.get_tx(*by).is_some())
    };
    if (0..tx.output.len()).any(spends_an_output) {
        return Err(refused(FeeBumpRefusal::HasDescendants));
    }
    // As BDK picks it: the last output to the change keychain, when the
    // transaction has another one.
    let change = (tx.output.len() > 1)
        .then(|| {
            tx.output.iter().rposition(|o| {
                matches!(wallet.derivation_of_spk(o.script_pubkey.clone()), Some((KeychainKind::Internal, _)))
            })
        })
        .flatten();
    let recipients: Vec<TxOut> =
        tx.output.iter().enumerate().filter(|(i, _)| Some(*i) != change).map(|(_, o)| o.clone()).collect();
    let change_sat = change.map(|i| tx.output[i].value.to_sat());
    Ok(BumpTarget { txid, tx, fee_sat, recipients, change_sat })
}

impl BumpTarget {
    fn vsize(&self) -> u64 {
        self.tx.vsize() as u64
    }

    /// What the recipients receive.
    fn amount_sat(&self) -> u64 {
        self.recipients.iter().map(|o| o.value.to_sat()).sum()
    }

    /// The address of the first recipient.
    fn destination(&self, wallet: &Wallet) -> String {
        self.recipients
            .first()
            .and_then(|o| Address::from_script(&o.script_pubkey, wallet.network()).ok())
            .map(|a| a.to_string())
            .unwrap_or_default()
    }

    fn quote(&self, wallet: &Wallet) -> FeeBumpQuote {
        let weight = self.tx.weight().to_wu();
        let vsize = self.vsize();
        FeeBumpQuote {
            txid: self.txid.to_string(),
            destination: self.destination(wallet),
            amount_sat: self.amount_sat(),
            fee_sat: self.fee_sat,
            vsize,
            fee_rate_sat_per_vb: self.fee_sat as f64 / vsize.max(1) as f64,
            min_fee_rate_sat_per_vb: fee_bump::sat_per_vb_up(fee_bump::min_rate_sat_per_kwu(self.fee_sat, weight)),
            change_sat: self.change_sat.unwrap_or(0),
            // The whole change as fee, over the size with the change: a
            // bump is no bigger, so the change pays any rate up to this.
            max_fee_rate_sat_per_vb: self
                .change_sat
                .map(|change| fee_bump::sat_per_vb_down((self.fee_sat + change).saturating_mul(1000) / weight.max(1))),
        }
    }

    /// Fails unless `bump` replaces the transaction as a fee bump must: the
    /// same coins, every recipient paid as before, nothing else paid out of
    /// the wallet, and the relay rules met.
    fn check_bump(&self, wallet: &Wallet, bump: &bdk_wallet::bitcoin::Transaction, fee_sat: u64) -> Result<()> {
        let coins = |tx: &bdk_wallet::bitcoin::Transaction| {
            let mut coins: Vec<_> = tx.input.iter().map(|i| i.previous_output).collect();
            coins.sort();
            coins
        };
        if coins(bump) != coins(&self.tx) {
            return Err(svc("the fee bump spends other coins than the transaction it replaces"));
        }
        let mut outputs = bump.output.clone();
        for recipient in &self.recipients {
            let Some(i) = outputs.iter().position(|o| o == recipient) else {
                let paid = bump.output.iter().filter(|o| o.script_pubkey == recipient.script_pubkey).map(|o| o.value);
                return Err(Error::AmountChanged {
                    expected_sat: recipient.value.to_sat(),
                    actual_sat: paid.sum::<Amount>().to_sat(),
                });
            };
            outputs.remove(i);
        }
        // What is left is the new change.
        if outputs.iter().any(|o| !wallet.is_mine(o.script_pubkey.clone())) {
            return Err(svc("the fee bump pays an output outside the wallet"));
        }
        fee_bump::check_replacement(self.fee_sat, self.vsize(), fee_sat, bump.vsize() as u64)
    }
}

/// A fee bump error of BDK as the wallet's own refusal.
fn bump_build_error(e: BuildFeeBumpError) -> Error {
    match e {
        BuildFeeBumpError::TransactionNotFound(_) => refused(FeeBumpRefusal::NotFound),
        BuildFeeBumpError::TransactionConfirmed(_) => refused(FeeBumpRefusal::Confirmed),
        BuildFeeBumpError::IrreplaceableTransaction(_) => refused(FeeBumpRefusal::NotReplaceable),
        BuildFeeBumpError::UnknownUtxo(_) | BuildFeeBumpError::FeeRateUnavailable => {
            refused(FeeBumpRefusal::NotOutgoing)
        }
        other => svc(format!("bdk fee bump failed: {other}")),
    }
}

/// A build error of a fee bump. It adds no coin, so too little money means
/// the change cannot pay the rate.
fn bump_create_error(e: CreateTxError) -> Error {
    match e {
        CreateTxError::CoinSelection(_) => refused(FeeBumpRefusal::ChangeTooSmall),
        CreateTxError::FeeRateTooLow { .. } | CreateTxError::FeeTooLow { .. } => refused(FeeBumpRefusal::RateTooLow),
        other => svc(format!("bdk fee bump failed: {other}")),
    }
}

/// A fee bump built for review by [`BitcoinWallet::prepare_fee_bump`].
struct BumpDraft {
    psbt: Psbt,
    replaces: Txid,
    destination: String,
    amount_sat: u64,
    fee_sat: u64,
}

/// A send built for review by [`BitcoinWallet::prepare_draft`]: the
/// unsigned transaction and what it pays.
struct BitcoinDraft {
    psbt: Psbt,
    /// The request, with the amount that reaches the destination.
    request: SendRequest,
    script: ScriptBuf,
    amount_sat: u64,
    fee_sat: u64,
}

impl BitcoinDraft {
    /// Fails unless the transaction still pays the reviewed amount to the
    /// reviewed destination, for no more than the reviewed fee.
    fn check_reviewed(&self) -> Result<()> {
        let fee = self.psbt.fee().map_err(svc)?.to_sat();
        if fee > self.fee_sat {
            return Err(Error::FeeLimitExceeded { actual_sat: fee, max_sat: self.fee_sat });
        }
        let paid = paid_to(&self.psbt, &self.script)?;
        if paid != self.amount_sat {
            return Err(Error::AmountChanged { expected_sat: self.amount_sat, actual_sat: paid });
        }
        Ok(())
    }
}

/// A fee rate in sat/vB as a BDK fee rate, which counts sat per 1000 weight
/// units: 1 sat/vB is 250 sat/kwu.
///
/// The rate goes to the nearest sat/kwu, so a fraction below 1 sat/vB
/// stays: 0.1 sat/vB is 25 sat/kwu. BDK takes any rate, so the bounds are
/// checked here (see [`bitcoin_fee_rate::to_sat_per_kwu`]). Whether the
/// network relays a rate below 1 sat/vB depends on its nodes: Bitcoin Core
/// relays down to 0.1 sat/vB from version 29.1, and older nodes refuse it.
fn fee_rate_from_sat_per_vb(rate: f64) -> Result<FeeRate> {
    Ok(FeeRate::from_sat_per_kwu(bitcoin_fee_rate::to_sat_per_kwu(rate)?))
}

/// The backend's rates per target, or an error when a speed has none.
fn backend_rates(by_target: &std::collections::HashMap<u16, f64>) -> Result<BitcoinFeeEstimate> {
    BitcoinFeeEstimate::from_backend_targets(by_target)
        .ok_or_else(|| svc("fee estimates failed: the backend has no rate for every speed"))
}

/// A send signed and journaled by [`BitcoinWallet::sign_journaled`], not
/// broadcast yet.
#[derive(Debug, Clone)]
pub struct SignedBitcoinSend {
    /// The journal record.
    pub op_id: String,
    pub txid: String,
    /// What reaches the destination.
    pub amount_sat: u64,
    pub fee_sat: u64,
    request: SendRequest,
    tx: bdk_wallet::bitcoin::Transaction,
    /// For a fee bump: the transaction it replaces.
    replaces: Option<Txid>,
}

/// What a journal record ties a signed transaction to.
#[derive(Debug, Clone, Copy)]
enum OpLink<'a> {
    None,
    /// The peg order it funds.
    PegOrder(&'a str),
    /// A SideShift shift: journaled as a send that pays a SideShift deposit.
    SideshiftDeposit,
    /// The transaction a fee bump replaces.
    Replaces(Txid),
}

/// What a drain sends: the value of its outputs, the whole of the coins
/// minus the fee.
fn drained_amount(psbt: &Psbt) -> Result<u64> {
    let tx = psbt.clone().extract_tx_unchecked_fee_rate();
    tx.output.iter().try_fold(0u64, |sum, o| sum.checked_add(o.value.to_sat())).ok_or_else(|| svc("amount overflow"))
}

/// Reviewed on-chain send.
#[derive(Debug, Clone, PartialEq)]
pub struct PreparedBitcoinSend {
    pub destination: String,
    /// What reaches the destination. For a drain: the coins spent minus
    /// the fee.
    pub amount_sat: u64,
    pub network_fee_sat: u64,
    pub drain: bool,
    pub fee_rate_sat_per_vbyte: Option<u64>,
}

/// BDK wallet plus esplora client.
pub struct BitcoinWallet<K: KvStore, C: Clock> {
    wallet: Wallet,
    /// Software signers for both keychains. Built from the mnemonic at connect.
    signers: Vec<SignersContainer>,
    network: AppNetwork,
    kv: K,
    clock: C,
    persisted: ChangeSet,
    /// Seals [`Self::persisted`] in `kv`.
    state_key: state::StateKey,
    endpoints: EndpointResolver,
    client: Option<(String, AsyncClient<NoopSleeper>)>,
    backend: ChainBackend,
    #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
    electrum: Option<BitcoinElectrum>,
    /// What the scans downloaded and this wallet has not stored yet. It
    /// outlives the connection, so a scan that stopped does not start over.
    #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
    downloads: Downloads,
    needs_full_scan: bool,
    /// Hears how far the first scan is.
    progress: ScanProgress,
    stop_gap: usize,
    tracker: TxTracker,
    last_list: Vec<Transaction>,
    last_balance: Balance,
    state: ServiceState,
    drafts: DraftBook<BitcoinDraft>,
    bump_drafts: DraftBook<BumpDraft>,
    /// Sends replaced by a transaction in a block, by txid.
    replaced_for_good: HashSet<String>,
}

impl<K: KvStore + Clone, C: Clock> BitcoinWallet<K, C> {
    /// Loads the wallet from `kv`, or creates it if the store is empty.
    /// Primes balance and history from the stored state (cold restore).
    /// The first sync still reports every stored transaction as created,
    /// like the Liquid wallet: the app's transaction store fills only from
    /// these events, and an import or a wallet delete empties it while this
    /// state stays.
    pub async fn connect(
        credentials: &WalletCredentials,
        kv: K,
        clock: C,
        endpoints: EndpointResolver,
    ) -> Result<Self> {
        if credentials.is_absent() {
            return Err(Error::Credential("mnemonic is empty".into()));
        }
        let network = credentials.network;
        let desc =
            bitcoin_descriptors(&credentials.mnemonic, network).map_err(|e| svc(format!("bdk init failed: {e}")))?;
        let state_key = state::StateKey::of(&desc, network)?;
        let stored = state::load(&kv, &state_key).await?;
        let (wallet, persisted) = match stored.changeset {
            Some(cs) => {
                // BDK takes owned descriptors: these copies, like those in
                // `create`, are out of reach of the zeroing.
                let loaded = Wallet::load()
                    .descriptor(KeychainKind::External, Some(desc.external.to_string()))
                    .descriptor(KeychainKind::Internal, Some(desc.internal.to_string()))
                    .check_network(bitcoin_network(network))
                    .lookahead(LOOKAHEAD)
                    .load_wallet_no_persist(cs.clone());
                match loaded {
                    Ok(Some(w)) => (w, cs),
                    Ok(None) => (Self::create(&desc.external, &desc.internal, network)?, ChangeSet::default()),
                    // The plain state of an earlier release holds another
                    // wallet, for example the one the device had before a new
                    // wallet was created or imported: its key did not depend
                    // on the wallet. The state is a chain cache, so this
                    // wallet starts fresh, overwrites it below, and the first
                    // full scan rebuilds it.
                    Err(LoadError::Mismatch(_)) => {
                        (Self::create(&desc.external, &desc.internal, network)?, ChangeSet::default())
                    }
                    Err(e) => return Err(svc(format!("bdk init failed: {e}"))),
                }
            }
            None => (Self::create(&desc.external, &desc.internal, network)?, ChangeSet::default()),
        };
        let now = clock.now_ms();
        let signers = build_signers(&desc, network)?;
        let mut this = Self {
            wallet,
            signers,
            network,
            kv,
            clock,
            persisted,
            state_key,
            endpoints,
            client: None,
            backend: ChainBackend::Esplora,
            #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
            electrum: None,
            #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
            downloads: Downloads::default(),
            needs_full_scan: true,
            progress: ScanProgress::default(),
            stop_gap: DEFAULT_STOP_GAP,
            tracker: TxTracker::new(),
            last_list: Vec::new(),
            last_balance: Balance::default(),
            state: ServiceState::default(),
            drafts: DraftBook::default(),
            bump_drafts: DraftBook::default(),
            replaced_for_good: HashSet::new(),
        };
        this.persist().await?;
        if stored.legacy {
            // Best effort: until a connect moves it, the plain copy stays and
            // the wallet still opens.
            let _ = state::retire_legacy(&this.kv, &this.state_key, &this.persisted).await;
        }
        this.refresh_cache(now);
        this.state = ServiceState { lifecycle: ServiceLifecycle::Connected, failure: None, last_sync_at_ms: None };
        Ok(this)
    }

    fn create(external: &str, internal: &str, network: AppNetwork) -> Result<Wallet> {
        Wallet::create(external.to_owned(), internal.to_owned())
            .network(bitcoin_network(network))
            .lookahead(LOOKAHEAD)
            .create_wallet_no_persist()
            .map_err(|e| svc(format!("bdk init failed: {e}")))
    }

    /// Switches the chain backend. Drops cached connections.
    ///
    /// Electrum needs the `electrum` feature and a native target. Pair the
    /// switch with matching endpoints, for example
    /// [`EndpointResolver::with_electrum_defaults`].
    pub fn set_backend(&mut self, backend: ChainBackend, endpoints: EndpointResolver) -> Result<()> {
        ensure_backend_supported(&backend)?;
        self.backend = backend;
        self.endpoints = endpoints;
        self.client = None;
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        {
            self.electrum = None;
        }
        Ok(())
    }

    /// Current chain backend.
    pub fn backend(&self) -> &ChainBackend {
        &self.backend
    }

    /// Electrum client for the current endpoint, connecting if needed.
    #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
    async fn electrum_client(&mut self, config: &ElectrumConfig, what: &str) -> Result<BitcoinElectrum> {
        let url = self.endpoints.current(CHAIN)?.to_owned();
        if let Some(c) = &self.electrum {
            if c.url() == url {
                return Ok(c.clone());
            }
        }
        match BitcoinElectrum::connect(&url, config, self.downloads.clone()).await {
            Ok(c) => {
                c.remember(self.wallet.tx_graph());
                self.electrum = Some(c.clone());
                Ok(c)
            }
            Err(e) => Err(self.net_err(what, e)),
        }
    }

    /// Records an Electrum failure. Drops the connection so the next call
    /// reconnects, possibly to the next endpoint.
    #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
    fn electrum_err(&mut self, what: &str, e: impl std::fmt::Display) -> Error {
        self.electrum = None;
        self.net_err(what, e)
    }

    /// What the transactions of `update` spend and the wallet does not hold
    /// yet. It takes the value of every input to tell the fee.
    #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
    fn unknown_spent_outputs(&self, update: &bdk_wallet::Update) -> Vec<bdk_wallet::bitcoin::OutPoint> {
        let graph = self.wallet.tx_graph();
        let spent = update.tx_update.txs.iter().filter(|tx| !tx.is_coinbase()).flat_map(|tx| &tx.input);
        spent.map(|i| i.previous_output).filter(|o| graph.get_txout(*o).is_none()).collect()
    }

    /// Fetches a scan update through the configured backend.
    async fn fetch_update(&mut self, full: bool, start_s: u64) -> Result<bdk_wallet::Update> {
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let ChainBackend::Electrum(config) = self.backend.clone() {
            let client = self.electrum_client(&config, "bdk sync failed").await?;
            client.follow(&self.progress);
            let scanned = if full {
                client.full_scan(self.wallet.start_full_scan_at(start_s).build(), self.stop_gap).await
            } else {
                client.sync(self.wallet.start_sync_with_revealed_spks_at(start_s).build()).await
            };
            let mut update = scanned.map_err(|e| self.electrum_err("bdk sync failed", e))?;
            let spent = client.outputs(self.unknown_spent_outputs(&update)).await;
            update.tx_update.txouts.extend(spent.map_err(|e| self.electrum_err("bdk sync failed", e))?);
            return Ok(update);
        }
        let client = self.client()?;
        if full {
            let req = self.wallet.start_full_scan_at(start_s).build();
            match client.full_scan(req, self.stop_gap, PARALLEL_REQUESTS).await {
                Ok(u) => Ok(u.into()),
                Err(e) => Err(self.net_err("bdk sync failed", e)),
            }
        } else {
            let req = self.wallet.start_sync_with_revealed_spks_at(start_s).build();
            match client.sync(req, PARALLEL_REQUESTS).await {
                Ok(u) => Ok(u.into()),
                Err(e) => Err(self.net_err("bdk sync failed", e)),
            }
        }
    }

    /// Tells `progress` how far the first scan is, while it runs.
    pub fn set_progress(&mut self, progress: ScanProgress) {
        self.progress = progress;
    }

    /// True until the first scan ends. That scan reads the whole history, so
    /// bound it with [`ScanProgress::stalled`] and not with a fixed time: a
    /// large wallet would never open.
    pub fn never_synced(&self) -> bool {
        self.wallet.latest_checkpoint().height() == 0
    }

    /// Sets the full-scan stop gap (default 20).
    pub fn set_stop_gap(&mut self, stop_gap: usize) {
        self.stop_gap = stop_gap;
    }

    /// App network of the wallet.
    pub fn network(&self) -> AppNetwork {
        self.network
    }

    /// Service state.
    pub fn state(&self) -> &ServiceState {
        &self.state
    }

    /// Endpoint resolver (for diagnostics).
    pub fn endpoints(&self) -> &EndpointResolver {
        &self.endpoints
    }

    /// Underlying BDK wallet, read-only.
    pub fn bdk(&self) -> &Wallet {
        &self.wallet
    }

    /// Cached transaction list, newest first.
    pub fn list_transactions(&self) -> &[Transaction] {
        &self.last_list
    }

    /// Cached balance.
    pub fn balance(&self) -> &Balance {
        &self.last_balance
    }

    /// Drains queued transaction events.
    pub fn take_events(&mut self) -> Vec<TransactionEvent> {
        self.tracker.take_events()
    }

    /// Writes staged BDK changes, merged into the stored `ChangeSet`.
    pub async fn persist(&mut self) -> Result<()> {
        if let Some(staged) = self.wallet.take_staged() {
            self.persisted.merge(staged);
            state::save(&self.kv, &self.state_key, &self.persisted).await?;
        }
        Ok(())
    }

    fn refresh_cache(&mut self, now_ms: u64) {
        let tip = self.wallet.latest_checkpoint().height();
        let mut mapped: Vec<Transaction> = tx_views(&self.wallet).iter().map(|v| map_tx(v, now_ms, tip)).collect();
        let replaced = replaced_txs(&self.wallet);
        mapped.extend(replaced.iter().map(|r| r.to_transaction(now_ms)));
        self.replaced_for_good =
            replaced.into_iter().filter(|r| r.replacement_confirmed).map(|r| r.view.txid).collect();
        sort_newest_first(&mut mapped);
        self.last_list = mapped;
        self.last_balance = map_balance(&self.wallet.balance(), now_ms);
    }

    fn client(&mut self) -> Result<AsyncClient<NoopSleeper>> {
        let url = self.endpoints.current(CHAIN)?.to_owned();
        match &self.client {
            Some((u, c)) if *u == url => Ok(c.clone()),
            _ => {
                let c = esplora_client(&url)?;
                self.client = Some((url, c.clone()));
                Ok(c)
            }
        }
    }

    fn net_err(&mut self, what: &str, e: impl std::fmt::Display) -> Error {
        self.endpoints.report_failure(CHAIN);
        svc(format!("{what}: {e}"))
    }

    /// Full scan on the first call of the session, then revealed-script
    /// syncs. Applies the update, persists, diffs and queues events.
    /// NOTE: the host bounds it, through [`Self::sync_until`].
    pub async fn sync(&mut self) -> Result<SyncOutcome> {
        self.sync_until(futures::future::pending()).await
    }

    /// [`Self::sync`], stopped when `stop` resolves before the server has
    /// answered.
    ///
    /// Only the scan waits on the network, so only the scan stops: what it
    /// found is applied and stored whole, or not at all. A stopped sync
    /// leaves the wallet as it was, drops the connection, which a blocking
    /// Electrum call may still hold, and fails with [`Error::Timeout`]. The
    /// transactions it downloaded stay for the next one.
    pub async fn sync_until(&mut self, stop: impl std::future::Future<Output = ()>) -> Result<SyncOutcome> {
        let t0 = self.clock.now_ms();
        let start_s = t0 / 1000;
        let full = self.needs_full_scan;
        let _first = self.never_synced().then(|| self.progress.begin());
        let Some(fetched) = unless_stopped(self.fetch_update(full, start_s), stop).await else {
            return Err(self.sync_stopped());
        };
        let update = fetched?;
        self.endpoints.report_success(CHAIN);
        self.progress.at(ScanStep::Saving, 0, None);
        let changed = self.apply_chain_update(update).await?;
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let Some(electrum) = &self.electrum {
            electrum.settle();
        }
        if full {
            self.needs_full_scan = false;
        }
        let end = self.clock.now_ms();
        self.state = ServiceState { lifecycle: ServiceLifecycle::Connected, failure: None, last_sync_at_ms: Some(end) };
        Ok(SyncOutcome { chain: CHAIN, fetched: self.last_list.len(), changed, duration_ms: end.saturating_sub(t0) })
    }

    /// Forgets the connection of a stopped scan, so the next call opens a
    /// new one, and counts the stop as a failure of the endpoint.
    fn sync_stopped(&mut self) -> Error {
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let Some(electrum) = self.electrum.take() {
            electrum.close();
        }
        self.endpoints.report_failure(CHAIN);
        Error::Timeout("bdk sync stopped: no answer from the server in time".into())
    }

    /// Applies what a scan found, persists, queues the history changes,
    /// and settles the journal records of sends replaced for good. Returns
    /// the number of changes.
    async fn apply_chain_update(&mut self, update: bdk_wallet::Update) -> Result<usize> {
        self.wallet.apply_update(update).map_err(|e| svc(format!("bdk sync failed: {e}")))?;
        self.persist().await?;
        let now = self.clock.now_ms();
        self.refresh_cache(now);
        let changed = self.tracker.diff(&self.last_list, now);
        // Best effort: the next sync tries again.
        let _ = self.settle_replaced().await;
        Ok(changed)
    }

    /// Chain tip height.
    pub async fn block_height(&mut self) -> Result<u32> {
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let ChainBackend::Electrum(config) = self.backend.clone() {
            let client = self.electrum_client(&config, "bdk getHeight failed").await?;
            return match client.tip_height().await {
                Ok(h) => {
                    self.endpoints.report_success(CHAIN);
                    Ok(h)
                }
                Err(e) => Err(self.electrum_err("bdk getHeight failed", e)),
            };
        }
        let client = self.client()?;
        match client.get_height().await {
            Ok(h) => {
                self.endpoints.report_success(CHAIN);
                Ok(h)
            }
            Err(e) => Err(self.net_err("bdk getHeight failed", e)),
        }
    }

    /// Fee rates of the chain backend (Electrum or esplora), mapped to
    /// low/medium/fast by [`BitcoinFeeEstimate::from_backend_targets`].
    ///
    /// Fails when the backend gives no rate for one of the speeds: a rate
    /// is never made up.
    pub async fn fee_estimates(&mut self) -> Result<BitcoinFeeEstimate> {
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let ChainBackend::Electrum(config) = self.backend.clone() {
            let client = self.electrum_client(&config, "fee estimates failed").await?;
            return match client.fee_estimates().await {
                Ok(m) => {
                    self.endpoints.report_success(CHAIN);
                    backend_rates(&m)
                }
                Err(e) => Err(self.electrum_err("fee estimates failed", e)),
            };
        }
        let client = self.client()?;
        match client.get_fee_estimates().await {
            Ok(m) => {
                self.endpoints.report_success(CHAIN);
                backend_rates(&m)
            }
            Err(e) => Err(self.net_err("fee estimates failed", e)),
        }
    }

    /// Fee of the PSBT the request would build.
    pub async fn estimate_fee(&mut self, request: &SendRequest) -> Result<FeeEstimate> {
        check_request(request, "estimates")?;
        let reserved = self.reserved_outpoints().await?;
        let psbt = build_psbt(&mut self.wallet, request, &reserved)?;
        self.persist().await?;
        let fee = psbt.fee().map_err(|e| svc(format!("bdk estimateFee failed: {e}")))?;
        Ok(FeeEstimate {
            chain: CHAIN,
            priority: request.fee_priority,
            absolute_fee_sat: fee.to_sat(),
            fee_rate_sat_per_vbyte: request.fee_rate_override_sat_per_vbyte,
            estimated_blocks: None,
        })
    }

    pub fn activity_views(&self) -> (Vec<BdkTxView>, u32) {
        (tx_views(&self.wallet), self.wallet.latest_checkpoint().height())
    }
    /// Exact recipient amount and fee for an unsigned request, including Max.
    pub async fn prepare_exact_send(&mut self, request: &SendRequest) -> Result<(u64, u64)> {
        let reserved = self.reserved_outpoints().await?;
        let psbt = build_psbt(&mut self.wallet, request, &reserved)?;
        self.persist().await?;
        let fee = psbt.fee().map_err(svc)?.to_sat();
        let amount = if request.drain {
            let tx = psbt.clone().extract_tx_unchecked_fee_rate();
            tx.output
                .iter()
                .try_fold(0u64, |sum, o| sum.checked_add(o.value.to_sat()))
                .ok_or_else(|| svc("amount overflow"))?
        } else {
            request.amount_sat
        };
        Ok((amount, fee))
    }
    /// Builds a send for review.
    pub async fn prepare_send(
        &mut self,
        destination: &str,
        amount_sat: u64,
        drain: bool,
        fee_rate_sat_per_vbyte: Option<u64>,
    ) -> Result<PreparedBitcoinSend> {
        let mut req = SendRequest::new(CHAIN, destination, amount_sat);
        req.drain = drain;
        req.fee_rate_override_sat_per_vbyte = fee_rate_sat_per_vbyte.map(|r| r as f64);
        let reserved = self.reserved_outpoints().await?;
        let psbt = build_psbt(&mut self.wallet, &req, &reserved)?;
        self.persist().await?;
        let fee = psbt.fee().map_err(svc)?.to_sat();
        let amount = if drain { drained_amount(&psbt)? } else { amount_sat };
        Ok(PreparedBitcoinSend {
            destination: destination.to_owned(),
            amount_sat: amount,
            network_fee_sat: fee,
            drain,
            fee_rate_sat_per_vbyte,
        })
    }

    /// Next unused receive address.
    pub async fn next_receive_address(
        &mut self,
        asset_id: Option<&str>,
        label: Option<&str>,
    ) -> Result<ReceiveAddress> {
        if let Some(a) = asset_id {
            return Err(svc(format!("bitcoin service does not handle asset receives (got assetId: {a})")));
        }
        let (_, address) = next_fresh_receive_address(&mut self.wallet, FRESH_ADDRESS_CAP)
            .map_err(|e| svc(format!("bdk nextReceiveAddress failed: {e}")))?;
        self.persist().await?;
        let mut r = ReceiveAddress::onchain(CHAIN, address.to_string());
        r.label = label.map(str::to_owned);
        Ok(r)
    }

    /// Next receive address with no on-chain history, with its index.
    ///
    /// Same walk as [`Self::next_receive_address`]: it reveals up to the
    /// chosen index and persists.
    pub async fn next_unused_address(&mut self) -> Result<NextUnusedAddress> {
        let (index, address) = next_fresh_receive_address(&mut self.wallet, FRESH_ADDRESS_CAP)
            .map_err(|e| svc(format!("bdk nextUnusedAddress failed: {e}")))?;
        self.persist().await?;
        Ok(NextUnusedAddress { index, address: address.to_string(), used: false })
    }

    /// Addresses of `keychain` at `start..start + count`. Reveals nothing.
    pub fn derived_addresses(&self, keychain: Keychain, start: u32, count: u32) -> Vec<DerivedAddressInfo> {
        derived_addresses(&self.wallet, keychain, start, count)
    }

    /// Unspent outputs with address, derivation and confirmation.
    pub fn unspent_outputs(&self) -> Vec<WalletUtxoInfo> {
        unspent_outputs(&self.wallet)
    }

    /// Derivation of `address` if the wallet owns it. See [`address_ownership`].
    pub fn is_mine(&self, address: &str) -> Result<Option<AddressOwnership>> {
        address_ownership(&self.wallet, address)
    }

    /// Builds and signs the request. Returns the raw transaction and its fee.
    pub async fn build_signed(&mut self, request: &SendRequest) -> Result<(bdk_wallet::bitcoin::Transaction, u64)> {
        self.build_signed_bounded(request, u64::MAX).await
    }

    /// Enforces the actual transaction fee before signing.
    pub async fn build_signed_bounded(
        &mut self,
        request: &SendRequest,
        max_fee_sat: u64,
    ) -> Result<(bdk_wallet::bitcoin::Transaction, u64)> {
        self.build_signed_authorized(request, max_fee_sat, || Ok(())).await
    }

    async fn build_signed_authorized(
        &mut self,
        request: &SendRequest,
        max_fee_sat: u64,
        authorize: impl FnOnce() -> Result<()> + Send,
    ) -> Result<(bdk_wallet::bitcoin::Transaction, u64)> {
        check_request(request, "sends")?;
        let reserved = self.reserved_outpoints().await?;
        let psbt = build_psbt(&mut self.wallet, request, &reserved)?;
        let actual_sat = psbt.fee().map_err(svc)?.to_sat();
        if actual_sat > max_fee_sat {
            return Err(Error::FeeLimitExceeded { actual_sat, max_sat: max_fee_sat });
        }
        self.persist().await?;
        authorize()?;
        Ok((self.sign(psbt).await?, actual_sat))
    }

    /// Signs `psbt` and extracts the transaction.
    async fn sign(&mut self, mut psbt: Psbt) -> Result<bdk_wallet::bitcoin::Transaction> {
        let signers: Vec<&SignersContainer> = self.signers.iter().collect();
        let finalized = self
            .wallet
            .sign_with_signers(&mut psbt, &signers, SignOptions::default())
            .map_err(|e| svc(format!("bdk sendOnchain failed: {e}")))?;
        if !finalized {
            return Err(svc("bdk sign returned false (watch-only descriptor?)"));
        }
        psbt.extract_tx().map_err(|e| svc(format!("bdk sendOnchain failed: {e}")))
    }

    /// Builds, signs and broadcasts.
    pub async fn send_onchain(&mut self, request: &SendRequest) -> Result<BroadcastResult> {
        self.send_journaled(request, u64::MAX, || Ok(()), OperationKind::BtcSend).await
    }

    pub async fn send_onchain_bounded(&mut self, request: &SendRequest, max_fee_sat: u64) -> Result<BroadcastResult> {
        self.send_onchain_authorized(request, max_fee_sat, || Ok(())).await
    }

    /// Checks host authorization after preparation, immediately before signing.
    pub async fn send_onchain_authorized(
        &mut self,
        request: &SendRequest,
        max_fee_sat: u64,
        authorize: impl FnOnce() -> Result<()> + Send,
    ) -> Result<BroadcastResult> {
        self.send_journaled(request, max_fee_sat, authorize, OperationKind::BtcSend).await
    }

    /// Builds, signs and broadcasts under the operation journal:
    ///
    /// 1. the inputs of sends that may already be on the network are never
    ///    selected;
    /// 2. a record of `kind` is written before signing, `signed` (txid,
    ///    inputs, raw transaction) and `submitting` before the broadcast;
    /// 3. an accepted broadcast is applied to the wallet at once, so the
    ///    next build cannot spend the same coins;
    /// 4. a broadcast that may have reached the network keeps its inputs
    ///    reserved and fails with [`Error::SubmissionUnknown`], never with a
    ///    plain error.
    pub async fn send_journaled(
        &mut self,
        request: &SendRequest,
        max_fee_sat: u64,
        authorize: impl FnOnce() -> Result<()> + Send,
        kind: OperationKind,
    ) -> Result<BroadcastResult> {
        let signed = self.sign_journaled(request, max_fee_sat, None, authorize, kind, None).await?;
        self.submit_journaled(signed).await
    }

    /// Builds and signs `request`, and writes it to the operation journal as
    /// a `kind` operation in the `signed` state, before anything goes out. A
    /// `peg_order_id` ties the record to its peg order.
    ///
    /// It refuses a fee above `max_fee_sat`, and an amount reaching the
    /// destination other than `expected_amount_sat` when one is given (a
    /// drain sends what the coins hold), before anything is signed.
    ///
    /// The coins it spends stay reserved from here on: hand the result to
    /// [`Self::submit_journaled`], or to [`Self::abandon_journaled`] if it
    /// will never be broadcast.
    pub async fn sign_journaled(
        &mut self,
        request: &SendRequest,
        max_fee_sat: u64,
        expected_amount_sat: Option<u64>,
        authorize: impl FnOnce() -> Result<()> + Send,
        kind: OperationKind,
        peg_order_id: Option<&str>,
    ) -> Result<SignedBitcoinSend> {
        let link = peg_order_id.map_or(OpLink::None, OpLink::PegOrder);
        self.sign_linked(request, max_fee_sat, expected_amount_sat, authorize, kind, link).await
    }

    /// [`Self::sign_journaled`], with the journal record tied to `link`.
    async fn sign_linked(
        &mut self,
        request: &SendRequest,
        max_fee_sat: u64,
        expected_amount_sat: Option<u64>,
        authorize: impl FnOnce() -> Result<()> + Send,
        kind: OperationKind,
        link: OpLink<'_>,
    ) -> Result<SignedBitcoinSend> {
        check_request(request, "sends")?;
        let reserved = self.reserved_outpoints().await?;
        let psbt = build_psbt(&mut self.wallet, request, &reserved)?;
        let fee = psbt.fee().map_err(svc)?.to_sat();
        if fee > max_fee_sat {
            return Err(Error::FeeLimitExceeded { actual_sat: fee, max_sat: max_fee_sat });
        }
        let amount = if request.drain { drained_amount(&psbt)? } else { request.amount_sat };
        if let Some(expected_sat) = expected_amount_sat {
            if amount != expected_sat {
                return Err(Error::AmountChanged { expected_sat, actual_sat: amount });
            }
        }
        self.persist().await?;
        authorize()?;
        self.sign_and_journal(psbt, request, amount, fee, kind, link).await
    }

    /// Writes `psbt` to the journal as a `kind` operation tied to `link`,
    /// signs it, and records it `signed`, before anything goes out.
    async fn sign_and_journal(
        &mut self,
        psbt: Psbt,
        request: &SendRequest,
        amount: u64,
        fee: u64,
        kind: OperationKind,
        link: OpLink<'_>,
    ) -> Result<SignedBitcoinSend> {
        let summary = OperationSummary {
            destination: request.destination.clone(),
            asset_id: None,
            amount_sat: request.amount_sat,
            fee_sat: fee,
        };
        let op = match link {
            OpLink::SideshiftDeposit => self.ops().begin_btc_send(SendPurpose::CrossChain, summary).await?,
            _ => self.ops().begin(kind, summary).await?,
        };
        match link {
            OpLink::None | OpLink::SideshiftDeposit => {}
            OpLink::PegOrder(order_id) => {
                self.ops().attach(&op.local_id, None, Some(order_id.to_owned())).await?;
            }
            OpLink::Replaces(txid) => {
                self.ops().record_replaces(&op.local_id, &txid.to_string()).await?;
            }
        }
        let tx = match self.sign(psbt).await {
            Ok(tx) => tx,
            Err(e) => {
                let _ = self.ops().record_failed_before_submit(&op.local_id, &e.to_string()).await;
                return Err(e);
            }
        };
        let txid = tx.compute_txid().to_string();
        let inputs = tx.input.iter().map(|i| i.previous_output.to_string()).collect();
        let raw = bdk_wallet::bitcoin::consensus::encode::serialize_hex(&tx);
        // Written before any network call: a kill from here on leaves a
        // record the next start reads as unknown.
        self.ops().record_signed(&op.local_id, &txid, inputs, raw).await?;
        Ok(SignedBitcoinSend {
            op_id: op.local_id,
            txid,
            amount_sat: amount,
            fee_sat: fee,
            request: request.clone(),
            tx,
            replaces: match link {
                OpLink::Replaces(txid) => Some(txid),
                _ => None,
            },
        })
    }

    /// Signs and journals the peg-in funding of order `order_id` as
    /// `prepared` quoted it: the transaction is built again, and refused
    /// with a higher fee or another amount.
    pub async fn sign_peg_funding(
        &mut self,
        prepared: &PreparedBitcoinSend,
        order_id: &str,
    ) -> Result<SignedBitcoinSend> {
        let mut request = SendRequest::new(CHAIN, prepared.destination.clone(), prepared.amount_sat);
        request.drain = prepared.drain;
        request.fee_rate_override_sat_per_vbyte = prepared.fee_rate_sat_per_vbyte.map(|r| r as f64);
        let (max_fee, amount) = (prepared.network_fee_sat, Some(prepared.amount_sat));
        self.sign_journaled(&request, max_fee, amount, || Ok(()), OperationKind::PegIn, Some(order_id)).await
    }

    /// Signs and journals the deposit of a SideShift shift as `prepared`
    /// quoted it: the transaction is built again, and refused with a higher
    /// fee or another amount. The journal records it as a SideShift deposit
    /// ([`SendPurpose::CrossChain`]): while its outcome is unknown no other
    /// SideShift deposit leaves the wallet, and its fee is never bumped. A
    /// drain is refused: a shift takes the exact amount it quoted.
    pub async fn sign_sideshift_deposit(&mut self, prepared: &PreparedBitcoinSend) -> Result<SignedBitcoinSend> {
        if prepared.drain {
            return Err(Error::invalid("a SideShift deposit pays an exact amount"));
        }
        let mut request = SendRequest::new(CHAIN, prepared.destination.clone(), prepared.amount_sat);
        request.fee_rate_override_sat_per_vbyte = prepared.fee_rate_sat_per_vbyte.map(|r| r as f64);
        let (max_fee, amount) = (prepared.network_fee_sat, Some(prepared.amount_sat));
        self.sign_linked(&request, max_fee, amount, || Ok(()), OperationKind::BtcSend, OpLink::SideshiftDeposit).await
    }

    /// Builds `request` for review and keeps the unsigned transaction. The
    /// draft shows what that transaction pays, and [`Self::send_draft`]
    /// signs it as it is: a drain sends what the coins held at review, and
    /// a deposit that arrives later stays in the wallet.
    pub async fn prepare_draft(&mut self, request: &SendRequest) -> Result<SendDraft> {
        check_request(request, "sends")?;
        let reserved = self.reserved_outpoints().await?;
        let psbt = build_psbt(&mut self.wallet, request, &reserved)?;
        self.persist().await?;
        let script = destination_script(&self.wallet, request)?;
        let fee_sat = psbt.fee().map_err(svc)?.to_sat();
        let amount_sat = paid_to(&psbt, &script)?;
        let inputs = psbt.unsigned_tx.input.iter().map(|i| i.previous_output.to_string()).collect();
        let mut reviewed = request.clone();
        reviewed.amount_sat = amount_sat;
        let draft = BitcoinDraft { psbt, request: reviewed, script, amount_sat, fee_sat };
        let (draft_id, expires_at_ms) = self.drafts.insert(self.clock.now_ms(), draft);
        Ok(SendDraft {
            draft_id,
            chain: CHAIN,
            destination: request.destination.clone(),
            asset_id: None,
            amount_sat,
            fee_sat,
            drain: request.drain,
            inputs,
            expires_at_ms,
            fee_asset_id: None,
            asset_fee_sat: None,
        })
    }

    /// Signs and journals the draft `draft_id` as it was reviewed.
    ///
    /// Refused with [`Error::DraftStale`], before anything is signed or
    /// journaled, when the draft is unknown (another wallet, an earlier
    /// run), expired, or spends a coin the wallet can no longer spend:
    /// spent by another transaction, or reserved by a send that may be on
    /// the network. A draft is taken once, whatever the outcome.
    pub async fn sign_draft(&mut self, draft_id: &str) -> Result<SignedBitcoinSend> {
        let draft = self.drafts.take(draft_id, self.clock.now_ms())?;
        let reserved = self.reserved_outpoints().await?;
        for input in &draft.psbt.unsigned_tx.input {
            let coin = input.previous_output;
            if reserved.contains(&coin) || self.wallet.get_utxo(coin).is_none() {
                return Err(stale(format!("coin {coin} is no longer available")));
            }
        }
        draft.check_reviewed()?;
        let BitcoinDraft { psbt, request, amount_sat, fee_sat, .. } = draft;
        self.sign_and_journal(psbt, &request, amount_sat, fee_sat, OperationKind::BtcSend, OpLink::None).await
    }

    /// [`Self::sign_draft`], then [`Self::submit_journaled`].
    pub async fn send_draft(&mut self, draft_id: &str) -> Result<BroadcastResult> {
        let signed = self.sign_draft(draft_id).await?;
        self.submit_journaled(signed).await
    }

    /// Drops a send signed by [`Self::sign_journaled`] that will never be
    /// broadcast: the journal records it as failed before submit, and its
    /// coins are free again.
    pub async fn abandon_journaled(&self, signed: SignedBitcoinSend, reason: &str) -> Result<()> {
        self.ops().record_failed_before_submit(&signed.op_id, reason).await.map(|_| ())
    }

    /// Broadcasts a send signed by [`Self::sign_journaled`]. See
    /// [`Self::send_journaled`] for what each answer leaves in the journal.
    pub async fn submit_journaled(&mut self, signed: SignedBitcoinSend) -> Result<BroadcastResult> {
        let SignedBitcoinSend { op_id, txid, fee_sat: fee, request, tx, replaces, .. } = signed;
        let op_id = op_id.as_str();
        let request = &request;
        self.ops().record_submitting(op_id).await?;
        match self.broadcast_tx(&tx).await {
            Ok(()) => {}
            Err(BroadcastFailure::Rejected(message)) => {
                let _ = self.ops().record_rejected(op_id, &message).await;
                return Err(svc(format!("bdk sendOnchain failed: broadcast rejected: {message}")));
            }
            Err(BroadcastFailure::Unknown(message)) => {
                let _ = self.ops().record_unknown(op_id, &message).await;
                return Err(Error::SubmissionUnknown { chain: CHAIN, message });
            }
        }
        self.endpoints.report_success(CHAIN);
        let now = self.clock.now_ms();
        // The wallet sees its coins spent before any sync, so the next build
        // cannot pick them again. Best effort: the money already left, and
        // the journal keeps the inputs reserved meanwhile. A fee bump must
        // read newer than what it replaces, or the wallet keeps that one as
        // the live transaction.
        let replaced_seen_s = replaces.and_then(|r| self.wallet.tx_graph().get_tx_node(r)).and_then(|n| n.last_seen);
        let seen_s = replaced_seen_s.map_or(now / 1000, |s| (now / 1000).max(s + 1));
        self.wallet.apply_unconfirmed_txs([(tx.clone(), seen_s)]);
        let _ = self.persist().await;
        let _ = self.ops().record_submitted(op_id).await;
        // NOTE: amount is the requested amount even for a drain, by design.
        // The request of a draft carries the amount it pays.
        let mut mapped = Transaction::new(
            txid.clone(),
            CHAIN,
            TransactionDirection::Outgoing,
            TransactionStatus::Pending,
            request.amount_sat as i64,
            fee as i64,
            now,
        );
        mapped.address = Some(request.destination.clone());
        mapped.label = request.label.clone();
        mapped.source = Some(TransactionSource::Bdk);
        self.tracker.force_register(&mapped, now);
        if replaces.is_some() {
            // The transaction it replaces now reads replaced: that change
            // goes out with the new send, before any sync.
            self.refresh_cache(now);
            self.tracker.diff(&self.last_list, now);
        } else {
            self.last_list.insert(0, mapped.clone());
        }
        Ok(BroadcastResult { chain: CHAIN, tx_id: txid, transaction: mapped, fee_paid_sat: Some(fee) })
    }

    /// Journal records of sends that a transaction in a block replaced
    /// move to `replaced`: the fee bump confirmed, or the transaction it
    /// replaced did. Records still in flight stay with their sender.
    async fn settle_replaced(&self) -> Result<()> {
        if self.replaced_for_good.is_empty() {
            return Ok(());
        }
        for op in self.ops().list().await? {
            let lost = op.txid.as_ref().is_some_and(|t| self.replaced_for_good.contains(t));
            if op.kind.wallet() == CHAIN && lost && op.state.can_move_to(OperationState::Replaced) {
                self.ops().record_outcome(&op.local_id, OperationState::Replaced).await?;
            }
        }
        Ok(())
    }

    /// Refuses a fee bump of a peg-in funding or of a SideShift deposit:
    /// the order or the shift records its txid.
    async fn refuse_peg_funding(&self, txid: &Txid) -> Result<()> {
        let txid = txid.to_string();
        let ops = self.ops().list().await?;
        for op in ops.iter().filter(|op| op.txid.as_deref() == Some(txid.as_str())) {
            match (op.kind, op.purpose) {
                (OperationKind::PegIn, _) => return Err(refused(FeeBumpRefusal::PegFunding)),
                (OperationKind::BtcSend, Some(SendPurpose::CrossChain)) => {
                    return Err(refused(FeeBumpRefusal::SideshiftDeposit))
                }
                _ => {}
            }
        }
        Ok(())
    }

    /// What a fee bump of the unconfirmed send `txid` starts from: its fee,
    /// its rate, the lowest rate a bump may pay, and the change that pays
    /// the extra fee.
    ///
    /// Refused with [`Error::FeeBumpRefused`] when the wallet does not
    /// hold `txid` as a live transaction, or it is confirmed, does not
    /// signal replaceability (BIP125), spends a coin of another wallet, or
    /// funds a peg-in. A send without change still gets a quote, with no
    /// change, so the host can say why it cannot be sped up.
    pub async fn fee_bump_quote(&self, txid: &str) -> Result<FeeBumpQuote> {
        let target = bump_target(&self.wallet, txid)?;
        self.refuse_peg_funding(&target.txid).await?;
        Ok(target.quote(&self.wallet))
    }

    /// Builds a fee bump of the unconfirmed send `txid` at
    /// `fee_rate_sat_per_vb`, for review, and keeps the unsigned
    /// transaction. [`Self::send_fee_bump`] signs it as it is.
    ///
    /// The bump pays the same recipients the same amounts from the same
    /// coins, and takes the extra fee from the change: it adds no coin.
    /// Refused before anything is built:
    ///
    /// - with [`Error::InvalidFeeRate`] for a rate outside the bounds of
    ///   every Bitcoin send;
    /// - with [`Error::FeeBumpRefused`] as [`Self::fee_bump_quote`] is, and
    ///   also while a send or a bump of this wallet has an unknown outcome
    ///   (a bump is a send again), without change, at a rate that does not
    ///   beat the transaction's own by the incremental relay fee, or at a
    ///   rate the change cannot pay.
    pub async fn prepare_fee_bump(&mut self, txid: &str, fee_rate_sat_per_vb: f64) -> Result<FeeBumpDraft> {
        let rate_kwu = bitcoin_fee_rate::to_sat_per_kwu(fee_rate_sat_per_vb)?;
        let target = bump_target(&self.wallet, txid)?;
        self.refuse_peg_funding(&target.txid).await?;
        if self.ops().blocking(CHAIN, SpendKind::Send).await?.is_some() {
            return Err(refused(FeeBumpRefusal::OperationPending));
        }
        if target.change_sat.is_none() {
            return Err(refused(FeeBumpRefusal::NoChange));
        }
        if rate_kwu < fee_bump::min_rate_sat_per_kwu(target.fee_sat, target.tx.weight().to_wu()) {
            return Err(refused(FeeBumpRefusal::RateTooLow));
        }
        let built = {
            let mut builder = self.wallet.build_fee_bump(target.txid).map_err(bump_build_error)?;
            builder.fee_rate(FeeRate::from_sat_per_kwu(rate_kwu));
            // The coins of the transaction only: the extra fee comes from
            // its change, never from a coin the review did not show.
            builder.manually_selected_only();
            builder.finish().map_err(bump_create_error)
        };
        let psbt = built?;
        self.persist().await?;
        let fee_sat = psbt.fee().map_err(svc)?.to_sat();
        target.check_bump(&self.wallet, &psbt.unsigned_tx, fee_sat)?;
        let inputs = psbt.unsigned_tx.input.iter().map(|i| i.previous_output.to_string()).collect();
        let destination = target.destination(&self.wallet);
        let amount_sat = target.amount_sat();
        let draft = BumpDraft { psbt, replaces: target.txid, destination: destination.clone(), amount_sat, fee_sat };
        let (draft_id, expires_at_ms) = self.bump_drafts.insert(self.clock.now_ms(), draft);
        Ok(FeeBumpDraft {
            draft_id,
            replaces_txid: target.txid.to_string(),
            destination,
            amount_sat,
            original_fee_sat: target.fee_sat,
            fee_sat,
            fee_rate_sat_per_vb,
            inputs,
            expires_at_ms,
        })
    }

    /// Signs and journals the fee bump draft `draft_id` as it was
    /// reviewed: a [`OperationKind::BtcFeeBump`] record that names the
    /// transaction it replaces.
    ///
    /// Refused before anything is signed or journaled: with
    /// [`Error::DraftStale`] when the draft is unknown or expired, or the
    /// transaction it replaces confirmed or was replaced meanwhile; with
    /// [`Error::FeeBumpRefused`] while a send or a bump of this wallet has
    /// an unknown outcome; and when the transaction differs from its review.
    /// A draft is taken once, whatever the outcome.
    pub async fn sign_fee_bump(&mut self, draft_id: &str) -> Result<SignedBitcoinSend> {
        let draft = self.bump_drafts.take(draft_id, self.clock.now_ms())?;
        let target = match bump_target(&self.wallet, &draft.replaces.to_string()) {
            Ok(target) => target,
            Err(Error::FeeBumpRefused { reason }) => {
                return Err(stale(format!("the transaction can no longer be bumped: {reason}")));
            }
            Err(e) => return Err(e),
        };
        if self.ops().blocking(CHAIN, SpendKind::Send).await?.is_some() {
            return Err(refused(FeeBumpRefusal::OperationPending));
        }
        let fee_sat = draft.psbt.fee().map_err(svc)?.to_sat();
        if fee_sat > draft.fee_sat {
            return Err(Error::FeeLimitExceeded { actual_sat: fee_sat, max_sat: draft.fee_sat });
        }
        target.check_bump(&self.wallet, &draft.psbt.unsigned_tx, fee_sat)?;
        let BumpDraft { psbt, replaces, destination, amount_sat, .. } = draft;
        let request = SendRequest::new(CHAIN, destination, amount_sat);
        let link = OpLink::Replaces(replaces);
        self.sign_and_journal(psbt, &request, amount_sat, fee_sat, OperationKind::BtcFeeBump, link).await
    }

    /// [`Self::sign_fee_bump`], then [`Self::submit_journaled`]. Once the
    /// bump is accepted, the transaction it replaces reads
    /// [`TransactionStatus::Replaced`] in the history.
    pub async fn send_fee_bump(&mut self, draft_id: &str) -> Result<BroadcastResult> {
        let signed = self.sign_fee_bump(draft_id).await?;
        self.submit_journaled(signed).await
    }

    /// The journal, with the time of the wallet's clock now.
    fn ops(&self) -> OperationJournal<K, At> {
        OperationJournal::new(self.kv.clone(), At(self.clock.now_ms()))
    }

    /// Outpoints of Bitcoin sends that may already be on the network or are
    /// about to be: no new transaction may spend them until the reconciler
    /// proves they were not sent.
    pub async fn reserved_outpoints(&self) -> Result<Vec<bdk_wallet::bitcoin::OutPoint>> {
        let mut out = Vec::new();
        for op in self.ops().list().await? {
            if op.kind.wallet() != CHAIN || !op.state.reserves_inputs() {
                continue;
            }
            out.extend(op.inputs.iter().filter_map(|i| bdk_wallet::bitcoin::OutPoint::from_str(i).ok()));
        }
        Ok(out)
    }

    /// Broadcasts through the configured backend. A node answer that the
    /// transaction is already there counts as accepted.
    async fn broadcast_tx(
        &mut self,
        tx: &bdk_wallet::bitcoin::Transaction,
    ) -> std::result::Result<(), BroadcastFailure> {
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let ChainBackend::Electrum(config) = self.backend.clone() {
            let client = match self.electrum_client(&config, "bdk sendOnchain failed").await {
                Ok(c) => c,
                // Nothing was sent: the connection never opened.
                Err(e) => return Err(BroadcastFailure::Unknown(e.to_string())),
            };
            return match client.broadcast(tx.clone()).await {
                Ok(_) => Ok(()),
                Err(e) => {
                    let text = e.to_string();
                    let outcome = classify_broadcast(&text, electrum_refusal(&text));
                    if matches!(outcome, Err(BroadcastFailure::Unknown(_))) {
                        self.electrum = None;
                        self.endpoints.report_failure(CHAIN);
                    }
                    outcome
                }
            };
        }
        let client = match self.client() {
            Ok(c) => c,
            Err(e) => return Err(BroadcastFailure::Unknown(e.to_string())),
        };
        match client.broadcast(tx).await {
            Ok(()) => Ok(()),
            Err(esplora_client::Error::HttpResponse { status, message }) => {
                classify_broadcast(&message, (400..500).contains(&status))
            }
            Err(e) => {
                self.endpoints.report_failure(CHAIN);
                Err(BroadcastFailure::Unknown(e.to_string()))
            }
        }
    }

    /// Adds a transaction broadcast elsewhere. Idempotent by id.
    pub fn register_external_broadcast(&mut self, tx: Transaction) {
        if tx.chain != CHAIN {
            return;
        }
        let now = self.clock.now_ms();
        if self.tracker.register(&tx, now) {
            self.last_list.insert(0, tx);
        }
    }
}

#[cfg(test)]
mod tests {
    use std::future::{ready, Future};

    use futures::future::Either;

    use super::*;
    use crate::ports::MaybeSend;
    use crate::testing::{block_on, FixedClock, MemoryKv};

    const ABANDON: &str =
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

    fn view(sent: u64, received: u64, fee: Option<u64>, time: Option<u64>) -> BdkTxView {
        BdkTxView {
            txid: "t".into(),
            sent_sat: sent,
            received_sat: received,
            fee_sat: fee,
            confirmation_time_s: time,
            confirmation_height: time.map(|_| 800_000),
        }
    }

    #[test]
    fn map_tx_classification() {
        let t = map_tx(&view(0, 5_000, None, Some(1_700_000_000)), 9, 800_000);
        assert_eq!(t.direction, TransactionDirection::Incoming);
        assert_eq!((t.amount_sat, t.fee_sat), (5_000, 0));
        assert_eq!((t.status, t.confirmations, t.timestamp_ms), (TransactionStatus::Confirmed, 1, 1_700_000_000_000));
        assert_eq!(t.source, Some(TransactionSource::Bdk));

        let t = map_tx(&view(10_000, 0, Some(200), None), 9, 800_000);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::Outgoing, 10_000));
        assert_eq!((t.status, t.confirmations, t.timestamp_ms), (TransactionStatus::Pending, 0, 9));

        // Payment with change: sent 10_000, change 3_000, fee 200.
        let t = map_tx(&view(10_000, 3_000, Some(200), None), 9, 800_000);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::Outgoing, 7_000));

        // Consolidation: change equals inputs minus fee.
        let t = map_tx(&view(10_000, 9_800, Some(200), None), 9, 800_000);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::SelfTransfer, 200));
        // Slack: fee 5_000 -> slack 50.
        let t = map_tx(&view(100_000, 94_950, Some(5_000), None), 9, 800_000);
        assert_eq!(t.direction, TransactionDirection::SelfTransfer);
        let t = map_tx(&view(100_000, 94_900, Some(5_000), None), 9, 800_000);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::Outgoing, 5_100));

        // Received more than sent (payjoin-like).
        let t = map_tx(&view(1_000, 4_000, Some(100), None), 9, 800_000);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::Incoming, 3_000));

        let t = map_tx(&view(0, 0, None, None), 9, 800_000);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::Internal, 0));
    }

    #[test]
    fn map_balance_sums_pending() {
        let b = bdk_wallet::Balance {
            immature: Amount::from_sat(1),
            trusted_pending: Amount::from_sat(10),
            untrusted_pending: Amount::from_sat(100),
            confirmed: Amount::from_sat(1_000),
        };
        let m = map_balance(&b, 7);
        assert_eq!(m.assets.len(), 1);
        let a = &m.assets[0];
        assert_eq!((a.amount_sat, a.pending_sat, a.asset_id.clone()), (1_111, 111, None));
        assert_eq!(a.ticker.as_deref(), Some("BTC"));
        assert_eq!(m.snapshot_at_ms, 7);
    }

    fn creds() -> WalletCredentials {
        WalletCredentials { mnemonic: ABANDON.into(), network: AppNetwork::Mainnet }
    }

    fn connect(kv: MemoryKv) -> BitcoinWallet<MemoryKv, FixedClock> {
        block_on(BitcoinWallet::connect(
            &creds(),
            kv,
            FixedClock::new(1_000),
            EndpointResolver::with_defaults(AppNetwork::Mainnet),
        ))
        .unwrap()
    }

    /// A valid phrase of another wallet (a BIP39 test vector).
    const ZOO: &str = "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong";

    #[test]
    fn starts_fresh_over_the_state_of_another_wallet() {
        // The device kept the state of its previous wallet, as after a new
        // wallet is created or imported on it.
        let kv = MemoryKv::new();
        let previous = WalletCredentials { mnemonic: ZOO.into(), network: AppNetwork::Mainnet };
        block_on(BitcoinWallet::connect(
            &previous,
            kv.clone(),
            FixedClock::new(1_000),
            EndpointResolver::with_defaults(AppNetwork::Mainnet),
        ))
        .unwrap();
        let foreign = block_on(kv.get(STATE_KEY)).unwrap();

        connect(kv.clone());

        // The store now holds this wallet, so the next connect loads it as
        // it is.
        let own = block_on(kv.get(STATE_KEY)).unwrap();
        assert_ne!(own, foreign);
        connect(kv.clone());
        assert_eq!(block_on(kv.get(STATE_KEY)).unwrap(), own);
    }

    #[test]
    fn reports_the_stored_history_on_the_first_sync() {
        // The device kept the state of this same wallet, as after it is
        // deleted and imported again. The import emptied the app's
        // transaction store, which only fills from these events.
        let kv = MemoryKv::new();
        let mut w = connect(kv.clone());
        fund(&mut w, 42_000);
        block_on(w.persist()).unwrap();
        let id = w.list_transactions()[0].id.clone();

        let mut restored = connect(kv);
        // The history shows before the first sync.
        assert_eq!(restored.list_transactions()[0].id, id);
        // The first sync diffs the history once the chain update is applied.
        let history = restored.list_transactions().to_vec();
        assert_eq!(restored.tracker.diff(&history, 2_000), 1);
        let events = restored.take_events();
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].kind, crate::domain::TransactionEventKind::Created);
        assert_eq!(events[0].transaction.id, id);
    }

    #[test]
    fn bounded_sign_rejects_fee_before_signing() {
        let mut w = connect(MemoryKv::new());
        fund(&mut w, 100_000);
        let mut request = SendRequest::new(ChainId::Bitcoin, ADDR1, 10_000);
        request.fee_rate_override_sat_per_vbyte = Some(2.0);
        let error = block_on(w.build_signed_bounded(&request, 0)).unwrap_err();
        assert!(matches!(error, Error::FeeLimitExceeded { max_sat: 0, .. }));
        let (_, fee) = block_on(w.build_signed_bounded(&request, 10_000)).unwrap();
        assert!(fee > 0 && fee < 10_000);
        assert!(block_on(w.build_signed_bounded(&request, fee)).is_ok());
        let canceled = block_on(w.build_signed_authorized(&request, fee, || Err(Error::Session("locked".into()))));
        assert!(matches!(canceled, Err(Error::Session(_))));
    }

    #[test]
    fn receive_addresses_advance_and_persist() {
        let kv = MemoryKv::new();
        let mut w = connect(kv.clone());
        assert!(w.state().is_operational());
        let a0 = block_on(w.next_receive_address(None, Some("x"))).unwrap();
        assert_eq!(a0.address.as_deref(), Some("bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu"));
        assert_eq!(a0.label.as_deref(), Some("x"));
        // Unused address is handed out again.
        let again = block_on(w.next_receive_address(None, None)).unwrap();
        assert_eq!(again.address, a0.address);
        assert!(block_on(w.next_receive_address(Some("lbtc"), None)).is_err());

        // ChangeSet roundtrip: reload from the same store.
        assert_eq!(stored_state(&kv).indexer.last_revealed.len(), 1);
        drop(w);
        let w2 = connect(kv.clone());
        assert_eq!(w2.bdk().derivation_index(KeychainKind::External), Some(0));
        assert!(w2.list_transactions().is_empty());
        assert_eq!(w2.balance().total_sat_for_chain(ChainId::Bitcoin), 0);
    }

    #[test]
    fn rejects_other_chains_and_assets_and_bad_addresses() {
        let mut w = connect(MemoryKv::new());
        let liquid = SendRequest::new(ChainId::Liquid, "lq1x", 1);
        let e = block_on(w.estimate_fee(&liquid)).unwrap_err();
        assert!(e.to_string().contains("only handles Bitcoin on-chain estimates (got: liquid)"), "{e}");
        let mut asset = SendRequest::new(ChainId::Bitcoin, "bc1q", 1);
        asset.asset_id = Some("x".into());
        assert!(block_on(w.send_onchain(&asset)).unwrap_err().to_string().contains("asset sends"));
        let bad = SendRequest::new(ChainId::Bitcoin, "not-an-address", 1);
        assert!(block_on(w.estimate_fee(&bad)).unwrap_err().to_string().contains("invalid address"));
        let testnet = SendRequest::new(ChainId::Bitcoin, "tb1qcr8te4kr609gcawutmrza0j4xv80jy8zeqchgx", 1);
        assert!(block_on(w.estimate_fee(&testnet)).unwrap_err().to_string().contains("invalid address"));
        // Empty wallet cannot fund a send.
        let mut ok = SendRequest::new(ChainId::Bitcoin, "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g", 1_000);
        ok.fee_rate_override_sat_per_vbyte = Some(2.0);
        assert!(block_on(w.estimate_fee(&ok)).unwrap_err().to_string().contains("bdk build PSBT failed"));
    }

    // BDK's default rate is 1 sat/vB: a send built at it may never confirm,
    // and the user never chose it. Every way of building refuses instead.
    #[test]
    fn a_send_without_a_fee_rate_builds_nothing() {
        let mut w = connect(MemoryKv::new());
        fund(&mut w, 100_000);
        let send = SendRequest::new(ChainId::Bitcoin, ADDR1, 10_000);
        let mut drain = send.clone();
        drain.drain = true;

        for request in [&send, &drain] {
            assert_eq!(block_on(w.estimate_fee(request)).unwrap_err(), Error::FeeRateRequired);
            assert_eq!(block_on(w.prepare_exact_send(request)).unwrap_err(), Error::FeeRateRequired);
            assert_eq!(block_on(w.prepare_draft(request)).unwrap_err(), Error::FeeRateRequired);
            assert_eq!(block_on(w.build_signed_bounded(request, u64::MAX)).unwrap_err(), Error::FeeRateRequired);
        }
        // A peg-in funding quoted without a rate.
        assert_eq!(block_on(w.prepare_send(ADDR1, 10_000, false, None)).unwrap_err(), Error::FeeRateRequired);
        assert_eq!(block_on(w.prepare_send(ADDR1, 0, true, None)).unwrap_err(), Error::FeeRateRequired);

        // The same send with a rate builds.
        let mut rated = send;
        rated.fee_rate_override_sat_per_vbyte = Some(3.0);
        assert!(block_on(w.prepare_draft(&rated)).is_ok());
    }

    // BDK takes any rate: NaN and 0 built a send with no fee, and 0.05
    // sat/vB one that no node relays. Every way of building refuses a rate
    // outside the bounds, with an error of its own.
    #[test]
    fn a_send_at_an_invalid_fee_rate_builds_nothing() {
        let mut w = connect(MemoryKv::new());
        fund(&mut w, 2_000_000);
        let invalid = |e: Error| matches!(e, Error::InvalidFeeRate { chain: ChainId::Bitcoin, .. });
        for rate in [f64::NAN, -1.0, 0.0, f64::INFINITY, 1e6, 0.05] {
            let mut send = SendRequest::new(ChainId::Bitcoin, ADDR1, 10_000);
            send.fee_rate_override_sat_per_vbyte = Some(rate);
            let mut drain = send.clone();
            drain.drain = true;
            for request in [&send, &drain] {
                assert!(invalid(block_on(w.estimate_fee(request)).unwrap_err()), "{rate}");
                assert!(invalid(block_on(w.prepare_exact_send(request)).unwrap_err()), "{rate}");
                assert!(invalid(block_on(w.prepare_draft(request)).unwrap_err()), "{rate}");
                assert!(invalid(block_on(w.build_signed_bounded(request, u64::MAX)).unwrap_err()), "{rate}");
            }
        }
        // A peg-in funding quoted at 0 or at 10^6 sat/vB.
        assert!(invalid(block_on(w.prepare_send(ADDR1, 10_000, false, Some(0))).unwrap_err()));
        assert!(invalid(block_on(w.prepare_send(ADDR1, 0, true, Some(1_000_000))).unwrap_err()));

        // Both ends of the app's rate editor build.
        for rate in [0.1, 9_999.0] {
            let mut send = SendRequest::new(ChainId::Bitcoin, ADDR1, 10_000);
            send.fee_rate_override_sat_per_vbyte = Some(rate);
            assert!(block_on(w.prepare_draft(&send)).is_ok(), "{rate}");
        }
    }

    #[test]
    fn register_external_broadcast_is_idempotent() {
        let mut w = connect(MemoryKv::new());
        let tx = Transaction::new(
            "ext",
            ChainId::Bitcoin,
            TransactionDirection::Outgoing,
            TransactionStatus::Pending,
            5,
            1,
            1,
        );
        w.register_external_broadcast(tx.clone());
        w.register_external_broadcast(tx.clone());
        let mut liquid = tx;
        liquid.chain = ChainId::Liquid;
        liquid.id = "l".into();
        w.register_external_broadcast(liquid);
        assert_eq!(w.list_transactions().len(), 1);
        assert_eq!(w.take_events().len(), 1);
    }

    #[test]
    fn corrupt_changeset_is_a_storage_error() {
        let kv = MemoryKv::new();
        block_on(kv.put(CHANGESET_KEY, b"{not json".to_vec())).unwrap();
        let r = block_on(BitcoinWallet::connect(
            &creds(),
            kv,
            FixedClock::new(0),
            EndpointResolver::with_defaults(AppNetwork::Mainnet),
        ));
        assert!(matches!(r, Err(Error::Storage(_))));
    }

    // ───────────────────────────── confirmations

    #[test]
    fn map_tx_counts_confirmations_from_the_tip() {
        // In the block at 800 000.
        let confirmed = view(0, 5_000, None, Some(1_700_000_000));
        let at = |tip| map_tx(&confirmed, 9, tip).confirmations;
        assert_eq!(at(800_000), 1);
        assert_eq!(at(800_001), 2);
        assert_eq!(at(800_004), 5);
        assert_eq!(at(800_005), SETTLED_CONFIRMATIONS);
        assert_eq!(at(900_000), SETTLED_CONFIRMATIONS);
        // A tip behind the block still counts the block itself.
        assert_eq!(at(799_990), 1);
        assert_eq!(map_tx(&view(10_000, 0, Some(200), None), 9, 800_005).confirmations, 0);
    }

    /// A scan that finds the chain at `height`, with `txid` in that block
    /// when given.
    fn scan_to(w: &mut BitcoinWallet<MemoryKv, FixedClock>, height: u32, confirms: Option<&str>) {
        use bdk_wallet::bitcoin::hashes::Hash;
        use bdk_wallet::bitcoin::BlockHash;
        use bdk_wallet::chain::{BlockId, ConfirmationBlockTime, TxUpdate};
        let block_id = BlockId { height, hash: BlockHash::from_byte_array([height as u8; 32]) };
        let mut tx_update = TxUpdate::default();
        if let Some(txid) = confirms {
            let anchor = ConfirmationBlockTime { block_id, confirmation_time: 1_700_000_000 };
            tx_update.anchors.insert((anchor, Txid::from_str(txid).unwrap()));
        }
        let chain = Some(w.wallet.latest_checkpoint().insert(block_id));
        let update = bdk_wallet::Update { last_active_indices: Default::default(), tx_update, chain };
        block_on(w.apply_chain_update(update)).unwrap();
    }

    #[test]
    fn each_block_adds_a_confirmation_until_the_send_settles() {
        let mut w = connect(MemoryKv::new());
        fund(&mut w, 42_000);
        let txid = w.list_transactions()[0].id.clone();
        let history = w.list_transactions().to_vec();
        w.tracker.diff(&history, 1_000);
        w.take_events();

        scan_to(&mut w, 100, Some(&txid));
        assert_eq!(w.list_transactions()[0].confirmations, 1);
        assert_eq!(w.take_events()[0].kind, crate::domain::TransactionEventKind::StatusChanged);

        for (tip, count) in [(101, 2), (102, 3), (105, 6)] {
            scan_to(&mut w, tip, None);
            assert_eq!(w.list_transactions()[0].confirmations, count, "tip {tip}");
            let events = w.take_events();
            assert_eq!(events.len(), 1, "tip {tip}");
            assert_eq!(events[0].kind, crate::domain::TransactionEventKind::ConfirmationsChanged);
        }
        // Settled: later blocks change nothing, so they send no event.
        for tip in [106, 150] {
            scan_to(&mut w, tip, None);
            assert_eq!(w.list_transactions()[0].confirmations, SETTLED_CONFIRMATIONS);
            assert!(w.take_events().is_empty(), "tip {tip}");
        }
    }

    // ───────────────────────────── the stored state

    /// The state sealed in `kv`, opened with the key of [`creds`].
    fn stored_state(kv: &MemoryKv) -> ChangeSet {
        let desc = bitcoin_descriptors(ABANDON, AppNetwork::Mainnet).unwrap();
        let key = state::StateKey::of(&desc, AppNetwork::Mainnet).unwrap();
        let sealed = block_on(kv.get(STATE_KEY)).unwrap().expect("a sealed state");
        serde_json::from_slice(&key.open(&sealed).expect("the wallet's key opens it")).unwrap()
    }

    /// The plain state an earlier release stored for this wallet: its first
    /// address handed out and a deposit to it.
    fn legacy_state() -> Vec<u8> {
        let mut w = connect(MemoryKv::new());
        block_on(w.next_receive_address(None, None)).unwrap();
        fund(&mut w, 42_000);
        block_on(w.persist()).unwrap();
        serde_json::to_vec(&w.persisted).unwrap()
    }

    fn holds_the_legacy_wallet(w: &BitcoinWallet<MemoryKv, FixedClock>) -> bool {
        w.list_transactions().len() == 1
            && w.list_transactions()[0].amount_sat == 42_000
            && w.bdk().derivation_index(KeychainKind::External) == Some(0)
    }

    #[test]
    fn the_stored_state_is_sealed() {
        let kv = MemoryKv::new();
        let mut w = connect(kv.clone());
        fund(&mut w, 42_000);
        block_on(w.persist()).unwrap();

        let sealed = block_on(kv.get(STATE_KEY)).unwrap().unwrap();
        assert!(serde_json::from_slice::<serde_json::Value>(&sealed).is_err());
        let text = String::from_utf8_lossy(&sealed);
        for clear in ["xpub", "wpkh", w.list_transactions()[0].id.as_str()] {
            assert!(!text.contains(clear), "{clear}");
        }
        assert_eq!(block_on(kv.get(CHANGESET_KEY)).unwrap(), None);
        assert_eq!(stored_state(&kv), w.persisted);
    }

    #[test]
    fn moves_the_plain_state_of_an_earlier_release() {
        let legacy = legacy_state();
        let kv = MemoryKv::new();
        block_on(kv.put(CHANGESET_KEY, legacy.clone())).unwrap();

        let w = connect(kv.clone());

        assert!(holds_the_legacy_wallet(&w));
        assert_eq!(block_on(kv.get(CHANGESET_KEY)).unwrap(), None);
        assert_eq!(serde_json::to_vec(&stored_state(&kv)).unwrap(), legacy);
        // The next connect opens the sealed state.
        assert!(holds_the_legacy_wallet(&connect(kv)));
    }

    /// A store of an app killed after `ops` calls: every later call fails
    /// and changes nothing.
    #[derive(Clone)]
    struct KilledKv {
        kv: MemoryKv,
        ops: std::sync::Arc<std::sync::atomic::AtomicUsize>,
    }

    impl KilledKv {
        fn after(kv: MemoryKv, ops: usize) -> Self {
            Self { kv, ops: std::sync::Arc::new(ops.into()) }
        }

        /// Takes one call, or `false` once the app is dead.
        fn alive(&self) -> bool {
            use std::sync::atomic::Ordering;
            self.ops.fetch_update(Ordering::SeqCst, Ordering::SeqCst, |n| n.checked_sub(1)).is_ok()
        }

        fn killed(&self) -> bool {
            self.ops.load(std::sync::atomic::Ordering::SeqCst) == 0
        }
    }

    impl KvStore for KilledKv {
        fn get(&self, key: &str) -> impl Future<Output = Result<Option<Vec<u8>>>> + MaybeSend {
            if self.alive() {
                Either::Right(self.kv.get(key))
            } else {
                Either::Left(ready(Err(Error::storage("killed"))))
            }
        }

        fn put(&self, key: &str, value: Vec<u8>) -> impl Future<Output = Result<()>> + MaybeSend {
            if self.alive() {
                Either::Right(self.kv.put(key, value))
            } else {
                Either::Left(ready(Err(Error::storage("killed"))))
            }
        }

        fn delete(&self, key: &str) -> impl Future<Output = Result<()>> + MaybeSend {
            if self.alive() {
                Either::Right(self.kv.delete(key))
            } else {
                Either::Left(ready(Err(Error::storage("killed"))))
            }
        }

        fn list_keys(&self, prefix: &str) -> impl Future<Output = Result<Vec<String>>> + MaybeSend {
            if self.alive() {
                Either::Right(self.kv.list_keys(prefix))
            } else {
                Either::Left(ready(Err(Error::storage("killed"))))
            }
        }
    }

    #[test]
    fn a_move_killed_after_any_call_leaves_a_wallet_that_opens() {
        let legacy = legacy_state();
        let mut cuts = 0;
        loop {
            let kv = MemoryKv::new();
            block_on(kv.put(CHANGESET_KEY, legacy.clone())).unwrap();
            let dying = KilledKv::after(kv.clone(), cuts);
            let _ = block_on(BitcoinWallet::connect(
                &creds(),
                dying.clone(),
                FixedClock::new(1_000),
                EndpointResolver::with_defaults(AppNetwork::Mainnet),
            ));
            let done = !dying.killed();

            // The app starts again on what the store kept.
            let w = connect(kv.clone());
            assert!(holds_the_legacy_wallet(&w), "killed after {cuts} calls");
            assert_eq!(block_on(kv.get(CHANGESET_KEY)).unwrap(), None, "killed after {cuts} calls");
            assert_eq!(serde_json::to_vec(&stored_state(&kv)).unwrap(), legacy, "killed after {cuts} calls");
            if done {
                break;
            }
            cuts += 1;
        }
        // Two reads, the sealed write, its read back and the delete.
        assert!(cuts >= 5, "{cuts}");
    }

    /// A store that damages the sealed state as it writes it.
    #[derive(Clone)]
    struct DamagingKv(MemoryKv);

    impl KvStore for DamagingKv {
        fn get(&self, key: &str) -> impl Future<Output = Result<Option<Vec<u8>>>> + MaybeSend {
            self.0.get(key)
        }

        fn put(&self, key: &str, mut value: Vec<u8>) -> impl Future<Output = Result<()>> + MaybeSend {
            if key == STATE_KEY {
                value[20] ^= 1;
            }
            self.0.put(key, value)
        }

        fn delete(&self, key: &str) -> impl Future<Output = Result<()>> + MaybeSend {
            self.0.delete(key)
        }

        fn list_keys(&self, prefix: &str) -> impl Future<Output = Result<Vec<String>>> + MaybeSend {
            self.0.list_keys(prefix)
        }
    }

    #[test]
    fn keeps_the_plain_state_while_the_sealed_copy_does_not_read_back() {
        let legacy = legacy_state();
        let kv = MemoryKv::new();
        block_on(kv.put(CHANGESET_KEY, legacy.clone())).unwrap();

        let w = block_on(BitcoinWallet::connect(
            &creds(),
            DamagingKv(kv.clone()),
            FixedClock::new(1_000),
            EndpointResolver::with_defaults(AppNetwork::Mainnet),
        ))
        .unwrap();

        assert_eq!(w.list_transactions().len(), 1);
        assert_eq!(block_on(kv.get(CHANGESET_KEY)).unwrap(), Some(legacy));
        // The next connect, on a sound store, still finds the wallet.
        assert!(holds_the_legacy_wallet(&connect(kv)));
    }

    /// Funds the wallet with an unconfirmed output to its first address.
    fn fund(w: &mut BitcoinWallet<MemoryKv, FixedClock>, sats: u64) {
        fund_from(w, sats, 0);
    }

    /// [`fund`] from output `vout` of a foreign transaction, so each `vout`
    /// is another deposit. Returns the new coin.
    fn fund_from(w: &mut BitcoinWallet<MemoryKv, FixedClock>, sats: u64, vout: u32) -> bdk_wallet::bitcoin::OutPoint {
        use bdk_wallet::bitcoin::{absolute, transaction, OutPoint, TxIn, TxOut};
        let to = w.wallet.peek_address(KeychainKind::External, 0).address;
        let tx = bdk_wallet::bitcoin::Transaction {
            version: transaction::Version::TWO,
            lock_time: absolute::LockTime::ZERO,
            input: vec![TxIn {
                previous_output: OutPoint::new(
                    "4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b".parse().unwrap(),
                    vout,
                ),
                ..Default::default()
            }],
            output: vec![TxOut { value: Amount::from_sat(sats), script_pubkey: to.script_pubkey() }],
        };
        let coin = OutPoint::new(tx.compute_txid(), 0);
        w.wallet.apply_unconfirmed_txs([(tx, 1)]);
        w.refresh_cache(5);
        coin
    }

    #[test]
    fn builds_and_signs_sends_and_drains() {
        let mut w = connect(MemoryKv::new());
        fund(&mut w, 100_000);
        assert_eq!(w.balance().pending_sat_for_chain(ChainId::Bitcoin), 100_000);
        assert_eq!(w.list_transactions()[0].direction, TransactionDirection::Incoming);
        let dest = "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g";

        let mut req = SendRequest::new(ChainId::Bitcoin, dest, 30_000);
        req.fee_rate_override_sat_per_vbyte = Some(1.2);
        let est = block_on(w.estimate_fee(&req)).unwrap();
        // One P2WPKH input, two outputs (about 141 vB) at 1.2 sat/vB.
        assert!(est.absolute_fee_sat >= 168 && est.absolute_fee_sat <= 175, "{}", est.absolute_fee_sat);
        assert_eq!(est.fee_rate_sat_per_vbyte, Some(1.2));

        let (tx, fee) = block_on(w.build_signed(&req)).unwrap();
        assert_eq!(tx.output.len(), 2);
        assert!(tx.input[0].witness.len() == 2, "input is signed");
        assert!(tx.output.iter().any(|o| o.value.to_sat() == 30_000));
        assert_eq!(fee, est.absolute_fee_sat);

        // Drain: one output, value = balance - fee, and the prepared amount
        // is that output: what reaches the destination.
        let p = block_on(w.prepare_send(dest, 0, true, Some(3))).unwrap();
        assert!(p.drain);
        assert_eq!(p.amount_sat, 100_000 - p.network_fee_sat);
        let mut drain = SendRequest::new(ChainId::Bitcoin, dest, 0);
        drain.drain = true;
        drain.fee_rate_override_sat_per_vbyte = Some(3.0);
        let (tx, fee) = block_on(w.build_signed(&drain)).unwrap();
        assert_eq!(tx.output.len(), 1);
        assert_eq!(tx.output[0].value.to_sat(), 100_000 - fee);
        assert_eq!(fee, p.network_fee_sat);
    }

    // The minimum depends on the address type: the output size and the
    // size of the input that spends it later set the dust limit.
    #[test]
    fn the_smallest_send_is_the_dust_limit_of_the_address_type() {
        for (address, minimum) in [
            ("bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq", 294),
            ("bc1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3qccfmv3", 330),
            ("bc1p5d7rjq7g6rdk2yhzks9smlaqtedr4dekq08ge8ztwac72sfr9rusxg3297", 330),
            ("3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy", 540),
            ("1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2", 546),
            (" tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx ", 294),
        ] {
            assert_eq!(min_send_sat(address), Some(minimum), "{address}");
        }
        assert_eq!(min_send_sat("not an address"), None);
        assert_eq!(min_send_sat(""), None);
    }

    // The minimum the form shows is the one BDK enforces: one sat below it
    // builds nothing, and the minimum itself builds.
    #[test]
    fn a_send_below_the_minimum_builds_nothing_and_one_at_it_builds() {
        let mut w = connect(MemoryKv::new());
        fund(&mut w, 100_000);
        for dest in [
            "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g",
            "bc1p5d7rjq7g6rdk2yhzks9smlaqtedr4dekq08ge8ztwac72sfr9rusxg3297",
            "1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2",
        ] {
            let minimum = min_send_sat(dest).unwrap();
            let mut req = SendRequest::new(ChainId::Bitcoin, dest, minimum - 1);
            req.fee_rate_override_sat_per_vbyte = Some(1.0);
            let err = block_on(w.estimate_fee(&req)).unwrap_err();
            assert!(err.to_string().contains("dust"), "{dest}: {err}");
            req.amount_sat = minimum;
            assert!(block_on(w.estimate_fee(&req)).is_ok(), "{dest}");
        }
    }

    // Taking the fee out of an amount is refused on every path, before
    // anything is built or journaled. Before, it drained the wallet: asked
    // to send 30 000 of 100 000, it sent 100 000 minus the fee.
    #[test]
    fn a_send_that_subtracts_its_fee_is_refused_and_never_drains() {
        let kv = MemoryKv::new();
        let mut w = connect(kv.clone());
        fund(&mut w, 100_000);
        let mut req = SendRequest::new(ChainId::Bitcoin, "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g", 30_000);
        req.fee_rate_override_sat_per_vbyte = Some(2.0);
        req.subtract_fee_from_amount = true;
        // A drain already pays its fee from what it sends: the flag is
        // refused there too, rather than silently ignored.
        let mut drain = req.clone();
        drain.drain = true;
        let refused = |e: Error| matches!(&e, Error::InvalidInput(m) if m.contains("subtract_fee_from_amount"));

        for r in [&req, &drain] {
            assert!(refused(block_on(w.estimate_fee(r)).unwrap_err()));
            assert!(refused(block_on(w.prepare_exact_send(r)).unwrap_err()));
            assert!(refused(block_on(w.prepare_draft(r)).unwrap_err()));
            assert!(refused(block_on(w.build_signed(r)).unwrap_err()));
            assert!(refused(block_on(w.send_onchain(r)).unwrap_err()));
        }

        assert!(block_on(OperationJournal::new(kv, At(1_000)).list()).unwrap().is_empty());
        // The same amount without the flag: exactly that amount, with change.
        req.subtract_fee_from_amount = false;
        let (tx, fee) = block_on(w.build_signed(&req)).unwrap();
        assert_eq!(tx.output.len(), 2);
        assert!(tx.output.iter().any(|o| o.value.to_sat() == 30_000));
        assert_eq!(tx.output.iter().map(|o| o.value.to_sat()).sum::<u64>(), 100_000 - fee);
    }

    /// Sends from a wallet funded with one output, through the real Electrum
    /// client against a fake server.
    #[cfg(feature = "electrum")]
    mod journaled_sends {
        use std::sync::Arc;
        use std::task::Context;
        use std::time::Instant;

        use futures::FutureExt;
        use serde_json::json;

        use super::*;
        use crate::ports::Timer;
        use crate::store::operations::{At, OperationJournal, OperationState, SpendKind};
        use crate::testing::net::{Broadcast, FakeElectrum, HeldCall};
        use crate::testing::{ManualTimer, ThreadSpawner};

        const DEST: &str = "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g";

        struct Setup {
            w: BitcoinWallet<MemoryKv, FixedClock>,
            kv: MemoryKv,
            electrum: FakeElectrum,
        }

        fn setup() -> Setup {
            let kv = MemoryKv::new();
            let mut w = connect(kv.clone());
            let electrum = FakeElectrum::bitcoin();
            w.set_backend(ChainBackend::Electrum(electrum.config()), electrum.resolver()).unwrap();
            fund(&mut w, 100_000);
            Setup { w, kv, electrum }
        }

        fn request(amount: u64) -> SendRequest {
            let mut r = SendRequest::new(ChainId::Bitcoin, DEST, amount);
            r.fee_rate_override_sat_per_vbyte = Some(2.0);
            r
        }

        fn journal(kv: &MemoryKv) -> OperationJournal<MemoryKv, At> {
            OperationJournal::new(kv.clone(), At(1_000))
        }

        fn inputs(tx: &bdk_wallet::bitcoin::Transaction) -> Vec<String> {
            tx.input.iter().map(|i| i.previous_output.to_string()).collect()
        }

        #[test]
        fn a_stopped_sync_changes_nothing_and_frees_the_wallet_for_a_send() {
            let mut s = setup();
            // Each Electrum call on a thread of its own, as on a phone: a
            // call the server holds then holds that thread only.
            let config = ElectrumConfig { spawner: Arc::new(ThreadSpawner), timeout_s: 60, ..s.electrum.config() };
            s.w.set_backend(ChainBackend::Electrum(config), s.electrum.resolver()).unwrap();
            // A scan starts with the tip.
            let scan = s.electrum.hold_next("blockchain.headers.subscribe");
            let timer = ManualTimer::new();
            let balance = s.w.bdk().balance().total();

            let mut sync = Box::pin(s.w.sync_until(timer.sleep(1_000)));
            let mut cx = Context::from_waker(futures::task::noop_waker_ref());
            let give_up = Instant::now() + Duration::from_secs(10);
            while !scan.is_held() {
                assert!(sync.poll_unpin(&mut cx).is_pending(), "it ended before the server held the scan");
                assert!(Instant::now() < give_up, "the scan never reached the server");
                std::thread::sleep(Duration::from_millis(5));
            }
            timer.advance(1_000);
            // Well before the client would give up on the held call itself,
            // a minute after it.
            let give_up = Instant::now() + Duration::from_secs(30);
            let err = loop {
                if let std::task::Poll::Ready(out) = sync.poll_unpin(&mut cx) {
                    break out.unwrap_err();
                }
                assert!(Instant::now() < give_up, "still waiting for the held server");
                std::thread::sleep(Duration::from_millis(5));
            };
            drop(sync);

            assert!(matches!(err, Error::Timeout(_)), "{err:?}");
            assert_eq!(s.w.bdk().balance().total(), balance);
            assert!(s.w.needs_full_scan, "the full scan is still to do");
            assert_eq!(s.w.state().last_sync_at_ms, None, "not a sync");
            assert!(s.w.electrum.is_none(), "the held connection is dropped");
            // Free again: the send goes out over a new connection, while the
            // server still holds the old one.
            block_on(s.w.send_onchain(&request(30_000))).unwrap();
            assert!(scan.is_held());
            assert_eq!(s.electrum.broadcasts().len(), 1);
            assert_eq!(s.electrum.connections(), 2);
        }

        /// A server with `count` payments to the wallet, each to an address
        /// of its own and alone in its block, from height 50 on. Each spends
        /// a transaction the wallet has no part in. Returns the server and
        /// the wallet, not synced yet.
        fn paid_in_blocks(count: u32) -> (FakeElectrum, BitcoinWallet<MemoryKv, FixedClock>) {
            use std::collections::BTreeMap;

            use bdk_wallet::bitcoin::block::{Header, Version};
            use bdk_wallet::bitcoin::consensus::encode::{serialize, serialize_hex};
            use bdk_wallet::bitcoin::hashes::Hash;
            use bdk_wallet::bitcoin::{
                absolute, constants, transaction, CompactTarget, Network, OutPoint, ScriptBuf, TxIn, TxMerkleNode,
                TxOut,
            };

            let pay = |from: OutPoint, sats: u64, to: ScriptBuf| bdk_wallet::bitcoin::Transaction {
                version: transaction::Version::TWO,
                lock_time: absolute::LockTime::ZERO,
                input: vec![TxIn { previous_output: from, ..Default::default() }],
                output: vec![TxOut { value: Amount::from_sat(sats), script_pubkey: to }],
            };
            let mut w = connect(MemoryKv::new());
            let electrum = FakeElectrum::bitcoin();
            w.set_backend(ChainBackend::Electrum(electrum.config()), electrum.resolver()).unwrap();

            let mut roots = BTreeMap::new();
            for index in 0..count {
                let ours = w.wallet.peek_address(KeychainKind::External, index).address.script_pubkey();
                let foreign = pay(OutPoint::new(Txid::all_zeros(), index), 100_141, ScriptBuf::new());
                let payment = pay(OutPoint::new(foreign.compute_txid(), 0), 100_000, ours.clone());
                electrum.add_known_tx(&serialize(&foreign));
                let txid = electrum.add_known_tx(&serialize(&payment));
                electrum.add_history(ours.as_bytes(), &txid, 50 + index);
                // The only transaction of a block is its merkle root.
                let root = TxMerkleNode::from_raw_hash(payment.compute_txid().to_raw_hash());
                roots.insert(u64::from(50 + index), root);
            }

            let header = move |height: u64| match height {
                0 => constants::genesis_block(Network::Bitcoin).header,
                _ => Header {
                    version: Version::TWO,
                    prev_blockhash: Hash::all_zeros(),
                    merkle_root: roots.get(&height).copied().unwrap_or_else(Hash::all_zeros),
                    time: 1_700_000_000,
                    bits: CompactTarget::from_consensus(0x1d00_ffff),
                    nonce: height as u32,
                },
            };
            let one = header.clone();
            electrum.on("blockchain.block.header", move |p| Ok(json!(serialize_hex(&one(p[0].as_u64().unwrap())))));
            electrum.on("blockchain.block.headers", move |p| {
                let (start, count) = (p[0].as_u64().unwrap(), p[1].as_u64().unwrap());
                let hex: String = (start..start + count).map(|h| serialize_hex(&header(h))).collect();
                Ok(json!({ "count": count, "max": 2016, "hex": hex }))
            });
            electrum.on("blockchain.transaction.get_merkle", |p| {
                Ok(json!({ "block_height": p[1], "pos": 0, "merkle": [] }))
            });
            (electrum, w)
        }

        /// How many times the wallet asked `electrum` for `method`.
        fn asked(electrum: &FakeElectrum, method: &str) -> usize {
            electrum.methods().iter().filter(|m| *m == method).count()
        }

        /// Runs a sync until the server holds a call, then stops it. Gives
        /// the call, still held, and the connection of that sync.
        fn stop_at(
            electrum: &FakeElectrum,
            w: &mut BitcoinWallet<MemoryKv, FixedClock>,
            method: &str,
        ) -> (HeldCall, BitcoinElectrum) {
            // Each Electrum call on a thread of its own, as on a phone.
            let config = ElectrumConfig { spawner: Arc::new(ThreadSpawner), timeout_s: 60, ..electrum.config() };
            w.set_backend(ChainBackend::Electrum(config), electrum.resolver()).unwrap();
            block_on(w.block_height()).unwrap();
            let connection = w.electrum.clone().unwrap();
            let held = electrum.hold_next(method);
            let timer = ManualTimer::new();
            let mut sync = Box::pin(w.sync_until(timer.sleep(1_000)));
            let mut cx = Context::from_waker(futures::task::noop_waker_ref());
            let give_up = Instant::now() + Duration::from_secs(10);
            while !held.is_held() {
                assert!(sync.poll_unpin(&mut cx).is_pending(), "it ended before the server held the scan");
                assert!(Instant::now() < give_up, "the scan never asked for {method}");
                std::thread::sleep(Duration::from_millis(5));
            }
            timer.advance(1_000);
            assert!(matches!(block_on(sync), Err(Error::Timeout(_))));
            (held, connection)
        }

        #[test]
        fn a_scan_downloads_the_transactions_in_batches() {
            let (electrum, mut w) = paid_in_blocks(30);
            block_on(w.sync()).unwrap();

            let views = tx_views(w.bdk());
            assert_eq!(views.len(), 30);
            assert!(views.iter().all(|v| v.fee_sat == Some(141) && v.confirmation_height.is_some()), "{views:?}");
            // Each payment and the transaction it spends, once each.
            assert_eq!(asked(&electrum, "blockchain.transaction.get"), 60);
            let calls = w.electrum.as_ref().unwrap().calls_made();
            assert!(calls <= 10, "{calls} round trips for 30 payments");

            // The same connection, a minute later.
            block_on(w.sync()).unwrap();
            assert_eq!(asked(&electrum, "blockchain.transaction.get"), 60);
            assert!(w.downloads.is_empty(), "the wallet holds them now");
        }

        #[test]
        fn a_stopped_scan_keeps_what_it_downloaded() {
            let (electrum, mut w) = paid_in_blocks(30);
            // The proofs come after the transactions.
            let (held, stopped) = stop_at(&electrum, &mut w, "blockchain.transaction.get_merkle");
            assert_eq!(asked(&electrum, "blockchain.transaction.get"), 30);
            assert_eq!(tx_views(w.bdk()).len(), 0, "nothing of a stopped scan is applied");

            block_on(w.sync()).unwrap();

            assert!(held.is_held());
            assert_eq!(electrum.connections(), 2);
            assert_eq!(tx_views(w.bdk()).len(), 30);
            // The other 30 are the ones the payments spend.
            assert_eq!(asked(&electrum, "blockchain.transaction.get"), 60);

            // The server answers at last, and the stopped scan asks no more.
            drop(held);
            let err = block_on(stopped.tip_height()).unwrap_err();
            assert!(err.to_string().contains("given up"), "{err}");
        }

        #[test]
        fn only_the_first_scan_tells_how_far_it_is() {
            let (electrum, mut w) = paid_in_blocks(30);
            let progress = ScanProgress::default();
            w.set_progress(progress.clone());
            let (at, seen) = (progress.clone(), Arc::new(std::sync::Mutex::new(vec![])));
            let sees = seen.clone();
            electrum.on("blockchain.transaction.get_merkle", move |p| {
                sees.lock().unwrap().push(at.point());
                Ok(json!({ "block_height": p[1], "pos": 0, "merkle": [] }))
            });
            assert!(w.never_synced());
            let (_held, _) = stop_at(&electrum, &mut w, "blockchain.scripthash.get_history");
            assert_eq!(progress.point(), None, "a stopped scan is over");
            assert!(w.never_synced());

            block_on(w.sync()).unwrap();
            assert!(!w.never_synced());
            assert_eq!(progress.point(), None);
            // The proofs of a batch of addresses come after their histories.
            let point = seen.lock().unwrap()[0].unwrap();
            assert_eq!((point.step, point.total), (ScanStep::Addresses, None));
            assert!(point.done >= 20, "{point:?}");

            // The first scan after the app opens, of a wallet it knows.
            seen.lock().unwrap().clear();
            w.set_backend(ChainBackend::Electrum(electrum.config()), electrum.resolver()).unwrap();
            w.needs_full_scan = true;
            let (at, sees) = (progress.clone(), seen.clone());
            electrum.on("blockchain.headers.subscribe", move |_| {
                sees.lock().unwrap().push(at.point());
                Err((1, "down".into()))
            });
            block_on(w.sync()).unwrap_err();
            assert_eq!(*seen.lock().unwrap(), [None]);
        }

        #[test]
        fn a_new_connection_asks_nothing_the_wallet_already_has() {
            let (electrum, mut w) = paid_in_blocks(1);
            let asked = |method: &str| asked(&electrum, method);
            block_on(w.sync()).unwrap();
            let view = tx_views(w.bdk());
            assert_eq!((view[0].fee_sat, view[0].confirmation_height), (Some(141), Some(50)));
            // The payment, the transaction it spends (for its fee), and the
            // proof that it is in the block.
            assert_eq!(asked("blockchain.transaction.get"), 2);
            assert_eq!(asked("blockchain.transaction.get_merkle"), 1);

            // As after the app was away: the connection is gone.
            w.set_backend(ChainBackend::Electrum(electrum.config()), electrum.resolver()).unwrap();
            w.needs_full_scan = true;
            block_on(w.sync()).unwrap();
            block_on(w.sync()).unwrap();

            assert_eq!(electrum.connections(), 2);
            assert_eq!(asked("blockchain.transaction.get"), 2);
            assert_eq!(asked("blockchain.transaction.get_merkle"), 1);
            assert_eq!(tx_views(w.bdk()), view);
        }

        #[test]
        fn two_sends_in_a_row_never_share_inputs() {
            let mut s = setup();
            let first = block_on(s.w.send_onchain(&request(30_000))).unwrap();
            let sent = s.electrum.broadcasts();
            let first_tx: bdk_wallet::bitcoin::Transaction =
                bdk_wallet::bitcoin::consensus::encode::deserialize(&sent[0]).unwrap();

            // No sync in between.
            let (second, _) = block_on(s.w.build_signed(&request(30_000))).unwrap();

            let reused: Vec<_> = inputs(&second).into_iter().filter(|i| inputs(&first_tx).contains(i)).collect();
            assert!(reused.is_empty(), "{reused:?} spent twice");
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!(op.state, OperationState::Submitted);
            assert_eq!(op.txid.as_deref(), Some(first.tx_id.as_str()));
        }

        #[test]
        fn a_broadcast_dropped_after_relay_is_unknown_and_keeps_its_inputs() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);

            let err = block_on(s.w.send_onchain(&request(30_000))).unwrap_err();

            assert!(matches!(err, Error::SubmissionUnknown { chain: ChainId::Bitcoin, .. }), "{err:?}");
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!(op.state, OperationState::Unknown);
            let raw = bdk_wallet::bitcoin::consensus::encode::serialize_hex(
                &bdk_wallet::bitcoin::consensus::encode::deserialize::<bdk_wallet::bitcoin::Transaction>(
                    &s.electrum.broadcasts()[0],
                )
                .unwrap(),
            );
            assert_eq!(op.raw_signed_tx.as_deref(), Some(raw.as_str()), "the journal holds what went out");
            assert!(s.electrum.knows(op.txid.as_deref().unwrap()), "it did reach the network");
            assert_eq!(
                block_on(journal(&s.kv).blocking(ChainId::Bitcoin, SpendKind::Send)).unwrap().map(|o| o.local_id),
                Some(op.local_id.clone())
            );
        }

        #[test]
        fn the_next_build_skips_reserved_inputs_until_the_reconciler_frees_them() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            assert!(block_on(s.w.send_onchain(&request(30_000))).is_err());

            // The only coin is reserved: nothing can be built from it.
            let err = block_on(s.w.build_signed(&request(30_000))).unwrap_err();
            assert!(err.to_string().to_lowercase().contains("insufficient"), "{err}");

            // The reconciler proved it was not sent.
            let id = block_on(journal(&s.kv).list()).unwrap()[0].local_id.clone();
            block_on(journal(&s.kv).record_outcome(&id, OperationState::NotSent)).unwrap();
            assert!(block_on(s.w.build_signed(&request(30_000))).is_ok());
        }

        #[test]
        fn already_in_the_mempool_counts_as_sent() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AlreadyInMempool);

            let sent = block_on(s.w.send_onchain(&request(30_000))).unwrap();

            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!(op.state, OperationState::Submitted);
            assert_eq!(op.txid.as_deref(), Some(sent.tx_id.as_str()));
        }

        #[test]
        fn an_explicit_refusal_is_rejected_not_unknown_and_does_not_block() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::Reject("min relay fee not met".into()));

            let err = block_on(s.w.send_onchain(&request(30_000))).unwrap_err();

            assert!(!matches!(err, Error::SubmissionUnknown { .. }), "{err:?}");
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!(op.state, OperationState::Rejected);
            assert!(block_on(journal(&s.kv).blocking(ChainId::Bitcoin, SpendKind::Send)).unwrap().is_none());
            // Its inputs stay reserved until the reconciler settles it.
            assert!(block_on(s.w.build_signed(&request(30_000))).is_err());
        }

        #[test]
        fn a_fee_above_the_bound_records_nothing() {
            let mut s = setup();
            let err = block_on(s.w.send_onchain_bounded(&request(30_000), 10)).unwrap_err();
            assert!(matches!(err, Error::FeeLimitExceeded { .. }), "{err:?}");
            assert!(block_on(journal(&s.kv).list()).unwrap().is_empty());
            assert!(s.electrum.broadcasts().is_empty());
        }

        #[test]
        fn a_send_without_a_fee_rate_records_and_broadcasts_nothing() {
            let mut s = setup();
            let mut unrated = request(30_000);
            unrated.fee_rate_override_sat_per_vbyte = None;

            assert_eq!(block_on(s.w.send_onchain(&unrated)).unwrap_err(), Error::FeeRateRequired);
            assert_eq!(block_on(s.w.send_onchain_bounded(&unrated, u64::MAX)).unwrap_err(), Error::FeeRateRequired);

            assert!(block_on(journal(&s.kv).list()).unwrap().is_empty());
            assert!(s.electrum.broadcasts().is_empty());
        }

        #[test]
        fn a_send_at_an_invalid_fee_rate_records_and_broadcasts_nothing() {
            let mut s = setup();
            for rate in [f64::NAN, 0.0, 1e6] {
                let mut bad = request(30_000);
                bad.fee_rate_override_sat_per_vbyte = Some(rate);
                let err = block_on(s.w.send_onchain(&bad)).unwrap_err();
                assert!(matches!(err, Error::InvalidFeeRate { .. }), "{rate}: {err:?}");
            }

            assert!(block_on(journal(&s.kv).list()).unwrap().is_empty());
            assert!(s.electrum.broadcasts().is_empty());
        }

        /// A server whose estimate for `target` blocks is `rates(target)`
        /// sat/vB, or "no estimate" (-1) for `None`.
        fn quote_fees(electrum: &FakeElectrum, rates: fn(u64) -> Option<f64>) {
            electrum.on("blockchain.estimatefee", move |params| {
                let target = params[0].as_u64().unwrap_or(0);
                // Electrum answers in BTC/kvB.
                Ok(serde_json::json!(rates(target).map_or(-1.0, |sat_per_vb| sat_per_vb / 100_000.0)))
            });
        }

        #[test]
        fn the_backend_rates_are_the_servers_estimates() {
            let mut s = setup();
            quote_fees(&s.electrum, |target| match target {
                // Away from whole rates, so the round trip through BTC/kvB
                // cannot move the rounding up.
                1 | 2 => Some(20.2),
                3 | 6 => Some(11.6),
                12 | 25 => Some(3.7),
                144 => Some(1.5),
                _ => None,
            });

            let rates = block_on(s.w.fee_estimates()).unwrap();

            // The economic rate is the one for 144 blocks, as asked.
            assert_eq!(
                (rates.low_fee_sat_per_vbyte, rates.medium_fee_sat_per_vbyte, rates.fast_fee_sat_per_vbyte),
                (2, 12, 21)
            );
        }

        #[test]
        fn a_server_without_an_estimate_for_a_speed_gives_no_rates() {
            let mut s = setup();
            // Only the fast targets: no economic or normal rate to show.
            quote_fees(&s.electrum, |target| (target <= 2).then_some(20.0));
            let err = block_on(s.w.fee_estimates()).unwrap_err();
            assert!(err.to_string().contains("no rate for every speed"), "{err}");

            // No estimate at all, as a node that just started.
            quote_fees(&s.electrum, |_| None);
            assert!(block_on(s.w.fee_estimates()).is_err());
        }

        // The funding of a peg-in is a journaled peg-in, tied to its order,
        // before it goes out; an unanswered broadcast stays unknown.
        #[test]
        fn a_peg_in_funding_is_journaled_with_its_order_before_the_broadcast() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            let prepared = block_on(s.w.prepare_send(DEST, 30_000, false, Some(2))).unwrap();

            let signed = block_on(s.w.sign_peg_funding(&prepared, "order-9")).unwrap();

            assert!(s.electrum.broadcasts().is_empty(), "nothing goes out when signing");
            assert_eq!((signed.amount_sat, signed.fee_sat), (30_000, prepared.network_fee_sat));
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!((op.kind, op.state), (OperationKind::PegIn, OperationState::Signed));
            assert_eq!(op.peg_order_id.as_deref(), Some("order-9"));
            assert_eq!(op.txid.as_deref(), Some(signed.txid.as_str()));

            let txid = signed.txid.clone();
            let err = block_on(s.w.submit_journaled(signed)).unwrap_err();

            assert!(matches!(err, Error::SubmissionUnknown { chain: ChainId::Bitcoin, .. }), "{err:?}");
            assert!(s.electrum.knows(&txid));
            assert_eq!(block_on(journal(&s.kv).list()).unwrap()[0].state, OperationState::Unknown);
        }

        // Built again at signing time, the funding is refused with a fee
        // above the quoted one or another amount: nothing is signed or
        // journaled.
        #[test]
        fn a_peg_in_funding_is_never_signed_with_a_higher_fee_or_another_amount() {
            let mut s = setup();
            let quoted = block_on(s.w.prepare_send(DEST, 30_000, false, Some(2))).unwrap();
            let cheaper = PreparedBitcoinSend { network_fee_sat: quoted.network_fee_sat - 1, ..quoted.clone() };
            let err = block_on(s.w.sign_peg_funding(&cheaper, "order-9")).unwrap_err();
            assert!(matches!(err, Error::FeeLimitExceeded { .. }), "{err:?}");

            let drain = block_on(s.w.prepare_send(DEST, 0, true, Some(2))).unwrap();
            let bigger = PreparedBitcoinSend { amount_sat: drain.amount_sat + 1, ..drain.clone() };
            let err = block_on(s.w.sign_peg_funding(&bigger, "order-9")).unwrap_err();
            assert!(matches!(err, Error::AmountChanged { .. }), "{err:?}");

            assert!(block_on(journal(&s.kv).list()).unwrap().is_empty());
            // The drain as quoted: everything minus the fee reaches the
            // deposit address.
            let signed = block_on(s.w.sign_peg_funding(&drain, "order-9")).unwrap();
            assert_eq!(signed.amount_sat, 100_000 - signed.fee_sat);
            assert_eq!(signed.amount_sat, drain.amount_sat);
        }

        // A signed funding that will never go out frees its coins.
        #[test]
        fn an_abandoned_peg_in_funding_frees_its_coins() {
            let mut s = setup();
            let prepared = block_on(s.w.prepare_send(DEST, 30_000, false, Some(2))).unwrap();
            let signed = block_on(s.w.sign_peg_funding(&prepared, "order-9")).unwrap();
            assert!(block_on(s.w.build_signed(&request(30_000))).is_err(), "its coin is reserved");

            block_on(s.w.abandon_journaled(signed, "store down")).unwrap();

            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!(op.state, OperationState::FailedBeforeSubmit);
            assert!(block_on(s.w.build_signed(&request(30_000))).is_ok());
            assert!(s.electrum.broadcasts().is_empty());
        }

        /// The transaction the fake server received, `i`-th.
        fn sent(electrum: &FakeElectrum, i: usize) -> bdk_wallet::bitcoin::Transaction {
            bdk_wallet::bitcoin::consensus::encode::deserialize(&electrum.broadcasts()[i]).unwrap()
        }

        fn drain() -> SendRequest {
            let mut r = request(0);
            r.drain = true;
            r
        }

        /// A transaction of another device spends `coin`, and the wallet
        /// learns of it as a sync would.
        fn spend_elsewhere(w: &mut BitcoinWallet<MemoryKv, FixedClock>, coin: &str) {
            use bdk_wallet::bitcoin::{absolute, transaction, OutPoint, TxIn, TxOut};
            let tx = bdk_wallet::bitcoin::Transaction {
                version: transaction::Version::TWO,
                lock_time: absolute::LockTime::ZERO,
                input: vec![TxIn { previous_output: OutPoint::from_str(coin).unwrap(), ..Default::default() }],
                output: vec![TxOut {
                    value: Amount::from_sat(90_000),
                    script_pubkey: Address::from_str("bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq")
                        .unwrap()
                        .assume_checked()
                        .script_pubkey(),
                }],
            };
            w.wallet.apply_unconfirmed_txs([(tx, 2)]);
        }

        // A drain is reviewed, a deposit arrives, and the user confirms:
        // the reviewed coins go out, the reviewed amount reaches the
        // destination, and the deposit stays. Before, the confirm built the
        // drain again and swept the deposit with it.
        #[test]
        fn a_reviewed_drain_leaves_a_later_deposit_in_the_wallet() {
            let mut s = setup();
            let draft = block_on(s.w.prepare_draft(&drain())).unwrap();
            assert!(draft.drain);
            assert_eq!(draft.amount_sat, 100_000 - draft.fee_sat);
            let deposit = fund_from(&mut s.w, 50_000, 1);

            let sent_result = block_on(s.w.send_draft(&draft.draft_id)).unwrap();

            let tx = sent(&s.electrum, 0);
            assert_eq!(inputs(&tx), draft.inputs);
            assert_eq!(tx.output.len(), 1);
            assert_eq!(tx.output[0].value.to_sat(), draft.amount_sat);
            assert_eq!(sent_result.fee_paid_sat, Some(draft.fee_sat));
            assert_eq!(sent_result.transaction.amount_sat, draft.amount_sat as i64);
            assert!(s.w.wallet.get_utxo(deposit).is_some(), "the deposit was swept");
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!((op.kind, op.state), (OperationKind::BtcSend, OperationState::Submitted));
            assert_eq!((op.summary.amount_sat, op.summary.fee_sat), (draft.amount_sat, draft.fee_sat));
        }

        // A bigger coin arriving after the review changes nothing: the
        // reviewed coin, amount and fee go out.
        #[test]
        fn a_reviewed_send_goes_out_with_its_coins_amount_and_fee() {
            let mut s = setup();
            let draft = block_on(s.w.prepare_draft(&request(30_000))).unwrap();
            assert_eq!((draft.amount_sat, draft.drain, draft.asset_id.clone()), (30_000, false, None));
            fund_from(&mut s.w, 500_000, 1);

            block_on(s.w.send_draft(&draft.draft_id)).unwrap();

            let tx = sent(&s.electrum, 0);
            assert_eq!(inputs(&tx), draft.inputs);
            let out: u64 = tx.output.iter().map(|o| o.value.to_sat()).sum();
            assert_eq!(100_000 - out, draft.fee_sat, "the fee is the reviewed fee");
            let to = destination_script(&s.w.wallet, &request(0)).unwrap();
            assert!(tx.output.iter().any(|o| o.value.to_sat() == 30_000 && o.script_pubkey == to));
        }

        // A coin of the draft was spent by another device, and the wallet
        // saw it: the draft is stale, and nothing is journaled or sent.
        #[test]
        fn a_draft_whose_coin_was_spent_elsewhere_signs_nothing() {
            let mut s = setup();
            let draft = block_on(s.w.prepare_draft(&request(30_000))).unwrap();
            spend_elsewhere(&mut s.w, &draft.inputs[0]);

            let err = block_on(s.w.send_draft(&draft.draft_id)).unwrap_err();

            assert!(matches!(err, Error::DraftStale { .. }), "{err:?}");
            assert!(block_on(journal(&s.kv).list()).unwrap().is_empty());
            assert!(s.electrum.broadcasts().is_empty());
        }

        // A send of the same coin went out with no answer: the coin is
        // reserved, though the wallet still holds it, so the draft is stale.
        #[test]
        fn a_draft_whose_coin_is_reserved_signs_nothing() {
            let mut s = setup();
            let draft = block_on(s.w.prepare_draft(&request(30_000))).unwrap();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            assert!(block_on(s.w.send_onchain(&request(20_000))).is_err());
            s.electrum.set_broadcast(Broadcast::Accept);
            let coin = bdk_wallet::bitcoin::OutPoint::from_str(&draft.inputs[0]).unwrap();
            assert!(s.w.wallet.get_utxo(coin).is_some(), "the wallet still holds the coin");

            let err = block_on(s.w.send_draft(&draft.draft_id)).unwrap_err();

            assert!(matches!(err, Error::DraftStale { .. }), "{err:?}");
            assert_eq!(block_on(journal(&s.kv).list()).unwrap().len(), 1, "only the unknown send");
            assert_eq!(s.electrum.broadcasts().len(), 1);
        }

        // A draft is signed once, and not at all ten minutes after review.
        #[test]
        fn a_draft_is_signed_once_and_not_after_it_expires() {
            let mut s = setup();
            fund_from(&mut s.w, 100_000, 1);
            let first = block_on(s.w.prepare_draft(&request(30_000))).unwrap();
            block_on(s.w.send_draft(&first.draft_id)).unwrap();
            let again = block_on(s.w.send_draft(&first.draft_id)).unwrap_err();
            assert!(matches!(again, Error::DraftStale { .. }), "{again:?}");

            let late = block_on(s.w.prepare_draft(&request(30_000))).unwrap();
            s.w.clock.advance(crate::wallet::drafts::DRAFT_TTL_MS);
            let expired = block_on(s.w.send_draft(&late.draft_id)).unwrap_err();

            assert!(matches!(expired, Error::DraftStale { .. }), "{expired:?}");
            assert_eq!(s.electrum.broadcasts().len(), 1);
            assert_eq!(block_on(journal(&s.kv).list()).unwrap().len(), 1);
        }

        // What is signed is what the review showed: a draft whose
        // transaction pays a higher fee, or another amount, than its review
        // is refused before anything is signed.
        #[test]
        fn a_draft_that_differs_from_its_review_signs_nothing() {
            let mut s = setup();
            let reviewed = block_on(s.w.prepare_draft(&request(30_000))).unwrap();
            let mut tampered = |amount_sat: u64, fee_sat: u64| {
                let psbt = build_psbt(&mut s.w.wallet, &request(30_000), &[]).unwrap();
                let script = destination_script(&s.w.wallet, &request(0)).unwrap();
                let draft = BitcoinDraft { psbt, request: request(amount_sat), script, amount_sat, fee_sat };
                let (id, _) = s.w.drafts.insert(1_000, draft);
                block_on(s.w.send_draft(&id)).unwrap_err()
            };

            let cheaper = tampered(reviewed.amount_sat, reviewed.fee_sat - 1);
            assert!(matches!(cheaper, Error::FeeLimitExceeded { .. }), "{cheaper:?}");
            let other = tampered(reviewed.amount_sat + 1, reviewed.fee_sat);
            assert!(matches!(other, Error::AmountChanged { .. }), "{other:?}");

            assert!(block_on(journal(&s.kv).list()).unwrap().is_empty());
            assert!(s.electrum.broadcasts().is_empty());
        }

        // ───────────────────────────── fee bumps

        /// A recipient outside the wallet.
        const PAYEE: &str = "bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq";

        fn pay(amount: u64) -> SendRequest {
            let mut r = SendRequest::new(ChainId::Bitcoin, PAYEE, amount);
            r.fee_rate_override_sat_per_vbyte = Some(2.0);
            r
        }

        fn payee() -> ScriptBuf {
            Address::from_str(PAYEE).unwrap().assume_checked().script_pubkey()
        }

        fn refusal(e: &Error) -> Option<FeeBumpRefusal> {
            match e {
                Error::FeeBumpRefused { reason } => Some(*reason),
                _ => None,
            }
        }

        /// A block at `height` confirms `txid`, as a scan reports it.
        fn confirm(w: &mut BitcoinWallet<MemoryKv, FixedClock>, txid: &str, height: u32) {
            use bdk_wallet::bitcoin::hashes::Hash;
            use bdk_wallet::bitcoin::BlockHash;
            use bdk_wallet::chain::{BlockId, ConfirmationBlockTime, TxUpdate};
            let block_id = BlockId { height, hash: BlockHash::from_byte_array([height as u8; 32]) };
            let mut tx_update = TxUpdate::default();
            let anchor = ConfirmationBlockTime { block_id, confirmation_time: 1_700_000_000 };
            tx_update.anchors.insert((anchor, Txid::from_str(txid).unwrap()));
            let chain = Some(w.wallet.latest_checkpoint().insert(block_id));
            let update = bdk_wallet::Update { last_active_indices: Default::default(), tx_update, chain };
            block_on(w.apply_chain_update(update)).unwrap();
        }

        fn row(w: &BitcoinWallet<MemoryKv, FixedClock>, txid: &str) -> Transaction {
            w.list_transactions().iter().find(|t| t.id == txid).cloned().unwrap()
        }

        fn op_of(kv: &MemoryKv, txid: &str) -> crate::store::operations::OutgoingOperation {
            block_on(journal(kv).list()).unwrap().into_iter().find(|o| o.txid.as_deref() == Some(txid)).unwrap()
        }

        /// A send of 30 000 sat at 2 sat/vB, accepted, and seen in the
        /// wallet history by the reconciler.
        fn sent_at_two_sat_per_vbyte(s: &mut Setup) -> String {
            let sent = block_on(s.w.send_onchain(&pay(30_000))).unwrap();
            let op = op_of(&s.kv, &sent.tx_id);
            block_on(journal(&s.kv).record_outcome(&op.local_id, OperationState::Succeeded)).unwrap();
            // As after a sync: every transaction seen, every event taken.
            let history = s.w.last_list.clone();
            s.w.tracker.diff(&history, 1_000);
            s.w.take_events();
            sent.tx_id
        }

        // A send with an unknown outcome blocks sends only: a peg-in goes
        // on, and never spends the coin of that send.
        #[test]
        fn an_unknown_send_blocks_sends_only_and_a_peg_in_never_spends_its_coin() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            block_on(s.w.send_onchain(&request(30_000))).unwrap_err();
            let held = inputs(&sent(&s.electrum, 0));
            let fresh = fund_from(&mut s.w, 60_000, 1).to_string();

            let gate = |kind| block_on(journal(&s.kv).blocking(ChainId::Bitcoin, kind)).unwrap();
            assert!(gate(SpendKind::Send).is_some());
            assert!(gate(SpendKind::PegIn).is_none());

            // The peg-in drains what the wallet may spend: the fresh coin.
            s.electrum.set_broadcast(Broadcast::Accept);
            let prepared = block_on(s.w.prepare_send(DEST, 0, true, Some(2))).unwrap();
            let signed = block_on(s.w.sign_peg_funding(&prepared, "order-1")).unwrap();
            block_on(s.w.submit_journaled(signed)).unwrap();

            assert_eq!(inputs(&sent(&s.electrum, 1)), [fresh]);
            assert!(!held.iter().any(|i| inputs(&sent(&s.electrum, 1)).contains(i)), "{held:?} spent twice");
        }

        // A peg-in with an unknown outcome blocks peg-ins only: a send goes
        // on without its coin.
        #[test]
        fn an_unknown_peg_in_blocks_peg_ins_only_and_a_send_never_spends_its_coin() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            let prepared = block_on(s.w.prepare_send(DEST, 30_000, false, Some(2))).unwrap();
            let signed = block_on(s.w.sign_peg_funding(&prepared, "order-1")).unwrap();
            block_on(s.w.submit_journaled(signed)).unwrap_err();
            let fresh = fund_from(&mut s.w, 60_000, 1).to_string();

            let gate = |kind| block_on(journal(&s.kv).blocking(ChainId::Bitcoin, kind)).unwrap();
            assert!(gate(SpendKind::PegIn).is_some());
            assert!(gate(SpendKind::Send).is_none());

            s.electrum.set_broadcast(Broadcast::Accept);
            block_on(s.w.send_onchain(&drain())).unwrap();

            assert_eq!(inputs(&sent(&s.electrum, 1)), [fresh]);
        }

        // A fee bump is a send: a peg-in with an unknown outcome leaves it
        // free, a send with one does not.
        #[test]
        fn only_an_unknown_send_or_bump_stops_a_fee_bump() {
            for (kind, refused) in [(OperationKind::PegIn, false), (OperationKind::BtcSend, true)] {
                let mut s = setup();
                let txid = sent_at_two_sat_per_vbyte(&mut s);
                block_on(async {
                    let j = journal(&s.kv);
                    let summary =
                        OperationSummary { destination: DEST.into(), asset_id: None, amount_sat: 1_000, fee_sat: 200 };
                    let op = j.begin(kind, summary).await.unwrap();
                    j.record_signed(&op.local_id, "t", vec![], "00".into()).await.unwrap();
                    j.record_submitting(&op.local_id).await.unwrap();
                    j.record_unknown(&op.local_id, "timeout").await.unwrap();
                });

                let bump = block_on(s.w.prepare_fee_bump(&txid, 5.0));

                match refused {
                    true => assert_eq!(refusal(&bump.unwrap_err()), Some(FeeBumpRefusal::OperationPending)),
                    false => assert!(bump.is_ok(), "{kind:?}: {:?}", bump.err()),
                }
            }
        }

        // The quote tells what a bump starts from: the fee and rate paid,
        // the lowest rate a bump may pay, and the change that pays more.
        #[test]
        fn a_quote_reads_the_send_it_would_bump() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let original = sent(&s.electrum, 0);

            let quote = block_on(s.w.fee_bump_quote(&txid)).unwrap();

            let fee = 100_000 - original.output.iter().map(|o| o.value.to_sat()).sum::<u64>();
            assert_eq!((quote.txid.as_str(), quote.destination.as_str()), (txid.as_str(), PAYEE));
            assert_eq!((quote.amount_sat, quote.fee_sat, quote.change_sat), (30_000, fee, 100_000 - 30_000 - fee));
            assert_eq!(quote.vsize, original.vsize() as u64);
            assert!((quote.fee_rate_sat_per_vb - 2.0).abs() < 0.05, "{}", quote.fee_rate_sat_per_vb);
            // BDK asks 1 sat/vB more than the send paid, in tenths.
            assert!(quote.min_fee_rate_sat_per_vb >= quote.fee_rate_sat_per_vb + 1.0);
            assert!(quote.min_fee_rate_sat_per_vb < quote.fee_rate_sat_per_vb + 1.1);
            let tenths = quote.min_fee_rate_sat_per_vb * 10.0;
            assert!((tenths - tenths.round()).abs() < 1e-9, "{}", quote.min_fee_rate_sat_per_vb);
            // About 70 000 sat over 141 vB.
            let max = quote.max_fee_rate_sat_per_vb.unwrap();
            assert!(max > 450.0 && max < 500.0, "{max}");
        }

        // The bump pays the same recipient the same amount from the same
        // coins, at least at the rate asked, and is journaled as a bump of
        // the send before it goes out. The send then reads replaced, and
        // the wallet counts the bump only.
        #[test]
        fn a_bump_replaces_the_send_with_the_same_payment_at_a_higher_rate() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let original = sent(&s.electrum, 0);
            let draft = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap();
            assert_eq!((draft.replaces_txid.as_str(), draft.destination.as_str()), (txid.as_str(), PAYEE));
            assert_eq!(draft.amount_sat, 30_000);
            assert_eq!(draft.inputs, inputs(&original));
            assert_eq!(draft.original_fee_sat, block_on(s.w.fee_bump_quote(&txid)).unwrap().fee_sat);
            assert!(draft.extra_fee_sat() > 0);

            let result = block_on(s.w.send_fee_bump(&draft.draft_id)).unwrap();

            let bump = sent(&s.electrum, 1);
            assert_eq!(inputs(&bump), inputs(&original), "the same coins, and no other");
            assert!(bump.output.iter().any(|o| o.script_pubkey == payee() && o.value.to_sat() == 30_000));
            let fee = 100_000 - bump.output.iter().map(|o| o.value.to_sat()).sum::<u64>();
            assert_eq!((fee, result.fee_paid_sat), (draft.fee_sat, Some(draft.fee_sat)));
            // At least the rate asked, by weight, as BDK and the nodes count it.
            assert!(fee * 1000 / bump.weight().to_wu() >= 5 * 250, "{fee} for {}", bump.weight());
            assert_eq!(result.tx_id, bump.compute_txid().to_string());

            let op = op_of(&s.kv, &result.tx_id);
            assert_eq!((op.kind, op.state), (OperationKind::BtcFeeBump, OperationState::Submitted));
            assert_eq!(op.replaces_txid.as_deref(), Some(txid.as_str()));
            assert_eq!((op.summary.destination.as_str(), op.summary.amount_sat), (PAYEE, 30_000));
            assert_eq!(op.summary.fee_sat, draft.fee_sat);

            assert_eq!(row(&s.w, &txid).status, TransactionStatus::Replaced);
            assert_eq!(row(&s.w, &result.tx_id).status, TransactionStatus::Pending);
            assert_eq!(s.w.bdk().balance().total().to_sat(), 100_000 - 30_000 - draft.fee_sat);
            let events = s.w.take_events();
            let kinds: Vec<_> =
                events.iter().map(|e| (e.kind, e.transaction.id.as_str(), e.transaction.status)).collect();
            assert_eq!(
                kinds,
                [
                    (crate::domain::TransactionEventKind::Created, result.tx_id.as_str(), TransactionStatus::Pending),
                    (crate::domain::TransactionEventKind::StatusChanged, txid.as_str(), TransactionStatus::Replaced),
                ]
            );
        }

        // A scan may have seen the send in a mempool later than the clock
        // reads now: the bump still reads newer, or the wallet would keep
        // the send as the live one.
        #[test]
        fn a_bump_reads_newer_than_its_send_whatever_the_clock() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let original = sent(&s.electrum, 0);
            s.w.wallet.apply_unconfirmed_txs([(original, 50)]);
            let draft = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap();

            let bump = block_on(s.w.send_fee_bump(&draft.draft_id)).unwrap().tx_id;

            assert_eq!(row(&s.w, &txid).status, TransactionStatus::Replaced);
            assert_eq!(row(&s.w, &bump).status, TransactionStatus::Pending);
        }

        // Once the bump confirms, the send it replaced reads replaced in
        // the journal too, though it had already reached the network.
        #[test]
        fn a_confirmed_bump_settles_the_send_it_replaced_as_replaced() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let draft = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap();
            let bump = block_on(s.w.send_fee_bump(&draft.draft_id)).unwrap().tx_id;
            // A scan that finds nothing new: the bump is still unconfirmed,
            // and the send could still win.
            block_on(s.w.apply_chain_update(bdk_wallet::Update::default())).unwrap();
            assert_eq!(op_of(&s.kv, &txid).state, OperationState::Succeeded, "not before the bump confirms");

            confirm(&mut s.w, &bump, 1);

            assert_eq!(op_of(&s.kv, &txid).state, OperationState::Replaced);
            assert_eq!(op_of(&s.kv, &bump).state, OperationState::Submitted);
            assert_eq!(row(&s.w, &txid).status, TransactionStatus::Replaced);
            assert_eq!(row(&s.w, &bump).status, TransactionStatus::Confirmed);
            assert_eq!(
                s.w.list_transactions().iter().filter(|t| t.direction == TransactionDirection::Outgoing).count(),
                2
            );
        }

        // The send that confirms first wins: then the bump reads replaced,
        // in the history and in the journal.
        #[test]
        fn a_send_that_confirms_before_its_bump_replaces_the_bump() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let draft = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap();
            let bump = block_on(s.w.send_fee_bump(&draft.draft_id)).unwrap().tx_id;

            confirm(&mut s.w, &txid, 1);

            assert_eq!(row(&s.w, &txid).status, TransactionStatus::Confirmed);
            assert_eq!(row(&s.w, &bump).status, TransactionStatus::Replaced);
            assert_eq!(op_of(&s.kv, &bump).state, OperationState::Replaced);
            assert_eq!(op_of(&s.kv, &txid).state, OperationState::Succeeded);
            let events = s.w.take_events();
            assert!(events
                .iter()
                .any(|e| e.transaction.id == bump && e.transaction.status == TransactionStatus::Replaced));
        }

        // A bump with no answer to its broadcast is unknown: it blocks the
        // wallet, and no other bump starts until it is settled.
        #[test]
        fn an_unanswered_bump_is_unknown_and_no_second_bump_starts() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let draft = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);

            let err = block_on(s.w.send_fee_bump(&draft.draft_id)).unwrap_err();

            assert!(matches!(err, Error::SubmissionUnknown { chain: ChainId::Bitcoin, .. }), "{err:?}");
            let bump = sent(&s.electrum, 1).compute_txid().to_string();
            let op = op_of(&s.kv, &bump);
            assert_eq!((op.kind, op.state), (OperationKind::BtcFeeBump, OperationState::Unknown));
            assert_eq!(op.replaces_txid.as_deref(), Some(txid.as_str()));
            assert_eq!(
                block_on(journal(&s.kv).blocking(ChainId::Bitcoin, SpendKind::Send)).unwrap().map(|o| o.local_id),
                Some(op.local_id)
            );
            // The wallet does not know which one the network took.
            assert_eq!(row(&s.w, &txid).status, TransactionStatus::Pending);

            s.electrum.set_broadcast(Broadcast::Accept);
            let again = block_on(s.w.prepare_fee_bump(&txid, 8.0)).unwrap_err();
            assert_eq!(refusal(&again), Some(FeeBumpRefusal::OperationPending));
            assert_eq!(s.electrum.broadcasts().len(), 2);
        }

        #[test]
        fn a_refused_bump_is_rejected_and_the_send_stays_pending() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let draft = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap();
            s.electrum.set_broadcast(Broadcast::Reject("insufficient fee".into()));

            let err = block_on(s.w.send_fee_bump(&draft.draft_id)).unwrap_err();

            assert!(!matches!(err, Error::SubmissionUnknown { .. }), "{err:?}");
            let bump = sent(&s.electrum, 1).compute_txid().to_string();
            assert_eq!(op_of(&s.kv, &bump).state, OperationState::Rejected);
            assert_eq!(row(&s.w, &txid).status, TransactionStatus::Pending);
            assert!(!s.w.list_transactions().iter().any(|t| t.id == bump));
        }

        // Only an unconfirmed send of this wallet that signals
        // replaceability can be bumped.
        #[test]
        fn only_an_unconfirmed_replaceable_send_of_this_wallet_is_bumped() {
            use bdk_wallet::bitcoin::{absolute, transaction, OutPoint, Sequence, TxIn};
            let mut s = setup();
            for missing in ["not-a-txid", "4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b"] {
                assert_eq!(
                    refusal(&block_on(s.w.fee_bump_quote(missing)).unwrap_err()),
                    Some(FeeBumpRefusal::NotFound)
                );
            }

            // A deposit from another wallet, even one that signals, and
            // whose fee the wallet can read.
            let to = s.w.wallet.peek_address(KeychainKind::External, 1).address;
            let theirs =
                OutPoint::new("4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b".parse().unwrap(), 7);
            s.w.wallet.insert_txout(theirs, TxOut { value: Amount::from_sat(80_000), script_pubkey: payee() });
            let deposit = bdk_wallet::bitcoin::Transaction {
                version: transaction::Version::TWO,
                lock_time: absolute::LockTime::ZERO,
                input: vec![TxIn {
                    previous_output: theirs,
                    sequence: Sequence::ENABLE_RBF_NO_LOCKTIME,
                    ..Default::default()
                }],
                output: vec![TxOut { value: Amount::from_sat(70_000), script_pubkey: to.script_pubkey() }],
            };
            let deposit_id = deposit.compute_txid().to_string();
            s.w.wallet.apply_unconfirmed_txs([(deposit, 1)]);
            let err = block_on(s.w.fee_bump_quote(&deposit_id)).unwrap_err();
            assert_eq!(refusal(&err), Some(FeeBumpRefusal::NotOutgoing));

            // A send of this wallet that does not signal.
            let psbt = {
                let to = destination_script(&s.w.wallet, &request(0)).unwrap();
                let mut builder = s.w.wallet.build_tx();
                builder.add_recipient(to, Amount::from_sat(10_000));
                builder.fee_rate(FeeRate::from_sat_per_kwu(500));
                builder.set_exact_sequence(Sequence::MAX);
                builder.finish().unwrap()
            };
            let final_tx = block_on(s.w.sign(psbt)).unwrap();
            let final_id = final_tx.compute_txid().to_string();
            s.w.wallet.apply_unconfirmed_txs([(final_tx, 1)]);
            let err = block_on(s.w.fee_bump_quote(&final_id)).unwrap_err();
            assert_eq!(refusal(&err), Some(FeeBumpRefusal::NotReplaceable));
            assert_eq!(
                refusal(&block_on(s.w.prepare_fee_bump(&final_id, 5.0)).unwrap_err()),
                Some(FeeBumpRefusal::NotReplaceable)
            );

            // A send in a block.
            confirm(&mut s.w, &final_id, 1);
            let err = block_on(s.w.fee_bump_quote(&final_id)).unwrap_err();
            assert_eq!(refusal(&err), Some(FeeBumpRefusal::Confirmed));
            assert!(s.electrum.broadcasts().is_empty());
            assert!(block_on(journal(&s.kv).list()).unwrap().is_empty());
        }

        // A later send from the change of a send would drop out with a bump
        // of it: that send is not bumped, though the later one can be.
        #[test]
        fn a_send_whose_change_funds_a_later_send_is_not_bumped() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            // The only coin left is the change of that send.
            let later = block_on(s.w.send_onchain(&pay(10_000))).unwrap().tx_id;
            let spent = inputs(&sent(&s.electrum, 1));
            assert!(spent.iter().all(|coin| coin.starts_with(txid.as_str())), "{spent:?}");

            let quote = block_on(s.w.fee_bump_quote(&txid)).unwrap_err();
            let prepare = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap_err();

            assert_eq!(refusal(&quote), Some(FeeBumpRefusal::HasDescendants));
            assert_eq!(refusal(&prepare), Some(FeeBumpRefusal::HasDescendants));
            assert!(block_on(s.w.fee_bump_quote(&later)).is_ok());
        }

        // A peg-in funding keeps its txid: its order records it.
        #[test]
        fn a_peg_in_funding_is_not_bumped() {
            let mut s = setup();
            let prepared = block_on(s.w.prepare_send(DEST, 30_000, false, Some(2))).unwrap();
            let signed = block_on(s.w.sign_peg_funding(&prepared, "order-9")).unwrap();
            let funding = block_on(s.w.submit_journaled(signed)).unwrap().tx_id;

            assert_eq!(refusal(&block_on(s.w.fee_bump_quote(&funding)).unwrap_err()), Some(FeeBumpRefusal::PegFunding));
            assert_eq!(
                refusal(&block_on(s.w.prepare_fee_bump(&funding, 5.0)).unwrap_err()),
                Some(FeeBumpRefusal::PegFunding)
            );
        }

        // A SideShift deposit keeps its txid too: the shift takes one
        // deposit. It is journaled as one, and blocks another while its
        // outcome is unknown.
        #[test]
        fn a_sideshift_deposit_is_journaled_as_one_and_not_bumped() {
            let mut s = setup();
            let prepared = block_on(s.w.prepare_send(DEST, 30_000, false, Some(2))).unwrap();
            let signed = block_on(s.w.sign_sideshift_deposit(&prepared)).unwrap();
            let op = block_on(s.w.ops().get(&signed.op_id)).unwrap().unwrap();
            assert_eq!((op.kind, op.purpose), (OperationKind::BtcSend, Some(SendPurpose::CrossChain)));
            assert_eq!(op.blocks(), [SpendKind::CrossChain]);
            let deposit = block_on(s.w.submit_journaled(signed)).unwrap().tx_id;

            let quote = block_on(s.w.fee_bump_quote(&deposit)).unwrap_err();
            assert_eq!(refusal(&quote), Some(FeeBumpRefusal::SideshiftDeposit));
            let prepare = block_on(s.w.prepare_fee_bump(&deposit, 5.0)).unwrap_err();
            assert_eq!(refusal(&prepare), Some(FeeBumpRefusal::SideshiftDeposit));

            // An exact amount only, and never above the quoted fee.
            let drain = block_on(s.w.prepare_send(DEST, 0, true, Some(2))).unwrap();
            assert!(block_on(s.w.sign_sideshift_deposit(&drain)).is_err());
            let mut cheaper = block_on(s.w.prepare_send(DEST, 20_000, false, Some(2))).unwrap();
            cheaper.network_fee_sat -= 1;
            let e = block_on(s.w.sign_sideshift_deposit(&cheaper)).unwrap_err();
            assert!(matches!(e, Error::FeeLimitExceeded { .. }), "{e:?}");
        }

        // The extra fee comes from the change only: without change, or with
        // too little for the rate, the bump is refused, even when the
        // wallet holds another coin that could pay.
        #[test]
        fn a_bump_takes_its_fee_from_the_change_and_never_from_another_coin() {
            let mut s = setup();
            let small = block_on(s.w.send_onchain(&pay(99_000))).unwrap().tx_id;
            // A coin that could pay any fee, confirmed: BDK would add it to
            // a bump on its own.
            let other = fund_from(&mut s.w, 500_000, 1);
            confirm(&mut s.w, &other.txid.to_string(), 1);
            let quote = block_on(s.w.fee_bump_quote(&small)).unwrap();
            assert!(quote.change_sat > 0 && quote.change_sat < 1_000, "{}", quote.change_sat);
            let max = quote.max_fee_rate_sat_per_vb.unwrap();

            let err = block_on(s.w.prepare_fee_bump(&small, max + 10.0)).unwrap_err();

            assert_eq!(refusal(&err), Some(FeeBumpRefusal::ChangeTooSmall));
            // Up to the highest rate the change pays, it builds, from the
            // send's own coins.
            let draft = block_on(s.w.prepare_fee_bump(&small, max)).unwrap();
            assert_eq!(draft.inputs, inputs(&sent(&s.electrum, 0)));
            assert!(!draft.inputs.contains(&other.to_string()));
            assert_eq!(draft.amount_sat, 99_000);

            // A drain has no change at all.
            let mut s = setup();
            let drained = block_on(s.w.send_onchain(&drain())).unwrap().tx_id;
            let quote = block_on(s.w.fee_bump_quote(&drained)).unwrap();
            assert_eq!((quote.change_sat, quote.max_fee_rate_sat_per_vb), (0, None));
            fund_from(&mut s.w, 500_000, 1);
            let err = block_on(s.w.prepare_fee_bump(&drained, 5.0)).unwrap_err();
            assert_eq!(refusal(&err), Some(FeeBumpRefusal::NoChange));
        }

        #[test]
        fn a_bump_beats_the_send_by_the_relay_increment() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let quote = block_on(s.w.fee_bump_quote(&txid)).unwrap();

            for rate in [2.0, quote.min_fee_rate_sat_per_vb - 0.1] {
                let err = block_on(s.w.prepare_fee_bump(&txid, rate)).unwrap_err();
                assert_eq!(refusal(&err), Some(FeeBumpRefusal::RateTooLow), "{rate}");
            }
            for rate in [f64::NAN, 0.0, -1.0, 1e6] {
                let err = block_on(s.w.prepare_fee_bump(&txid, rate)).unwrap_err();
                assert!(matches!(err, Error::InvalidFeeRate { chain: ChainId::Bitcoin, .. }), "{rate}: {err:?}");
            }
            let draft = block_on(s.w.prepare_fee_bump(&txid, quote.min_fee_rate_sat_per_vb)).unwrap();
            assert!(draft.fee_sat >= quote.fee_sat + quote.vsize, "{} vs {}", draft.fee_sat, quote.fee_sat);
            assert!(block_on(journal(&s.kv).list()).unwrap().len() == 1, "nothing journaled by a review");
        }

        // A send with an unknown outcome blocks a bump of the wallet (a bump
        // is a send again), at review and at confirm.
        #[test]
        fn no_bump_while_a_payment_has_an_unknown_outcome() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let draft = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap();
            fund_from(&mut s.w, 50_000, 1);
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            assert!(block_on(s.w.send_onchain(&request(10_000))).is_err());
            s.electrum.set_broadcast(Broadcast::Accept);

            let at_review = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap_err();
            let at_confirm = block_on(s.w.send_fee_bump(&draft.draft_id)).unwrap_err();

            assert_eq!(refusal(&at_review), Some(FeeBumpRefusal::OperationPending));
            assert_eq!(refusal(&at_confirm), Some(FeeBumpRefusal::OperationPending));
            assert_eq!(s.electrum.broadcasts().len(), 2, "the send and the unknown one only");
            assert_eq!(block_on(journal(&s.kv).list()).unwrap().len(), 2);
        }

        // A bump draft is signed once, not after it expires, and not once
        // the send it replaces confirmed.
        #[test]
        fn a_bump_draft_is_signed_once_and_only_while_its_send_is_unconfirmed() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let first = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap();
            let late = block_on(s.w.prepare_fee_bump(&txid, 6.0)).unwrap();
            // A bump draft is no send draft.
            assert!(matches!(block_on(s.w.send_draft(&first.draft_id)), Err(Error::DraftStale { .. })));
            s.w.clock.advance(crate::wallet::drafts::DRAFT_TTL_MS);
            assert!(matches!(block_on(s.w.send_fee_bump(&late.draft_id)), Err(Error::DraftStale { .. })));
            assert!(matches!(block_on(s.w.send_fee_bump(&first.draft_id)), Err(Error::DraftStale { .. })));

            let draft = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap();
            let again = block_on(s.w.prepare_fee_bump(&txid, 6.0)).unwrap();
            let bump = block_on(s.w.send_fee_bump(&draft.draft_id)).unwrap().tx_id;
            assert!(matches!(block_on(s.w.send_fee_bump(&draft.draft_id)), Err(Error::DraftStale { .. })));
            // The send it was built against was replaced.
            assert!(matches!(block_on(s.w.send_fee_bump(&again.draft_id)), Err(Error::DraftStale { .. })));

            let next = block_on(s.w.prepare_fee_bump(&bump, 9.0)).unwrap();
            confirm(&mut s.w, &bump, 1);
            let err = block_on(s.w.send_fee_bump(&next.draft_id)).unwrap_err();
            assert!(matches!(err, Error::DraftStale { .. }), "{err:?}");
            assert_eq!(s.electrum.broadcasts().len(), 2);
            assert_eq!(block_on(journal(&s.kv).list()).unwrap().len(), 2);
        }

        // What is signed is what the review showed: a bump draft whose
        // transaction pays the recipient less, pays someone else, or a
        // higher fee, signs nothing.
        #[test]
        fn a_bump_that_differs_from_its_review_signs_nothing() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let mut tampered = |edit: &dyn Fn(&mut Psbt, &ScriptBuf), cheaper_by: u64| {
                let id = block_on(s.w.prepare_fee_bump(&txid, 5.0)).unwrap().draft_id;
                let mut psbt = s.w.bump_drafts.take(&id, 1_000).unwrap().psbt;
                edit(&mut psbt, &payee());
                let fee_sat = psbt.fee().unwrap().to_sat() - cheaper_by;
                let draft = BumpDraft {
                    psbt,
                    replaces: Txid::from_str(&txid).unwrap(),
                    destination: PAYEE.into(),
                    amount_sat: 30_000,
                    fee_sat,
                };
                let (id, _) = s.w.bump_drafts.insert(1_000, draft);
                block_on(s.w.send_fee_bump(&id)).unwrap_err()
            };
            let change = |psbt: &mut Psbt, to: &ScriptBuf| {
                psbt.unsigned_tx.output.iter().position(|o| &o.script_pubkey != to).unwrap()
            };

            let less = tampered(
                &|psbt, to| {
                    let c = change(psbt, to);
                    let r = psbt.unsigned_tx.output.iter().position(|o| &o.script_pubkey == to).unwrap();
                    psbt.unsigned_tx.output[r].value -= Amount::from_sat(1_000);
                    psbt.unsigned_tx.output[c].value += Amount::from_sat(1_000);
                },
                0,
            );
            assert!(matches!(less, Error::AmountChanged { expected_sat: 30_000, actual_sat: 29_000 }), "{less:?}");

            let elsewhere = tampered(
                &|psbt, to| {
                    let c = change(psbt, to);
                    psbt.unsigned_tx.output[c].script_pubkey =
                        Address::from_str("bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq")
                            .unwrap()
                            .assume_checked()
                            .script_pubkey();
                },
                0,
            );
            assert!(elsewhere.to_string().contains("outside the wallet"), "{elsewhere}");

            let dearer = tampered(&|_, _| {}, 1);
            assert!(matches!(dearer, Error::FeeLimitExceeded { .. }), "{dearer:?}");

            assert_eq!(s.electrum.broadcasts().len(), 1);
            assert_eq!(block_on(journal(&s.kv).list()).unwrap().len(), 1);
        }

        // A send whose coin another device spent reads replaced, not
        // pending forever; the journal follows once that spend confirms.
        #[test]
        fn a_send_whose_coin_another_device_spent_reads_replaced() {
            let mut s = setup();
            let txid = sent_at_two_sat_per_vbyte(&mut s);
            let coin = inputs(&sent(&s.electrum, 0))[0].clone();

            spend_elsewhere(&mut s.w, &coin);
            s.w.refresh_cache(2_000);

            assert_eq!(row(&s.w, &txid).status, TransactionStatus::Replaced);
            assert_eq!(op_of(&s.kv, &txid).state, OperationState::Succeeded, "the other spend is unconfirmed");
        }
    }

    #[test]
    fn keeps_a_fee_rate_below_one_sat_per_vbyte() {
        assert_eq!(fee_rate_from_sat_per_vb(0.1).unwrap().to_sat_per_kwu(), 25);
        assert_eq!(fee_rate_from_sat_per_vb(0.5).unwrap().to_sat_per_kwu(), 125);
        assert_eq!(fee_rate_from_sat_per_vb(1.0).unwrap().to_sat_per_kwu(), 250);
        assert_eq!(fee_rate_from_sat_per_vb(2.7).unwrap().to_sat_per_kwu(), 675);

        let mut w = connect(MemoryKv::new());
        fund(&mut w, 100_000);
        let dest = "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g";
        let mut req = SendRequest::new(ChainId::Bitcoin, dest, 30_000);
        req.fee_rate_override_sat_per_vbyte = Some(1.0);
        let one = block_on(w.estimate_fee(&req)).unwrap().absolute_fee_sat;
        req.fee_rate_override_sat_per_vbyte = Some(0.1);
        let est = block_on(w.estimate_fee(&req)).unwrap();
        // About 141 vB at 0.1 sat/vB, not at 1 sat/vB. BDK rounds each part
        // of the fee up, so a tiny rate pays a few sats more.
        assert!(est.absolute_fee_sat >= 14 && est.absolute_fee_sat <= 20, "{}", est.absolute_fee_sat);
        assert!(est.absolute_fee_sat * 5 < one, "{} vs {one}", est.absolute_fee_sat);

        let (tx, fee) = block_on(w.build_signed(&req)).unwrap();
        assert_eq!(fee, est.absolute_fee_sat);
        assert!(tx.output.iter().any(|o| o.value.to_sat() == 30_000));

        // A drain of the whole wallet keeps the fraction too.
        let mut drain = SendRequest::new(ChainId::Bitcoin, dest, 0);
        drain.drain = true;
        drain.fee_rate_override_sat_per_vbyte = Some(1.0);
        let one = block_on(w.estimate_fee(&drain)).unwrap().absolute_fee_sat;
        drain.fee_rate_override_sat_per_vbyte = Some(0.4);
        let tenths = block_on(w.estimate_fee(&drain)).unwrap().absolute_fee_sat;
        assert!(tenths * 2 < one, "{tenths} vs {one}");
    }

    const ADDR0: &str = "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu";
    const ADDR1: &str = "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g";
    const CHANGE0: &str = "bc1q8c6fshw2dlwun7ekn9qwf37cu2rn755upcp6el";

    #[test]
    fn derived_addresses_follow_bip84_and_reveal_nothing() {
        let w = connect(MemoryKv::new());
        let ext = w.derived_addresses(Keychain::External, 0, 2);
        assert_eq!(ext.iter().map(|a| a.address.as_str()).collect::<Vec<_>>(), [ADDR0, ADDR1]);
        assert_eq!(ext.iter().map(|a| a.index).collect::<Vec<_>>(), [0, 1]);
        assert!(ext.iter().all(|a| !a.used && a.keychain == Keychain::External && a.unconfidential.is_none()));
        assert!(ext[0].script_hex.starts_with("0014") && ext[0].script_hex.len() == 44, "{}", ext[0].script_hex);
        let int = w.derived_addresses(Keychain::Internal, 0, 1);
        assert_eq!((int[0].address.as_str(), int[0].keychain), (CHANGE0, Keychain::Internal));
        let page = w.derived_addresses(Keychain::External, 1, 1);
        assert_eq!(page[0].address, ADDR1);
        assert!(w.derived_addresses(Keychain::External, 0, 0).is_empty());
        assert_eq!(w.bdk().derivation_index(KeychainKind::External), None);
    }

    #[test]
    fn is_mine_reports_keychain_and_index() {
        let w = connect(MemoryKv::new());
        assert_eq!(w.is_mine(ADDR1).unwrap(), Some(AddressOwnership { keychain: Keychain::External, index: 1 }));
        assert_eq!(w.is_mine(CHANGE0).unwrap(), Some(AddressOwnership { keychain: Keychain::Internal, index: 0 }));
        // Foreign mainnet address.
        assert_eq!(w.is_mine("bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq").unwrap(), None);
        // Past the lookahead window (no index revealed yet).
        let far = w.wallet.peek_address(KeychainKind::External, LOOKAHEAD + 5).address.to_string();
        assert_eq!(w.is_mine(&far).unwrap(), None);
        assert!(matches!(w.is_mine("not-an-address"), Err(Error::InvalidInput(_))));
        assert!(matches!(w.is_mine("tb1qcr8te4kr609gcawutmrza0j4xv80jy8zeqchgx"), Err(Error::InvalidInput(_))));
    }

    #[test]
    fn utxos_used_flags_and_next_unused_follow_history() {
        let mut w = connect(MemoryKv::new());
        assert!(w.unspent_outputs().is_empty());
        let first = block_on(w.next_unused_address()).unwrap();
        assert_eq!(first, NextUnusedAddress { index: 0, address: ADDR0.into(), used: false });

        fund(&mut w, 42_000);
        let utxos = w.unspent_outputs();
        assert_eq!(utxos.len(), 1);
        let u = &utxos[0];
        assert_eq!((u.address.as_str(), u.keychain, u.index, u.amount_sat), (ADDR0, Keychain::External, 0, 42_000));
        assert_eq!((u.vout, u.asset_id.clone(), u.is_confirmed()), (0, None, false));
        assert_eq!(u.outpoint(), format!("{}:0", u.txid));
        assert_eq!(u.script_hex, w.derived_addresses(Keychain::External, 0, 1)[0].script_hex);

        let ext = w.derived_addresses(Keychain::External, 0, 2);
        assert_eq!((ext[0].used, ext[1].used), (true, false));

        // Index 0 has history: the walk moves to index 1 and reveals it.
        let next = block_on(w.next_unused_address()).unwrap();
        assert_eq!(next, NextUnusedAddress { index: 1, address: ADDR1.into(), used: false });
        assert_eq!(w.bdk().derivation_index(KeychainKind::External), Some(1));
        // Unused: the same address comes back.
        assert_eq!(block_on(w.next_unused_address()).unwrap().index, 1);
    }

    #[test]
    fn futures_are_send_on_native() {
        fn assert_send<T: Send>(_: &T) {}
        let mut w = connect(MemoryKv::new());
        let f = w.sync();
        assert_send(&f);
        drop(f);
        let req = SendRequest::new(ChainId::Bitcoin, "bc1q", 1);
        let f = w.send_onchain(&req);
        assert_send(&f);
        drop(f);
        let f = w.fee_estimates();
        assert_send(&f);
    }

    #[test]
    fn noop_sleeper_is_ready() {
        let f = NoopSleeper::sleep(Duration::from_secs(60));
        block_on(f);
        assert!(esplora_client("https://blockstream.info/api").is_ok());
    }
}
