//! Liquid wallet.
//!
//! The LWK wollet persists its updates through a [`store::JournalStore`]
//! that the wallet flushes into a [`KvStore`]. Network calls use the LWK
//! async esplora client.

pub mod classify;
mod ledger;
mod payjoin;
mod reveal;
pub mod store;
mod swap_sign;
pub mod uri;

use std::collections::{HashMap, HashSet};
use std::str::FromStr;
use std::sync::Arc;

use lwk_common::Signer;
use lwk_wollet::asyncr::EsploraClient;
use lwk_wollet::clients::EsploraClientBuilder;
use lwk_wollet::elements::pset::PartiallySignedTransaction;
use lwk_wollet::elements::{Address, AssetId, OutPoint, Script, Txid};
use lwk_wollet::{BuiltTx, Chain, Wollet, WolletBuilder, WolletDescriptor};

use self::classify::{apply_optimistic_delta, map_balance, LwkTxView};
use self::ledger::Ledger;
use self::reveal::ReceiverBook;
use self::store::{flush_journal, load_journal, mark_whole, was_torn, wipe_prefix, JournalStore, STORE_PREFIX};
use super::descriptors::{liquid_descriptor, liquid_network, liquid_policy_asset, liquid_signer};
use super::drafts::{stale, DraftBook};
use super::endpoints::EndpointResolver;
use super::explorer::{
    hex, index_range, AddressOwnership, DerivedAddressInfo, Keychain, NextUnusedAddress, WalletUtxoInfo,
};
use super::fees::liquid_fee_rate;
use super::progress::{ScanProgress, ScanStep};
use super::tracker::{sort_newest_first, TxTracker};
use super::unless_stopped;
use crate::domain::{
    AppNetwork, Balance, BroadcastResult, ChainId, FeeEstimate, LiquidSendDraft, LiquidUtxo, ReceiveAddress, SendDraft,
    SendRequest, ServiceLifecycle, ServiceState, SyncOutcome, Transaction, TransactionDirection, TransactionEvent,
    TransactionSource, TransactionStatus, WalletCredentials,
};
use crate::ports::{Clock, KvStore, Timer};
use crate::store::operations::{At, OperationJournal, OperationKind, OperationSummary, SendPurpose};
use crate::wallet::backend::ChainBackend;
#[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
use crate::wallet::backend::{ElectrumConfig, LiquidDownloads, LiquidElectrum, Scripts};
#[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
use crate::wallet::broadcast::electrum_refusal;
use crate::wallet::broadcast::{classify_broadcast, lwk_esplora_refusal, BroadcastFailure};
use crate::{Error, Result};

const CHAIN: ChainId = ChainId::Liquid;

fn svc(e: impl std::fmt::Display) -> Error {
    Error::service(CHAIN, e)
}

fn send_build_error(error: lwk_wollet::Error, policy: &str) -> Error {
    match error {
        lwk_wollet::Error::InsufficientFunds { missing_sats, asset_id } if asset_id.to_string() == policy => {
            Error::InsufficientFeeAsset { missing_sat: missing_sats }
        }
        other => svc(format!("lwk buildAssetTx failed: {other}")),
    }
}

/// Message when a drain amount cannot be computed.
pub const DRAIN_AMOUNT_ERROR: &str = "não foi possível calcular o valor do envio total";

/// True for LWK errors that mean the persisted state drifted and a wipe
/// plus rescan fixes it.
///
/// A store that the descriptor cannot decrypt belongs to another wallet,
/// for example the one the device had before a new wallet was created or
/// imported: the store prefix does not depend on the wallet. LWK reports
/// it as an encryption error of the store.
pub fn is_recoverable_persistence_error(desc: &str) -> bool {
    desc.contains("UpdateOnDifferentStatus") || desc.contains("UpdateHeightTooOld") || desc.contains("encryption error")
}

fn describe(e: &lwk_wollet::Error) -> String {
    format!("{e} ({e:?})")
}

/// Unused addresses the ownership check derives per chain, past the last
/// used one.
pub const OWNERSHIP_SCAN_LIMIT: u32 = 200;

fn to_keychain(c: Chain) -> Keychain {
    match c {
        Chain::External => Keychain::External,
        Chain::Internal => Keychain::Internal,
    }
}

/// Unsigned send plus the numbers the UI shows.
#[derive(Debug, Clone, PartialEq)]
pub struct BuiltLiquidSend {
    /// Base64 PSET.
    pub pset: String,
    /// Amount the destination receives, in the asset's base units.
    pub amount_sat: u64,
    /// Network fee, always in L-BTC sats.
    pub fee_sat: u64,
    pub fee_rate_sat_per_kvb: f64,
    pub asset_id: String,
}

/// A send built for review by [`LiquidWallet::prepare_draft`]: the unsigned
/// PSET and what it pays.
struct LiquidDraft {
    pset: String,
    /// The request, with the amount that reaches the destination.
    request: SendRequest,
    address: Address,
    asset_id: String,
    amount_sat: u64,
    fee_sat: u64,
    /// Set for a send whose network fee SideSwap pays (see
    /// [`payjoin::PayjoinDraft`]); it confirms through
    /// [`LiquidWallet::begin_payjoin`], never [`LiquidWallet::send_draft`].
    payjoin: Option<payjoin::PayjoinDraft>,
}

/// What `pset` pays to `address` in `asset`, from the explicit values the
/// builder keeps in each output.
fn paid_to(pset: &PartiallySignedTransaction, address: &Address, asset: &str) -> Result<u64> {
    let script = address.script_pubkey();
    let asset = AssetId::from_str(asset).map_err(|_| svc("Invalid asset"))?;
    pset.outputs()
        .iter()
        .filter(|o| o.script_pubkey == script && o.asset == Some(asset))
        .try_fold(0u64, |sum, o| sum.checked_add(o.amount?))
        .ok_or_else(|| svc("cannot read the amount the send pays"))
}

/// The coins `pset` spends.
fn pset_inputs(pset: &PartiallySignedTransaction) -> Vec<OutPoint> {
    pset.inputs().iter().map(|i| OutPoint::new(i.previous_txid, i.previous_output_index)).collect()
}

/// LWK wollet plus esplora client.
pub struct LiquidWallet<K: KvStore, C: Clock> {
    wollet: Ledger,
    journal: JournalStore,
    network: AppNetwork,
    kv: K,
    clock: C,
    endpoints: EndpointResolver,
    client: Option<(String, EsploraClient)>,
    backend: ChainBackend,
    #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
    electrum: Option<LiquidElectrum>,
    /// What the scans that stopped had downloaded. It outlives the
    /// connection, so the next scan does not start over.
    #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
    downloads: LiquidDownloads,
    /// The addresses, which every scan goes through.
    #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
    scripts: Scripts,
    tracker: TxTracker,
    last_list: Vec<Transaction>,
    last_balance: Balance,
    state: ServiceState,
    drafts: DraftBook<LiquidDraft>,
    /// The recipients of the last builds, see [`reveal`].
    receivers: ReceiverBook,
    /// Bounds every [`Self::sync`]. `None` waits as long as the server.
    sync_limit: Option<SyncLimit>,
    /// Hears how far the first scan is.
    progress: ScanProgress,
    /// When the last [`Self::sync`] began, whatever its outcome. `None`
    /// until the first one.
    last_scan_started_ms: Option<u64>,
}

/// A build scans first only when the last scan began at least this long
/// ago. The send form builds at each edit for its fee estimate, and the app
/// syncs on its own every minute: a scan per build made every edit wait on
/// a full scan of the wallet.
const PRESYNC_MAX_AGE_MS: u64 = 30_000;

/// Requests one esplora scan keeps in flight. LWK asks one at a time by
/// default, and a scan asks for each address up to 20 unused ones per
/// chain, so at least 40 requests: one at a time, a phone's latency adds up
/// to seconds. Four stays within what public esplora servers allow.
const ESPLORA_CONCURRENCY: usize = 4;

/// Longest wait of a [`LiquidWallet::sync`], and the timer that measures it.
#[derive(Clone)]
struct SyncLimit {
    timer: Arc<dyn Timer>,
    ms: u64,
}

impl<K: KvStore + Clone, C: Clock> LiquidWallet<K, C> {
    /// Builds the descriptor and the wollet from the stored updates.
    /// Wipes the store once and retries if LWK reports drifted state, or a
    /// store of another wallet (see [`is_recoverable_persistence_error`]).
    ///
    /// NOTE: connect does not prime balance or history;
    /// the first [`Self::sync`] does (or [`Self::refresh_balance`]).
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
        let descriptor =
            liquid_descriptor(&credentials.mnemonic, network).map_err(|e| svc(format!("lwk init failed: {e}")))?;
        if was_torn(&kv).await? {
            wipe_prefix(&kv, STORE_PREFIX).await?;
            mark_whole(&kv).await?;
        }
        let journal = load_journal(&kv, STORE_PREFIX).await?;
        let (wollet, journal) = match Self::build_wollet(network, &descriptor, &journal) {
            Ok(w) => (w, journal),
            Err(desc) if is_recoverable_persistence_error(&desc) => {
                wipe_prefix(&kv, STORE_PREFIX).await?;
                let fresh = JournalStore::new();
                let w = Self::build_wollet(network, &descriptor, &fresh)
                    .map_err(|d| svc(format!("lwk init failed after wipe recovery: {d}")))?;
                (w, fresh)
            }
            Err(desc) => return Err(svc(format!("lwk init failed: {desc}"))),
        };
        flush_journal(&kv, STORE_PREFIX, &journal, |_, _| ()).await?;
        Ok(Self {
            wollet: Ledger::new(wollet),
            journal,
            network,
            kv,
            clock,
            endpoints,
            client: None,
            backend: ChainBackend::Esplora,
            #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
            electrum: None,
            #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
            downloads: LiquidDownloads::default(),
            #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
            scripts: Scripts::default(),
            tracker: TxTracker::new(),
            last_list: Vec::new(),
            last_balance: Balance::default(),
            state: ServiceState { lifecycle: ServiceLifecycle::Connected, failure: None, last_sync_at_ms: None },
            drafts: DraftBook::default(),
            receivers: ReceiverBook::default(),
            sync_limit: None,
            progress: ScanProgress::default(),
            last_scan_started_ms: None,
        })
    }

    fn build_wollet(
        network: AppNetwork,
        descriptor: &WolletDescriptor,
        journal: &JournalStore,
    ) -> std::result::Result<Wollet, String> {
        WolletBuilder::new(liquid_network(network), descriptor.clone())
            .with_stores(Arc::new(journal.clone()))
            .and_then(|b| b.build())
            .map_err(|e| describe(&e))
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

    /// Underlying LWK wollet, read-only.
    pub fn wollet(&self) -> &Wollet {
        &self.wollet
    }

    /// Policy asset (L-BTC) id of the network.
    pub fn policy_asset(&self) -> &'static str {
        liquid_policy_asset(self.network)
    }

    pub fn activity_views(&self) -> Result<(Vec<LwkTxView>, u32)> {
        let history = self.wollet.history().map_err(|e| svc(format!("activity unavailable: {e}")))?;
        Ok((history.views.clone(), self.wollet.tip().height()))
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

    async fn flush(&self) -> Result<()> {
        let wrote = |written, total| self.progress.at(ScanStep::Saving, written, Some(total));
        flush_journal(&self.kv, STORE_PREFIX, &self.journal, wrote).await.map(|_| ())
    }

    /// Switches the chain backend. Drops cached connections.
    ///
    /// Electrum needs the `electrum` feature and a native target. Pair the
    /// switch with matching endpoints, for example
    /// [`EndpointResolver::with_electrum_defaults`].
    pub fn set_backend(&mut self, backend: ChainBackend, endpoints: EndpointResolver) -> Result<()> {
        crate::wallet::bitcoin::ensure_backend_supported(&backend)?;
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
    async fn electrum_client(&mut self, config: &ElectrumConfig) -> Result<LiquidElectrum> {
        let url = self.endpoints.current(CHAIN)?.to_owned();
        if let Some(c) = &self.electrum {
            if c.url() == url {
                return Ok(c.clone());
            }
        }
        match LiquidElectrum::connect(&url, config, self.downloads.clone()).await {
            Ok(c) => {
                self.electrum = Some(c.clone());
                Ok(c)
            }
            Err(e) => {
                self.endpoints.report_failure(CHAIN);
                Err(e)
            }
        }
    }

    /// Full scan through the configured backend.
    async fn fetch_update(&mut self) -> Result<Option<lwk_wollet::Update>> {
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let ChainBackend::Electrum(config) = self.backend.clone() {
            let client = self.electrum_client(&config).await.map_err(|e| svc(format!("lwk sync failed: {e}")))?;
            return match client.full_scan(&self.wollet, &self.scripts, &self.progress).await {
                Ok(u) => Ok(u),
                Err(e) => {
                    self.electrum = None;
                    self.endpoints.report_failure(CHAIN);
                    Err(svc(format!("lwk sync failed: {e}")))
                }
            };
        }
        let (url, mut client) = self.take_client()?;
        let scanned = client.full_scan(&self.wollet).await;
        self.client = Some((url, client));
        scanned.map_err(|e| {
            self.endpoints.report_failure(CHAIN);
            svc(format!("lwk sync failed: {}", describe(&e)))
        })
    }

    /// Broadcasts through the configured backend. A node answer that the
    /// transaction is already there counts as accepted. Returns the txid.
    async fn broadcast_classified(
        &mut self,
        tx: lwk_wollet::elements::Transaction,
    ) -> std::result::Result<String, BroadcastFailure> {
        let txid = tx.txid().to_string();
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let ChainBackend::Electrum(config) = self.backend.clone() {
            let client = match self.electrum_client(&config).await {
                Ok(c) => c,
                // Nothing was sent: the connection never opened.
                Err(e) => return Err(BroadcastFailure::Unknown(e.to_string())),
            };
            return match client.broadcast(tx).await {
                Ok(t) => Ok(t),
                Err(e) => {
                    let text = e.to_string();
                    let outcome = classify_broadcast(&text, electrum_refusal(&text));
                    if matches!(outcome, Err(BroadcastFailure::Unknown(_))) {
                        self.electrum = None;
                        self.endpoints.report_failure(CHAIN);
                    }
                    outcome.map(|()| txid)
                }
            };
        }
        let (url, client) = match self.take_client() {
            Ok(c) => c,
            Err(e) => return Err(BroadcastFailure::Unknown(e.to_string())),
        };
        let r = client.broadcast(&tx).await;
        self.client = Some((url, client));
        match r {
            Ok(t) => Ok(t.to_string()),
            Err(e) => {
                let text = describe(&e);
                classify_broadcast(&text, lwk_esplora_refusal(&text)).map(|()| txid)
            }
        }
    }

    /// The journal, with the time of the wallet's clock now.
    fn ops(&self) -> OperationJournal<K, At> {
        OperationJournal::new(self.kv.clone(), At(self.clock.now_ms()))
    }

    /// Outpoints of Liquid sends, swaps and peg-outs that may already be on
    /// the network or are about to be: no new transaction may spend them
    /// until the reconciler proves they were not sent.
    pub async fn reserved_outpoints(&self) -> Result<Vec<OutPoint>> {
        let mut out = Vec::new();
        for op in self.ops().list().await? {
            if op.kind.wallet() != CHAIN || !op.state.reserves_inputs() {
                continue;
            }
            out.extend(op.inputs.iter().filter_map(|i| parse_outpoint(i)));
        }
        Ok(out)
    }

    /// The wallet outputs a builder may use: all but the reserved ones, or
    /// `None` (no restriction) when nothing is reserved.
    async fn spendable_outpoints(&self) -> Result<Option<Vec<OutPoint>>> {
        let reserved = self.reserved_outpoints().await?;
        if reserved.is_empty() {
            return Ok(None);
        }
        let utxos = self.wollet.utxos().map_err(|e| svc(format!("lwk utxos failed: {}", describe(&e))))?;
        Ok(Some(utxos.into_iter().map(|u| u.outpoint).filter(|o| !reserved.contains(o)).collect()))
    }

    fn take_client(&mut self) -> Result<(String, EsploraClient)> {
        let url = self.endpoints.current(CHAIN)?.to_owned();
        match self.client.take() {
            Some((u, c)) if u == url => Ok((u, c)),
            _ => {
                let client = EsploraClientBuilder::new(&url, liquid_network(self.network))
                    .concurrency(ESPLORA_CONCURRENCY)
                    .build()
                    .map_err(|e| svc(format!("lwk esplora client failed: {}", describe(&e))))?;
                Ok((url, client))
            }
        }
    }

    fn balances_raw(&self) -> Result<Vec<(String, u64)>> {
        let b = self.wollet.balance().map_err(|e| svc(format!("lwk balances failed: {e}")))?;
        Ok(b.iter().map(|(a, v)| (a.to_string(), *v)).collect())
    }

    fn asset_balance(&self, asset_id: &str) -> Result<u64> {
        Ok(self.balances_raw()?.into_iter().find(|(a, _)| a == asset_id).map(|(_, v)| v).unwrap_or(0))
    }

    /// Bounds every [`Self::sync`] at `limit_ms` of `timer`: the ones the
    /// host asks for, and the ones the wallet runs itself before a build
    /// (see [`Self::presync`]). A hung server then holds the wallet, and the
    /// host's lock on it, for that long at most.
    pub fn set_sync_limit(&mut self, timer: Arc<dyn Timer>, limit_ms: u64) {
        self.sync_limit = Some(SyncLimit { timer, ms: limit_ms });
    }

    /// Tells `progress` how far the first scan is, while it runs.
    pub fn set_progress(&mut self, progress: ScanProgress) {
        self.progress = progress;
    }

    /// True until the first scan ends. That scan reads the whole history, so
    /// bound it with [`ScanProgress::stalled`] and not with a fixed time: a
    /// large wallet would never open.
    pub fn never_synced(&self) -> bool {
        self.wollet.never_scanned()
    }

    /// Full scan through esplora, then reads transactions and balances,
    /// diffs and queues events. Stops after the sync limit, when one is set.
    pub async fn sync(&mut self) -> Result<SyncOutcome> {
        match self.sync_limit.clone() {
            Some(limit) => self.sync_until(limit.timer.sleep(limit.ms)).await,
            None => self.sync_until(futures::future::pending()).await,
        }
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
        self.last_scan_started_ms = Some(t0);
        let _first = self.never_synced().then(|| self.progress.begin());
        let Some(fetched) = unless_stopped(self.fetch_update(), stop).await else {
            return Err(self.sync_stopped());
        };
        let update = fetched?;
        self.endpoints.report_success(CHAIN);
        // The update holds them now, and they are most of the memory of an
        // import: a second copy would double it.
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        drop(self.downloads.clear());
        if let Some(update) = update {
            self.progress.at(ScanStep::Saving, 0, None);
            self.wollet.apply_update(update).map_err(|e| svc(format!("lwk sync failed: {}", describe(&e))))?;
            self.flush().await?;
        }
        let changed = self.refresh_views()?;
        let end = self.clock.now_ms();
        self.state = ServiceState { lifecycle: ServiceLifecycle::Connected, failure: None, last_sync_at_ms: Some(end) };
        Ok(SyncOutcome { chain: CHAIN, fetched: self.last_list.len(), changed, duration_ms: end.saturating_sub(t0) })
    }

    /// Reads history and balances from the wollet, as it stands, into the
    /// lists the host reads, and queues the events of what changed. No
    /// network. Returns how many transactions changed.
    fn refresh_views(&mut self) -> Result<usize> {
        let now = self.clock.now_ms();
        let mapped = self.history(now)?;
        let balances = self.balances_raw()?;
        let changed = self.tracker.diff(&mapped, now);
        self.last_list = mapped;
        self.last_balance = map_balance(&balances, now);
        Ok(changed)
    }

    /// Scans before a build, best effort, unless a scan began less than
    /// [`PRESYNC_MAX_AGE_MS`] ago. A scan that failed or was stopped counts
    /// too: with the server down, each build would otherwise wait up to the
    /// sync limit again. A failed or skipped scan builds on the last known
    /// state; a coin spent elsewhere meanwhile is refused at the broadcast.
    async fn presync(&mut self) {
        let now = self.clock.now_ms();
        if self.last_scan_started_ms.is_some_and(|t| now.saturating_sub(t) < PRESYNC_MAX_AGE_MS) {
            return;
        }
        let _ = self.sync().await;
    }

    /// The history of the wollet, newest first, with the confirmations
    /// counted from its tip.
    fn history(&self, now_ms: u64) -> Result<Vec<Transaction>> {
        let history = self.wollet.history().map_err(|e| svc(format!("lwk sync failed: {e}")))?;
        let tip = self.wollet.tip().height();
        let mut mapped: Vec<Transaction> =
            history.views.iter().map(|t| classify::map_tx_with_policy(t, now_ms, tip, self.policy_asset())).collect();
        sort_newest_first(&mut mapped);
        Ok(mapped)
    }

    /// Forgets the connection of a stopped scan, so the next call opens a
    /// new one, and counts the stop as a failure of the endpoint.
    fn sync_stopped(&mut self) -> Error {
        self.client = None;
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let Some(electrum) = self.electrum.take() {
            electrum.close();
        }
        self.endpoints.report_failure(CHAIN);
        Error::Timeout("lwk sync stopped: no answer from the server in time".into())
    }

    /// Re-reads balances from the local wollet, no network.
    pub fn refresh_balance(&mut self) -> Result<&Balance> {
        let balances = self.balances_raw().map_err(|e| svc(format!("lwk refreshBalance failed: {e}")))?;
        self.last_balance = map_balance(&balances, self.clock.now_ms());
        Ok(&self.last_balance)
    }

    /// Applies known per-asset deltas to the cached balance. The next sync
    /// overwrites it.
    pub fn apply_optimistic_balance_delta(&mut self, deltas: &[(String, i64)]) -> &Balance {
        self.last_balance = apply_optimistic_delta(&self.last_balance, deltas, self.clock.now_ms());
        &self.last_balance
    }

    /// Last unused confidential address.
    pub async fn receive_address(&mut self) -> Result<String> {
        let a = self.wollet.address(None).map_err(|e| svc(format!("lwk getReceiveAddress failed: {e}")))?;
        self.flush().await?;
        Ok(a.address().to_string())
    }

    /// Receive address for an asset. L-BTC gets a bare address, any other
    /// asset a `liquidnetwork:` URI with the asset id.
    pub async fn next_receive_address(
        &mut self,
        asset_id: Option<&str>,
        label: Option<&str>,
    ) -> Result<ReceiveAddress> {
        let address = self.receive_address().await?;
        let is_asset = asset_id.is_some_and(|a| a != self.policy_asset());
        let mut r = ReceiveAddress::onchain(
            CHAIN,
            match asset_id {
                Some(a) if is_asset => format!("liquidnetwork:{address}?assetid={a}"),
                _ => address,
            },
        );
        r.asset_id = asset_id.map(str::to_owned);
        r.label = label.map(str::to_owned);
        Ok(r)
    }

    /// Unblinded UTXOs a new operation of any kind may spend: none of a
    /// send, swap or peg-out that may be on the network.
    pub async fn utxos(&self) -> Result<Vec<LiquidUtxo>> {
        let reserved = self.reserved_outpoints().await?;
        let utxos = self.wollet.utxos().map_err(|e| svc(format!("lwk getUtxos failed: {e}")))?;
        Ok(utxos
            .into_iter()
            .filter(|u| !reserved.contains(&u.outpoint))
            .map(|u| LiquidUtxo {
                txid: u.outpoint.txid.to_string(),
                vout: u.outpoint.vout,
                asset_id: u.unblinded.asset.to_string(),
                asset_blinding_factor: u.unblinded.asset_bf.to_string(),
                value_sat: u.unblinded.value,
                value_blinding_factor: u.unblinded.value_bf.to_string(),
            })
            .collect())
    }

    fn address_at(&self, keychain: Keychain, index: u32) -> Result<Address> {
        let r = match keychain {
            Keychain::External => self.wollet.address(Some(index)),
            Keychain::Internal => self.wollet.change(Some(index)),
        };
        r.map(|a| a.address().clone()).map_err(|e| svc(format!("lwk address failed: {e}")))
    }

    /// Script of every wallet output, spent or not, with its derivation.
    fn history_scripts(&self) -> Result<&HashMap<Script, (Keychain, u32)>> {
        let history = self.wollet.history().map_err(|e| svc(format!("lwk history failed: {e}")))?;
        Ok(&history.scripts)
    }

    /// Addresses of `keychain` at `start..start + count`. LWK derives
    /// addresses on demand, so nothing is revealed or stored.
    pub fn derived_addresses(&self, keychain: Keychain, start: u32, count: u32) -> Result<Vec<DerivedAddressInfo>> {
        let used = self.history_scripts()?;
        index_range(start, count)
            .map(|i| {
                let a = self.address_at(keychain, i)?;
                let script = a.script_pubkey();
                Ok(DerivedAddressInfo {
                    keychain,
                    index: i,
                    address: a.to_string(),
                    unconfidential: Some(a.to_unconfidential().to_string()),
                    script_hex: hex(script.as_bytes()),
                    used: used.contains_key(&script),
                })
            })
            .collect()
    }

    /// Unspent unblinded outputs with address, derivation and asset.
    pub fn unspent_outputs(&self) -> Result<Vec<WalletUtxoInfo>> {
        let utxos = self.wollet.utxos().map_err(|e| svc(format!("lwk getUtxos failed: {e}")))?;
        Ok(utxos
            .into_iter()
            .filter(|u| !u.is_spent)
            .map(|u| WalletUtxoInfo {
                txid: u.outpoint.txid.to_string(),
                vout: u.outpoint.vout,
                address: u.address.to_string(),
                unconfidential: Some(u.address.to_unconfidential().to_string()),
                script_hex: hex(u.script_pubkey.as_bytes()),
                keychain: to_keychain(u.ext_int),
                index: u.wildcard_index,
                amount_sat: u.unblinded.value,
                asset_id: Some(u.unblinded.asset.to_string()),
                confirmation_height: u.height,
                // NOTE(core): LWK keeps block times per transaction, not per output.
                confirmation_time_s: None,
            })
            .collect())
    }

    /// Derivation of `address` if the wallet owns it, change included: an
    /// address of its history, at any index, or one it has not used yet, up
    /// to `scan_limit` past the last used of each chain.
    ///
    /// A confidential input must match the derived confidential address; an
    /// unconfidential input matches by script. Fails for an unparseable
    /// address or one of another network.
    pub fn is_mine(&self, address: &str, scan_limit: u32) -> Result<Option<AddressOwnership>> {
        let parsed =
            Address::from_str(address.trim()).map_err(|e| Error::invalid(format!("invalid liquid address: {e}")))?;
        if parsed.params != self.wollet.network().address_params() {
            return Err(Error::invalid("liquid address of another network"));
        }
        let script = parsed.script_pubkey();
        let is_at = |keychain, index| -> Result<bool> {
            let a = self.address_at(keychain, index)?;
            let blinding_ok = parsed.blinding_pubkey.is_none() || parsed.blinding_pubkey == a.blinding_pubkey;
            Ok(a.script_pubkey() == script && blinding_ok)
        };
        // LWK knows the index of every output of the history, so a paid
        // address needs no scan.
        if let Some(&(keychain, index)) = self.history_scripts()?.get(&script) {
            return Ok(is_at(keychain, index)?.then_some(AddressOwnership { keychain, index }));
        }
        for keychain in [Keychain::External, Keychain::Internal] {
            for index in index_range(0, self.last_unused(keychain)?.saturating_add(scan_limit)) {
                if is_at(keychain, index)? {
                    return Ok(Some(AddressOwnership { keychain, index }));
                }
            }
        }
        Ok(None)
    }

    /// Index of the address of `keychain` after the last used one.
    fn last_unused(&self, keychain: Keychain) -> Result<u32> {
        let r = match keychain {
            Keychain::External => self.wollet.address(None),
            Keychain::Internal => self.wollet.change(None),
        };
        r.map(|a| a.index()).map_err(|e| svc(format!("lwk address failed: {e}")))
    }

    /// LWK's last unused external address, with a history check. Reveals
    /// nothing.
    pub async fn next_unused_address(&mut self) -> Result<NextUnusedAddress> {
        let r = self.wollet.address(None).map_err(|e| svc(format!("lwk addressLastUnused failed: {e}")))?;
        let used = self.history_scripts()?.contains_key(&r.address().script_pubkey());
        self.flush().await?;
        Ok(NextUnusedAddress { index: r.index(), address: r.address().to_string(), used })
    }

    fn pset_fee(&self, pset: &PartiallySignedTransaction) -> std::result::Result<u64, lwk_wollet::Error> {
        let details = self.wollet.get_details(pset)?;
        Ok(details.fees_in(&self.wollet.policy_asset()))
    }

    /// Builds an unsigned L-BTC send. A drain sends the whole L-BTC balance
    /// minus the fee. Scans first when the last scan is old (see
    /// [`Self::presync`]).
    ///
    /// A fee rate outside [`liquid_fee_rate`]'s bounds fails with
    /// [`Error::InvalidFeeRate`] before the scan.
    pub async fn build_lbtc_send(
        &mut self,
        destination: &str,
        amount_sat: u64,
        fee_rate_sat_per_vb: Option<f64>,
        drain: bool,
    ) -> Result<LiquidSendDraft> {
        if !drain && amount_sat == 0 {
            return Err(svc("amount must be positive"));
        }
        if destination.trim().is_empty() {
            return Err(svc("destination is empty"));
        }
        let fee_rate = liquid_fee_rate::from_sat_per_vb(fee_rate_sat_per_vb)?;
        self.presync().await;
        let spendable = self.spendable_outpoints().await?;
        let built = (|| -> std::result::Result<(BuiltTx, Address, u64), String> {
            let address = Address::from_str(destination).map_err(|e| e.to_string())?;
            let builder = match spendable {
                Some(utxos) => self.wollet.tx_builder().set_wallet_utxos(utxos),
                None => self.wollet.tx_builder(),
            };
            let builder = if drain {
                builder.drain_lbtc_wallet().drain_lbtc_to(&address).map_err(|e| describe(&e))?
            } else {
                builder.add_lbtc_recipient(&address, amount_sat).map_err(|e| describe(&e))?
            };
            let built =
                builder.enable_ct_discount().fee_rate(Some(fee_rate as f32)).build().map_err(|e| describe(&e))?;
            let fee = self.pset_fee(built.pset()).map_err(|e| describe(&e))?;
            Ok((built, address, fee))
        })();
        let (built, address, fee) = built.map_err(|e| svc(format!("lwk buildLbtcSend failed: {e}")))?;
        self.remember_receiver(&built, &address);
        let pset = built.pset().to_string();
        let amount = if drain {
            let balance = self.asset_balance(self.policy_asset()).map_err(|_| svc(DRAIN_AMOUNT_ERROR))?;
            match balance.checked_sub(fee) {
                Some(v) if v > 0 => v,
                _ => return Err(svc(DRAIN_AMOUNT_ERROR)),
            }
        } else {
            amount_sat
        };
        self.flush().await?;
        Ok(LiquidSendDraft {
            pset,
            destination: destination.to_owned(),
            amount_sat: amount,
            fee_sat: fee,
            fee_rate_sat_per_kvb: fee_rate,
            drain,
        })
    }

    /// Builds (does not sign) the PSET for a request.
    ///
    /// L-BTC (or no asset): [`Self::build_lbtc_send`]; `drain` drains.
    /// Other assets: the amount is in the asset's base units, `drain` sends
    /// the whole asset balance, and the fee is paid in L-BTC.
    ///
    /// `subtract_fee_from_amount` fails with [`Error::InvalidInput`] before
    /// anything is built: LWK cannot take the fee out of one recipient's
    /// amount, and building it as a drain sent the whole L-BTC balance
    /// instead of the amount asked. A fee rate outside
    /// [`liquid_fee_rate`]'s bounds fails with [`Error::InvalidFeeRate`],
    /// also before anything is built or synced.
    pub async fn build_send(&mut self, request: &SendRequest) -> Result<BuiltLiquidSend> {
        if request.chain != CHAIN {
            return Err(svc(format!("liquid service only handles Liquid sends (got: {})", request.chain.as_str())));
        }
        if request.subtract_fee_from_amount {
            return Err(Error::invalid("subtract_fee_from_amount is not supported; drain sends the whole balance"));
        }
        let destination = request.destination.trim().to_owned();
        if destination.is_empty() {
            return Err(svc("destination is empty"));
        }
        let policy = self.policy_asset();
        let asset_id = match &request.asset_id {
            Some(a) if a != policy => a.clone(),
            _ => {
                let d = self
                    .build_lbtc_send(
                        &destination,
                        request.amount_sat,
                        request.fee_rate_override_sat_per_vbyte,
                        request.drain,
                    )
                    .await?;
                // Preserve the actual network policy asset in outgoing records.
                return Ok(BuiltLiquidSend {
                    pset: d.pset,
                    amount_sat: d.amount_sat,
                    fee_sat: d.fee_sat,
                    fee_rate_sat_per_kvb: d.fee_rate_sat_per_kvb,
                    asset_id: policy.to_owned(),
                });
            }
        };
        let fee_rate = liquid_fee_rate::from_sat_per_vb(request.fee_rate_override_sat_per_vbyte)?;
        self.presync().await;
        let amount = if request.drain {
            let balance = self.asset_balance(&asset_id).map_err(|e| svc(format!("lwk buildAssetTx failed: {e}")))?;
            if balance == 0 {
                return Err(svc("asset balance is zero"));
            }
            balance
        } else {
            request.amount_sat
        };
        if amount == 0 {
            return Err(svc("amount must be positive"));
        }
        let spendable = self.spendable_outpoints().await?;
        let built = (|| -> std::result::Result<(BuiltTx, Address, u64), Error> {
            let address = Address::from_str(&destination).map_err(svc)?;
            let asset = AssetId::from_str(&asset_id).map_err(|_| svc("Invalid asset"))?;
            let builder = match spendable {
                Some(utxos) => self.wollet.tx_builder().set_wallet_utxos(utxos),
                None => self.wollet.tx_builder(),
            };
            let built = builder
                .add_recipient(&address, amount, asset)
                .map_err(|e| send_build_error(e, policy))?
                .enable_ct_discount()
                .fee_rate(Some(fee_rate as f32))
                .build()
                .map_err(|e| send_build_error(e, policy))?;
            let fee = self.pset_fee(built.pset()).map_err(svc)?;
            Ok((built, address, fee))
        })();
        let (built, address, fee) = built?;
        self.remember_receiver(&built, &address);
        let pset = built.pset().to_string();
        self.flush().await?;
        Ok(BuiltLiquidSend { pset, amount_sat: amount, fee_sat: fee, fee_rate_sat_per_kvb: fee_rate, asset_id })
    }

    /// Fee quote for a request.
    pub async fn estimate_fee(&mut self, request: &SendRequest) -> Result<FeeEstimate> {
        let b = self.build_send(request).await?;
        Ok(FeeEstimate {
            chain: CHAIN,
            priority: request.fee_priority,
            absolute_fee_sat: b.fee_sat,
            fee_rate_sat_per_vbyte: Some(liquid_fee_rate::to_sat_per_vb(b.fee_rate_sat_per_kvb)),
            estimated_blocks: None,
        })
    }

    /// Signs the wallet inputs and finalizes. Returns the finalized PSET
    /// (base64).
    ///
    /// NOTE: the signer network flag only changes the xprv prefix. The
    /// signatures do not depend on it.
    pub fn sign_pset(&self, pset: &str, mnemonic: &str) -> Result<String> {
        if pset.trim().is_empty() {
            return Err(svc("pset is empty"));
        }
        if mnemonic.trim().is_empty() {
            return Err(svc("mnemonic is empty"));
        }
        let signer = liquid_signer(mnemonic, self.network).map_err(|e| svc(format!("lwk signTx failed: {e}")))?;
        let mut p =
            PartiallySignedTransaction::from_str(pset.trim()).map_err(|e| svc(format!("lwk signTx failed: {e}")))?;
        let _ = signer.sign(&mut p);
        let tx = self.wollet.finalize(&mut p).map_err(|e| svc(format!("lwk signTx failed: {}", describe(&e))))?;
        Ok(PartiallySignedTransaction::from_tx(tx).to_string())
    }

    /// Signs `pset` and writes it to the operation journal as `spend`, in
    /// the `signed` state, before anything goes out.
    ///
    /// The coins it spends stay reserved from here on: hand the result to
    /// [`Self::submit_journaled`], or to [`Self::abandon_journaled`] if it
    /// will never be broadcast. A signing failure is journaled as failed
    /// before submit and reserves nothing.
    pub async fn sign_journaled(
        &mut self,
        pset: &str,
        mnemonic: &str,
        spend: LiquidSpend<'_>,
        summary: OperationSummary,
    ) -> Result<SignedLiquidSend> {
        if mnemonic.is_empty() {
            return Err(svc("mnemonic not available"));
        }
        self.journal_signed(spend, summary, |w| {
            w.sign_pset(pset, mnemonic).and_then(|signed| {
                PartiallySignedTransaction::from_str(signed.trim())
                    .map_err(|e| e.to_string())
                    .and_then(|p| p.extract_tx().map_err(|e| e.to_string()))
                    .map_err(|e| svc(format!("lwk broadcastSignedPset failed: {e}")))
            })
        })
        .await
    }

    /// Journals `spend` in the `signed` state with the transaction `sign`
    /// returns, before anything goes out. A failure of `sign` is journaled
    /// as failed before submit and reserves nothing.
    async fn journal_signed(
        &mut self,
        spend: LiquidSpend<'_>,
        summary: OperationSummary,
        sign: impl FnOnce(&Self) -> Result<lwk_wollet::elements::Transaction>,
    ) -> Result<SignedLiquidSend> {
        let amount_sat = summary.amount_sat;
        let fee_sat = summary.fee_sat;
        let op = match spend {
            LiquidSpend::Send(purpose) => self.ops().begin_liquid_send(purpose, summary).await?,
            LiquidSpend::PegOut { order_id } => {
                let op = self.ops().begin(OperationKind::PegOut, summary).await?;
                self.ops().attach(&op.local_id, None, Some(order_id.to_owned())).await?
            }
        };
        let signed = sign(self);
        let tx = match signed {
            Ok(tx) => tx,
            Err(e) => {
                let _ = self.ops().record_failed_before_submit(&op.local_id, &e.to_string()).await;
                return Err(e);
            }
        };
        let txid = tx.txid().to_string();
        let inputs = tx.input.iter().map(|i| outpoint_text(&i.previous_output)).collect();
        let raw = lwk_wollet::elements::encode::serialize_hex(&tx);
        if let Some(receiver) = self.receivers.of(&tx.txid()).cloned() {
            // Without it only the explorer link that shows the amount is lost.
            let _ = self.ops().record_receiver(&op.local_id, receiver).await;
        }
        // Written before any network call: a kill from here on leaves a
        // record the next start reads as unknown.
        self.ops().record_signed(&op.local_id, &txid, inputs, raw).await?;
        Ok(SignedLiquidSend { op_id: op.local_id, txid, amount_sat, fee_sat, tx })
    }

    /// Signs and journals the peg-out funding of order `order_id`: the
    /// quoted transaction itself, never built again.
    ///
    /// Refused with [`Error::DraftStale`], before anything is signed or
    /// journaled, when it spends a coin the wallet can no longer spend: a
    /// send, swap or Pix withdrawal may have taken it since the quote.
    pub async fn sign_peg_funding(
        &mut self,
        draft: &LiquidSendDraft,
        mnemonic: &str,
        order_id: &str,
    ) -> Result<SignedLiquidSend> {
        let pset = PartiallySignedTransaction::from_str(&draft.pset).map_err(svc)?;
        self.check_coins_available(&pset).await?;
        let summary = OperationSummary {
            destination: draft.destination.clone(),
            asset_id: Some(self.policy_asset().to_owned()),
            amount_sat: draft.amount_sat,
            fee_sat: draft.fee_sat,
        };
        self.sign_journaled(&draft.pset, mnemonic, LiquidSpend::PegOut { order_id }, summary).await
    }

    /// Refuses with [`Error::DraftStale`] a transaction that spends a coin
    /// the wallet can no longer spend: spent by another transaction, or
    /// reserved by an operation that may be on the network.
    async fn check_coins_available(&self, pset: &PartiallySignedTransaction) -> Result<()> {
        self.check_spendable(pset_inputs(pset)).await
    }

    /// [`Self::check_coins_available`] for the wallet's `coins`.
    async fn check_spendable(&self, coins: impl IntoIterator<Item = OutPoint>) -> Result<()> {
        let reserved = self.reserved_outpoints().await?;
        let unspent: HashSet<OutPoint> = self
            .wollet
            .utxos()
            .map_err(|e| svc(format!("lwk utxos failed: {}", describe(&e))))?
            .into_iter()
            .map(|u| u.outpoint)
            .collect();
        for coin in coins {
            if reserved.contains(&coin) || !unspent.contains(&coin) {
                return Err(stale(format!("coin {} is no longer available", outpoint_text(&coin))));
            }
        }
        Ok(())
    }

    /// Broadcasts a send signed by [`Self::sign_journaled`]:
    ///
    /// - an accepted broadcast is applied to the wallet at once, so the
    ///   next build cannot spend the same coins, and the history and
    ///   balance show it at once, without a scan: the money already left,
    ///   and the host's next sync confirms it;
    /// - an explicit refusal is journaled as rejected;
    /// - a broadcast that may have reached the network is journaled as
    ///   unknown, keeps its inputs reserved and fails with
    ///   [`Error::SubmissionUnknown`], never with a plain error.
    pub async fn submit_journaled(&mut self, signed: SignedLiquidSend) -> Result<String> {
        let SignedLiquidSend { op_id, txid, tx, .. } = signed;
        self.ops().record_submitting(&op_id).await?;
        match self.broadcast_classified(tx.clone()).await {
            Ok(_) => {}
            Err(BroadcastFailure::Rejected(message)) => {
                let _ = self.ops().record_rejected(&op_id, &message).await;
                return Err(svc(format!("lwk broadcastSignedPset failed: broadcast rejected: {message}")));
            }
            Err(BroadcastFailure::Unknown(message)) => {
                let _ = self.ops().record_unknown(&op_id, &message).await;
                return Err(Error::SubmissionUnknown { chain: CHAIN, message });
            }
        }
        self.endpoints.report_success(CHAIN);
        // Best effort: the money already left, and the journal keeps the
        // inputs reserved meanwhile.
        let _ = self.wollet.apply_transaction(tx);
        let _ = self.flush().await;
        let _ = self.ops().record_submitted(&op_id).await;
        let _ = self.refresh_views();
        Ok(txid)
    }

    /// Drops a send signed by [`Self::sign_journaled`] that will never be
    /// broadcast: the journal records it as failed before submit, and its
    /// coins are free again.
    pub async fn abandon_journaled(&self, signed: SignedLiquidSend, reason: &str) -> Result<()> {
        self.ops().record_failed_before_submit(&signed.op_id, reason).await.map(|_| ())
    }

    /// Builds, signs and broadcasts a send. The caller passes the mnemonic
    /// per call; the wallet never stores it.
    pub async fn send_onchain(&mut self, request: &SendRequest, mnemonic: &str) -> Result<BroadcastResult> {
        self.send_with_bound(request, mnemonic, None, None, || Ok(())).await
    }

    pub async fn send_onchain_bounded(
        &mut self,
        request: &SendRequest,
        mnemonic: &str,
        max_fee_sat: u64,
    ) -> Result<BroadcastResult> {
        self.send_onchain_authorized(request, mnemonic, max_fee_sat, || Ok(())).await
    }

    /// Checks host authorization after preparation, immediately before signing.
    pub async fn send_onchain_authorized(
        &mut self,
        request: &SendRequest,
        mnemonic: &str,
        max_fee_sat: u64,
        authorize: impl FnOnce() -> Result<()> + Send,
    ) -> Result<BroadcastResult> {
        self.send_with_bound(request, mnemonic, Some(max_fee_sat), None, authorize).await
    }

    /// Desktop Max reviews bind both the resolved recipient amount and fee.
    pub async fn send_onchain_authorized_exact(
        &mut self,
        request: &SendRequest,
        mnemonic: &str,
        max_fee_sat: u64,
        expected_amount: u64,
        authorize: impl FnOnce() -> Result<()> + Send,
    ) -> Result<BroadcastResult> {
        self.send_with_bound(request, mnemonic, Some(max_fee_sat), Some(expected_amount), authorize).await
    }

    async fn send_with_bound(
        &mut self,
        request: &SendRequest,
        mnemonic: &str,
        max_fee_sat: Option<u64>,
        expected_amount: Option<u64>,
        authorize: impl FnOnce() -> Result<()> + Send,
    ) -> Result<BroadcastResult> {
        let send = self.build_send(request).await?;
        if let Some(expected_sat) = expected_amount {
            if send.amount_sat != expected_sat {
                return Err(Error::AmountChanged { expected_sat, actual_sat: send.amount_sat });
            }
        }
        if let Some(max_sat) = max_fee_sat {
            if send.fee_sat > max_sat {
                return Err(Error::FeeLimitExceeded { actual_sat: send.fee_sat, max_sat });
            }
        }
        if mnemonic.is_empty() {
            return Err(svc("mnemonic not available"));
        }
        authorize()?;
        let summary = OperationSummary {
            destination: request.destination.clone(),
            asset_id: Some(send.asset_id.clone()),
            amount_sat: send.amount_sat,
            fee_sat: send.fee_sat,
        };
        let signed =
            self.sign_journaled(&send.pset, mnemonic, LiquidSpend::Send(SendPurpose::Payment), summary).await?;
        let txid = self.submit_journaled(signed).await?;
        Ok(self.record_outgoing(txid, request, &send.asset_id, send.amount_sat, send.fee_sat))
    }

    /// Builds `request` for review and keeps the unsigned PSET. The draft
    /// shows what that PSET pays, and [`Self::send_draft`] signs it as it
    /// is: a drain sends what the coins held at review, and a deposit that
    /// arrives later stays in the wallet.
    pub async fn prepare_draft(&mut self, request: &SendRequest) -> Result<SendDraft> {
        let built = self.build_send(request).await?;
        let pset = PartiallySignedTransaction::from_str(&built.pset).map_err(svc)?;
        let address = Address::from_str(request.destination.trim()).map_err(svc)?;
        let amount_sat = paid_to(&pset, &address, &built.asset_id)?;
        let inputs = pset_inputs(&pset).iter().map(outpoint_text).collect();
        let mut reviewed = request.clone();
        reviewed.amount_sat = amount_sat;
        let draft = LiquidDraft {
            pset: built.pset,
            request: reviewed,
            address,
            asset_id: built.asset_id.clone(),
            amount_sat,
            fee_sat: built.fee_sat,
            payjoin: None,
        };
        let (draft_id, expires_at_ms) = self.drafts.insert(self.clock.now_ms(), draft);
        Ok(SendDraft {
            draft_id,
            chain: CHAIN,
            destination: request.destination.clone(),
            asset_id: Some(built.asset_id),
            amount_sat,
            fee_sat: built.fee_sat,
            drain: request.drain,
            inputs,
            expires_at_ms,
            fee_asset_id: None,
            asset_fee_sat: None,
        })
    }

    /// Signs, journals and broadcasts the draft `draft_id` as it was
    /// reviewed, as a send that pays for `purpose`. The caller passes the
    /// mnemonic per call.
    ///
    /// Refused with [`Error::DraftStale`], before anything is signed or
    /// journaled, when the draft is unknown (another wallet, an earlier
    /// run), expired, or spends a coin the wallet can no longer spend:
    /// spent by another transaction, or reserved by a send, swap or peg-out
    /// that may be on the network. A draft is taken once, whatever the
    /// outcome. The broadcast answers as [`Self::submit_journaled`] says.
    pub async fn send_draft(
        &mut self,
        draft_id: &str,
        mnemonic: &str,
        purpose: SendPurpose,
    ) -> Result<BroadcastResult> {
        let draft = self.drafts.take(draft_id, self.clock.now_ms())?;
        if draft.payjoin.is_some() {
            // Without SideSwap's signature its coin would stay unsigned.
            return Err(Error::InvalidState("a PayJoin draft confirms through SideSwap".into()));
        }
        let pset = PartiallySignedTransaction::from_str(&draft.pset).map_err(svc)?;
        self.check_coins_available(&pset).await?;
        // The PSET signed below is the reviewed one; nothing rebuilds it.
        let fee = self.pset_fee(&pset).map_err(|e| svc(describe(&e)))?;
        if fee > draft.fee_sat {
            return Err(Error::FeeLimitExceeded { actual_sat: fee, max_sat: draft.fee_sat });
        }
        let paid = paid_to(&pset, &draft.address, &draft.asset_id)?;
        if paid != draft.amount_sat {
            return Err(Error::AmountChanged { expected_sat: draft.amount_sat, actual_sat: paid });
        }
        let summary = OperationSummary {
            destination: draft.request.destination.clone(),
            asset_id: Some(draft.asset_id.clone()),
            amount_sat: draft.amount_sat,
            fee_sat: draft.fee_sat,
        };
        let signed = self.sign_journaled(&draft.pset, mnemonic, LiquidSpend::Send(purpose), summary).await?;
        let txid = self.submit_journaled(signed).await?;
        Ok(self.record_outgoing(txid, &draft.request, &draft.asset_id, draft.amount_sat, draft.fee_sat))
    }

    /// Adds a send that went out to the history, before the next sync.
    fn record_outgoing(
        &mut self,
        txid: String,
        request: &SendRequest,
        asset_id: &str,
        amount_sat: u64,
        fee_sat: u64,
    ) -> BroadcastResult {
        let now = self.clock.now_ms();
        let mut tx = Transaction::new(
            txid.clone(),
            CHAIN,
            TransactionDirection::Outgoing,
            TransactionStatus::Pending,
            amount_sat as i64,
            fee_sat as i64,
            now,
        );
        tx.asset_id = Some(asset_id.to_owned());
        tx.address = Some(request.destination.clone());
        tx.label = request.label.clone();
        tx.source = Some(TransactionSource::Lwk);
        if self.tracker.register(&tx, now) {
            self.last_list.insert(0, tx.clone());
        }
        BroadcastResult { chain: CHAIN, tx_id: txid, transaction: tx, fee_paid_sat: Some(fee_sat) }
    }

    fn wallet_txout(&self, outpoint: &OutPoint) -> Option<lwk_wollet::elements::TxOut> {
        let details = self.wollet.transaction(&outpoint.txid).ok()??;
        details.tx()?.output.get(outpoint.vout as usize).cloned()
    }

    /// Looks up a wallet transaction id, for callers holding hex strings.
    pub fn has_transaction(&self, txid: &str) -> bool {
        Txid::from_str(txid).ok().and_then(|t| self.wollet.transaction(&t).ok().flatten()).is_some()
    }
}

/// What [`LiquidWallet::sign_journaled`] journals a transaction as.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LiquidSpend<'a> {
    /// A send, and what it pays for.
    Send(SendPurpose),
    /// The deposit of peg-out order `order_id`.
    PegOut { order_id: &'a str },
}

/// A transaction signed and journaled by [`LiquidWallet::sign_journaled`],
/// not broadcast yet.
#[derive(Debug, Clone)]
pub struct SignedLiquidSend {
    /// The journal record.
    pub op_id: String,
    pub txid: String,
    /// What the summary says reaches the destination.
    pub amount_sat: u64,
    pub fee_sat: u64,
    tx: lwk_wollet::elements::Transaction,
}

/// `txid:vout`, as the journal and the Esplora API write an outpoint. The
/// elements `Display` adds an `[elements]` prefix.
fn outpoint_text(o: &OutPoint) -> String {
    format!("{}:{}", o.txid, o.vout)
}

/// The outpoint of `txid:vout`.
fn parse_outpoint(text: &str) -> Option<OutPoint> {
    let (txid, vout) = text.rsplit_once(':')?;
    Some(OutPoint::new(Txid::from_str(txid).ok()?, vout.parse().ok()?))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::domain::LBTC_ASSET_ID;
    use crate::testing::{block_on, FixedClock, MemoryKv};

    const ABANDON: &str =
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

    fn connect(kv: MemoryKv) -> LiquidWallet<MemoryKv, FixedClock> {
        let creds = WalletCredentials { mnemonic: ABANDON.into(), network: AppNetwork::Mainnet };
        block_on(LiquidWallet::connect(
            &creds,
            kv,
            FixedClock::new(1_000),
            EndpointResolver::with_defaults(AppNetwork::Mainnet),
        ))
        .unwrap()
    }

    #[test]
    fn issued_asset_fee_shortfall_is_structured() {
        let policy = liquid_policy_asset(AppNetwork::Testnet);
        let error = lwk_wollet::Error::InsufficientFunds { missing_sats: 123, asset_id: policy.parse().unwrap() };
        assert!(matches!(send_build_error(error, policy), Error::InsufficientFeeAsset { missing_sat: 123 }));
    }

    /// A testnet wallet over `kv` holding one confidential L-BTC output of
    /// 100 000 sats, applied offline. `endpoints` empty: every sync and
    /// broadcast fails locally, without network IO.
    fn funded_testnet(kv: MemoryKv, endpoints: EndpointResolver) -> LiquidWallet<MemoryKv, FixedClock> {
        funded_testnet_coins(kv, endpoints, 1)
    }

    /// [`funded_testnet`] with `coins` outputs of 100 000 sats each.
    fn funded_testnet_coins(
        kv: MemoryKv,
        endpoints: EndpointResolver,
        coins: u32,
    ) -> LiquidWallet<MemoryKv, FixedClock> {
        let mut w = empty_testnet(kv, endpoints);
        deposit(&mut w, coins);
        w
    }

    /// A testnet wallet over `kv` that never synced.
    fn empty_testnet(kv: MemoryKv, endpoints: EndpointResolver) -> LiquidWallet<MemoryKv, FixedClock> {
        let creds = WalletCredentials { mnemonic: ABANDON.into(), network: AppNetwork::Testnet };
        block_on(LiquidWallet::connect(&creds, kv, FixedClock::new(1000), endpoints)).unwrap()
    }

    /// A transaction with `coins` confidential outputs of 100 000 L-BTC sats
    /// to `to`, and what each output hides.
    fn payment(
        w: &LiquidWallet<MemoryKv, FixedClock>,
        to: &Address,
        coins: u32,
    ) -> (lwk_wollet::elements::Transaction, Vec<lwk_wollet::elements::TxOutSecrets>) {
        use lwk_wollet::elements::{
            self,
            confidential::{AssetBlindingFactor, ValueBlindingFactor},
        };
        let asset = AssetId::from_str(w.policy_asset()).unwrap();
        let input_secrets =
            elements::TxOutSecrets::new(asset, AssetBlindingFactor::zero(), 100_000, ValueBlindingFactor::zero());
        let mut outputs = Vec::new();
        let mut secrets = Vec::new();
        for _ in 0..coins {
            let (output, abf, vbf, _) = elements::TxOut::new_not_last_confidential(
                &mut elements::secp256k1_zkp::rand::thread_rng(),
                &elements::secp256k1_zkp::Secp256k1::new(),
                100_000,
                to.clone(),
                asset,
                &[input_secrets],
            )
            .unwrap();
            outputs.push(output);
            secrets.push(elements::TxOutSecrets::new(asset, abf, 100_000, vbf));
        }
        let tx = elements::Transaction {
            version: 2,
            lock_time: elements::LockTime::ZERO,
            input: vec![elements::TxIn::default()],
            output: outputs,
        };
        (tx, secrets)
    }

    /// Applies, offline, a confirmed transaction that pays `coins` outputs
    /// of 100 000 L-BTC sats to the first address. Returns the new coins.
    fn deposit(w: &mut LiquidWallet<MemoryKv, FixedClock>, coins: u32) -> Vec<OutPoint> {
        let to = w.wollet.address(Some(0)).unwrap().address().clone();
        deposit_to(w, (Chain::External, 0, &to), coins)
    }

    /// [`deposit`] to the wallet address `to`, given with its derivation.
    fn deposit_to(
        w: &mut LiquidWallet<MemoryKv, FixedClock>,
        (chain, index, to): (Chain, u32, &Address),
        coins: u32,
    ) -> Vec<OutPoint> {
        use lwk_wollet::{
            clients::LastUnused,
            elements::{self, hashes::Hash},
            DownloadTxResult, Update,
        };
        let (tx, secrets) = payment(w, to, coins);
        let txid = tx.txid();
        let mut last_unused = LastUnused::default();
        last_unused[chain] = index + 1;
        w.wollet
            .apply_update(Update {
                version: 2,
                wollet_status: w.wollet.status(),
                new_txs: DownloadTxResult {
                    txs: vec![(txid, tx)],
                    unblinds: secrets
                        .into_iter()
                        .enumerate()
                        .map(|(vout, s)| (OutPoint { txid, vout: vout as u32 }, s))
                        .collect(),
                },
                txid_height_new: vec![(txid, Some(1))],
                txid_height_delete: vec![],
                timestamps: vec![(1, 1000)],
                scripts_with_blinding_pubkey: vec![(chain, index.into(), to.script_pubkey(), to.blinding_pubkey)],
                tip: elements::BlockHeader {
                    version: 0,
                    prev_blockhash: elements::BlockHash::all_zeros(),
                    merkle_root: elements::TxMerkleNode::all_zeros(),
                    time: 1000,
                    height: 1,
                    ext: Default::default(),
                },
                unspent: vec![],
                last_unused,
            })
            .unwrap();
        (0..coins).map(|vout| OutPoint { txid, vout }).collect()
    }

    /// Applies, offline, a scan that finds only a new tip at `height`.
    fn new_tip(w: &mut LiquidWallet<MemoryKv, FixedClock>, height: u32) {
        scan_found(w, height, |_| {});
    }

    /// [`new_tip`], and what `more` adds to what the scan found.
    fn scan_found(w: &mut LiquidWallet<MemoryKv, FixedClock>, height: u32, more: impl FnOnce(&mut lwk_wollet::Update)) {
        use lwk_wollet::elements::{self, hashes::Hash};
        use lwk_wollet::{DownloadTxResult, Update};
        let mut update = Update {
            version: 2,
            wollet_status: w.wollet.status(),
            new_txs: DownloadTxResult { txs: vec![], unblinds: vec![] },
            txid_height_new: vec![],
            txid_height_delete: vec![],
            timestamps: vec![(height, 1000 + height)],
            scripts_with_blinding_pubkey: vec![],
            tip: elements::BlockHeader {
                version: 0,
                prev_blockhash: elements::BlockHash::all_zeros(),
                merkle_root: elements::TxMerkleNode::all_zeros(),
                time: 1000 + height,
                height,
                ext: Default::default(),
            },
            unspent: vec![],
            last_unused: Default::default(),
        };
        more(&mut update);
        w.wollet.apply_update(update).unwrap();
    }

    /// The keys of the transactions LWK stored so far. It encrypts them, and
    /// numbers its updates.
    fn stored(w: &LiquidWallet<MemoryKv, FixedClock>) -> Vec<String> {
        block_on(w.flush()).unwrap();
        let mut keys = block_on(w.kv.list_keys(STORE_PREFIX)).unwrap();
        keys.retain(|k| !k[STORE_PREFIX.len()..].bytes().all(|b| b.is_ascii_digit()));
        keys
    }

    /// Takes the transactions of `keys` out of the store: whoever opens one
    /// of them again fails.
    fn lose(w: &LiquidWallet<MemoryKv, FixedClock>, keys: &[String]) {
        use lwk_common::Store as _;
        for key in keys {
            w.journal.remove(&key[STORE_PREFIX.len()..]).unwrap();
        }
        assert!(w.wollet.transactions().is_err());
    }

    #[test]
    fn the_history_counts_confirmations_from_the_tip() {
        let mut w = funded_testnet(MemoryKv::new(), EndpointResolver::new(Default::default(), 1));
        // The deposit is in the tip block.
        assert_eq!(w.history(5).unwrap()[0].confirmations, 1);
        new_tip(&mut w, 2);
        assert_eq!(w.history(5).unwrap()[0].confirmations, 2);
        new_tip(&mut w, 40);
        assert_eq!(w.history(5).unwrap()[0].confirmations, classify::SETTLED_CONFIRMATIONS);
    }

    #[test]
    fn the_history_is_read_once_while_only_the_tip_moves() {
        let mut w = funded_testnet(MemoryKv::new(), EndpointResolver::new(Default::default(), 1));
        w.refresh_views().unwrap();
        lose(&w, &stored(&w));

        new_tip(&mut w, 2);

        w.refresh_views().unwrap();
        assert_eq!(w.list_transactions()[0].confirmations, 2);
        assert_eq!(w.activity_views().unwrap().0.len(), 1);
        let listed = w.derived_addresses(Keychain::External, 0, 2).unwrap();
        assert_eq!(listed.iter().map(|a| a.used).collect::<Vec<_>>(), [true, false]);
        assert!(w.is_mine(&listed[0].address, 0).unwrap().is_some());
        assert!(!block_on(w.next_unused_address()).unwrap().used);
    }

    #[test]
    fn a_change_in_the_history_shows_at_once() {
        let mut w = funded_testnet(MemoryKv::new(), EndpointResolver::new(Default::default(), 1));
        let first = w.history(5).unwrap()[0].clone();
        assert_eq!(first.timestamp_ms, 1_000_000);

        // Another transaction, to an address of its own.
        let to = w.wollet.address(Some(1)).unwrap().address().clone();
        assert!(!w.derived_addresses(Keychain::External, 1, 1).unwrap()[0].used);
        let second = deposit_to(&mut w, (Chain::External, 1, &to), 1)[0].txid;
        assert_eq!(w.history(5).unwrap().len(), 2);
        assert!(w.derived_addresses(Keychain::External, 1, 1).unwrap()[0].used);

        // The first goes to another block, whose time comes later.
        let id = first.id.parse().unwrap();
        let listed = |w: &LiquidWallet<_, _>, now| w.history(now).unwrap().into_iter().find(|t| t.id == first.id);
        scan_found(&mut w, 4, |u| {
            u.txid_height_new = vec![(id, Some(3))];
        });
        let moved = listed(&w, 77).unwrap();
        assert_eq!((moved.confirmations, moved.timestamp_ms), (2, 77));
        scan_found(&mut w, 5, |u| u.timestamps.push((3, 2_000)));
        assert_eq!(listed(&w, 77).unwrap().timestamp_ms, 2_000_000);

        // The second leaves the chain.
        scan_found(&mut w, 6, |u| u.txid_height_delete = vec![second]);
        assert_eq!(w.history(5).unwrap().iter().map(|t| &t.id).collect::<Vec<_>>(), [&first.id]);
        assert!(!w.derived_addresses(Keychain::External, 1, 1).unwrap()[0].used);
    }

    #[test]
    fn a_transaction_is_opened_without_the_others() {
        let mut w = funded_testnet(MemoryKv::new(), EndpointResolver::new(Default::default(), 1));
        let before = stored(&w);
        let coin = deposit(&mut w, 1)[0];
        lose(&w, &before);

        assert!(w.wallet_txout(&coin).unwrap().witness.rangeproof.is_some());
        assert!(w.has_transaction(&coin.txid.to_string()));
        assert!(block_on(w.unblinding(&coin.txid.to_string())).unwrap().is_some());
    }

    /// Sends from a funded wallet through the real Electrum client against a
    /// fake server.
    #[cfg(feature = "electrum")]
    mod journaled_sends {
        use std::future::Future;
        use std::task::Context;
        use std::time::{Duration, Instant};

        use futures::FutureExt;

        use super::*;
        use crate::store::operations::{At, OperationJournal, OperationState, SpendKind};
        use crate::testing::net::{Broadcast, FakeElectrum, HeldCall};
        use crate::testing::{ManualTimer, ThreadSpawner};
        use crate::wallet::progress::ScanPoint;

        struct Setup {
            w: LiquidWallet<MemoryKv, FixedClock>,
            kv: MemoryKv,
            electrum: FakeElectrum,
        }

        fn setup() -> Setup {
            setup_coins(1)
        }

        fn setup_coins(coins: u32) -> Setup {
            let kv = MemoryKv::new();
            let electrum = FakeElectrum::liquid();
            let mut w = funded_testnet_coins(kv.clone(), EndpointResolver::new(Default::default(), 1), coins);
            w.set_backend(ChainBackend::Electrum(electrum.config()), electrum.resolver()).unwrap();
            Setup { w, kv, electrum }
        }

        fn request(w: &LiquidWallet<MemoryKv, FixedClock>) -> SendRequest {
            let mut r = SendRequest::new(CHAIN, w.wollet.address(Some(1)).unwrap().address().to_string(), 10_000);
            r.fee_rate_override_sat_per_vbyte = Some(0.1);
            r
        }

        fn journal(kv: &MemoryKv) -> OperationJournal<MemoryKv, At> {
            OperationJournal::new(kv.clone(), At(1_000))
        }

        fn sent_inputs(electrum: &FakeElectrum, i: usize) -> Vec<String> {
            let tx: lwk_wollet::elements::Transaction =
                lwk_wollet::elements::encode::deserialize(&electrum.broadcasts()[i]).unwrap();
            tx.input.iter().map(|i| outpoint_text(&i.previous_output)).collect()
        }

        #[test]
        fn a_send_s_coins_are_gone_for_the_next_build_without_a_sync() {
            // LWK spends both coins in one send; the next build, before any
            // sync, must not find them again.
            let mut s = setup_coins(2);
            let req = request(&s.w);
            block_on(s.w.send_onchain(&req, ABANDON)).unwrap();
            assert_eq!(sent_inputs(&s.electrum, 0).len(), 2);

            let err = block_on(s.w.build_send(&req)).unwrap_err();

            assert!(err.to_string().contains("Insufficient funds"), "{err}");
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!(op.state, OperationState::Submitted);
            assert!(op.inputs.iter().all(|i| !i.starts_with('[')), "plain txid:vout: {:?}", op.inputs);
        }

        // Refused before the scan that may precede a build: nothing
        // reaches the server, and nothing is journaled.
        #[test]
        fn a_send_at_an_invalid_fee_rate_reaches_no_server() {
            let mut s = setup();
            let mut bad = request(&s.w);
            bad.fee_rate_override_sat_per_vbyte = Some(f64::NAN);
            let err = block_on(s.w.send_onchain(&bad, ABANDON)).unwrap_err();
            assert!(matches!(err, Error::InvalidFeeRate { .. }), "{err:?}");
            let peg = block_on(s.w.build_lbtc_send(&bad.destination, 30_000, Some(0.0), false)).unwrap_err();
            assert!(matches!(peg, Error::InvalidFeeRate { .. }), "{peg:?}");
            let mut asset = bad.clone();
            asset.asset_id = Some(crate::domain::USDT_ASSET_ID.into());
            let err = block_on(s.w.build_send(&asset)).unwrap_err();
            assert!(matches!(err, Error::InvalidFeeRate { .. }), "{err:?}");

            assert!(s.electrum.requests().is_empty(), "{:?}", s.electrum.methods());
            assert!(block_on(journal(&s.kv).list()).unwrap().is_empty());
            // The same send at a valid rate syncs, then goes out.
            block_on(s.w.send_onchain(&request(&s.w), ABANDON)).unwrap();
            assert_eq!(s.electrum.broadcasts().len(), 1);
        }

        #[test]
        fn the_wallet_itself_knows_a_sent_coin_is_spent_before_any_sync() {
            let mut s = setup();
            let req = request(&s.w);
            block_on(s.w.send_onchain(&req, ABANDON)).unwrap();
            // The reconciler settled it: the journal no longer reserves the
            // coin. The wallet alone must know it is gone.
            let id = block_on(journal(&s.kv).list()).unwrap()[0].local_id.clone();
            block_on(journal(&s.kv).record_outcome(&id, OperationState::Succeeded)).unwrap();

            let err = block_on(s.w.build_send(&req)).unwrap_err();

            assert!(err.to_string().contains("Insufficient funds"), "{err}");
        }

        #[test]
        fn a_broadcast_dropped_after_relay_is_unknown_and_keeps_its_inputs() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            let req = request(&s.w);

            let err = block_on(s.w.send_onchain(&req, ABANDON)).unwrap_err();

            assert!(matches!(err, Error::SubmissionUnknown { chain: ChainId::Liquid, .. }), "{err:?}");
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!(op.state, OperationState::Unknown);
            assert!(s.electrum.knows(op.txid.as_deref().unwrap()), "it did reach the network");
            assert!(op.raw_signed_tx.is_some());
            assert!(block_on(journal(&s.kv).blocking(ChainId::Liquid, SpendKind::Send)).unwrap().is_some());

            // The only coin is reserved: nothing can be built from it.
            assert!(block_on(s.w.build_send(&req)).is_err());
            block_on(journal(&s.kv).record_outcome(&op.local_id, OperationState::NotSent)).unwrap();
            assert!(block_on(s.w.build_send(&req)).is_ok());
        }

        /// The history scans the server got so far.
        fn scans(electrum: &FakeElectrum) -> usize {
            electrum.methods().iter().filter(|m| m.as_str() == "blockchain.scripthash.get_history").count()
        }

        // The fee estimate of the send form builds at each edit. A scan
        // before each build made every edit wait on the server: a build
        // scans first only when the last scan began long enough ago.
        #[test]
        fn a_build_scans_first_only_when_the_last_scan_is_old() {
            let mut s = setup();
            let req = request(&s.w);
            block_on(s.w.build_send(&req)).unwrap();
            let first = scans(&s.electrum);
            assert!(first > 0, "a wallet that never scanned scans before its first build");

            block_on(s.w.build_send(&req)).unwrap();
            s.w.clock.advance(PRESYNC_MAX_AGE_MS - 1);
            block_on(s.w.build_lbtc_send(&req.destination, 10_000, Some(0.1), false)).unwrap();
            assert_eq!(scans(&s.electrum), first, "{:?}", s.electrum.methods());

            s.w.clock.advance(1);
            block_on(s.w.build_send(&req)).unwrap();
            assert!(scans(&s.electrum) > first, "{:?}", s.electrum.methods());
        }

        // The form opens on a wallet the app just synced: its first fee
        // estimate builds without a scan of its own.
        #[test]
        fn a_build_right_after_a_host_sync_reaches_no_server() {
            let mut s = setup();
            let _ = block_on(s.w.sync());
            let after_sync = s.electrum.requests().len();

            block_on(s.w.build_send(&request(&s.w))).unwrap();

            assert_eq!(s.electrum.requests().len(), after_sync, "{:?}", s.electrum.methods());
        }

        // The money left at the broadcast, so the send returns then. The
        // wallet lists it from the transaction it applied, without a scan;
        // the app's next sync confirms it.
        #[test]
        fn a_send_returns_at_its_broadcast_and_lists_itself_without_a_scan() {
            let mut s = setup();
            assert_eq!(s.w.activity_views().unwrap().0.len(), 1);

            let sent = block_on(s.w.send_onchain(&request(&s.w), ABANDON)).unwrap();

            assert!(s.w.activity_views().unwrap().0.iter().any(|t| t.txid == sent.tx_id));
            let methods = s.electrum.methods();
            let at = methods.iter().rposition(|m| m == "blockchain.transaction.broadcast").unwrap();
            assert!(!methods[at + 1..].iter().any(|m| m == "blockchain.scripthash.get_history"), "{methods:?}");
            assert!(s.w.list_transactions().iter().any(|t| t.id == sent.tx_id), "{:?}", s.w.list_transactions());
        }

        #[test]
        fn already_in_the_mempool_counts_as_sent() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AlreadyInMempool);
            let req = request(&s.w);

            block_on(s.w.send_onchain(&req, ABANDON)).unwrap();

            assert_eq!(block_on(journal(&s.kv).list()).unwrap()[0].state, OperationState::Submitted);
        }

        /// Moves the wallet of `s` to `endpoints`, with each Electrum call on
        /// a thread of its own, as on a phone: a call the server holds then
        /// holds that thread only. The client waits a minute for an answer,
        /// twice as long as the tests allow.
        fn on_threads(s: &mut Setup, endpoints: EndpointResolver) {
            let config = ElectrumConfig { spawner: Arc::new(ThreadSpawner), timeout_s: 60, ..s.electrum.config() };
            s.w.set_backend(ChainBackend::Electrum(config), endpoints).unwrap();
        }

        /// Polls `fut` until the server holds its scan.
        fn poll_until_held<F: Future + Unpin>(fut: &mut F, scan: &HeldCall) {
            let mut cx = Context::from_waker(futures::task::noop_waker_ref());
            let give_up = Instant::now() + Duration::from_secs(10);
            while !scan.is_held() {
                assert!(fut.poll_unpin(&mut cx).is_pending(), "it ended before the server held the scan");
                assert!(Instant::now() < give_up, "the scan never reached the server");
                std::thread::sleep(Duration::from_millis(5));
            }
        }

        /// Polls `fut` until it is ready, for 30 s at most: well before the
        /// client would give up on the held call by itself. Signing in a
        /// debug build on a busy machine takes seconds.
        fn ready_soon<F: Future + Unpin>(fut: &mut F) -> F::Output {
            let mut cx = Context::from_waker(futures::task::noop_waker_ref());
            let give_up = Instant::now() + Duration::from_secs(30);
            loop {
                if let std::task::Poll::Ready(out) = fut.poll_unpin(&mut cx) {
                    return out;
                }
                assert!(Instant::now() < give_up, "still waiting for the held server");
                std::thread::sleep(Duration::from_millis(5));
            }
        }

        #[test]
        fn a_stopped_sync_changes_nothing_and_frees_the_wallet_for_a_send() {
            let mut s = setup();
            let next = FakeElectrum::liquid();
            let endpoints =
                EndpointResolver::new([(CHAIN, vec![s.electrum.url(), next.url()])].into_iter().collect(), 1);
            on_threads(&mut s, endpoints);
            let scan = s.electrum.hold_next("blockchain.scripthash.get_history");
            let timer = ManualTimer::new();
            let balances = s.w.balances_raw().unwrap();

            let mut sync = Box::pin(s.w.sync_until(timer.sleep(1_000)));
            poll_until_held(&mut sync, &scan);
            timer.advance(1_000);
            let err = ready_soon(&mut sync).unwrap_err();
            drop(sync);

            assert!(matches!(err, Error::Timeout(_)), "{err:?}");
            assert_eq!(s.w.balances_raw().unwrap(), balances);
            assert_eq!(s.w.state().last_sync_at_ms, None, "not a sync");
            assert!(s.w.electrum.is_none(), "the held connection is dropped");
            assert_eq!(s.w.endpoints().current(CHAIN).unwrap(), next.url(), "a server that hangs is left");
            // Free again: the send signs and goes out, while the held server
            // still holds the scan. The stopped scan just began, so the send
            // builds on what the wallet knew without a scan of its own. The
            // endpoints keep turning: the send may go to either.
            let req = request(&s.w);
            block_on(s.w.send_onchain(&req, ABANDON)).unwrap();
            assert!(scan.is_held());
            assert_eq!(s.electrum.broadcasts().len() + next.broadcasts().len(), 1);
        }

        /// A wallet that never synced, with `count` payments on the server,
        /// each to an address of its own and in a block of its own.
        fn paid_in_blocks(count: u32) -> Setup {
            let kv = MemoryKv::new();
            let electrum = FakeElectrum::liquid();
            let mut w = empty_testnet(kv.clone(), electrum.resolver());
            w.set_backend(ChainBackend::Electrum(electrum.config()), electrum.resolver()).unwrap();
            for index in 0..count {
                let to = w.wollet.address(Some(index)).unwrap().address().clone();
                let (tx, _) = payment(&w, &to, 1);
                let txid = electrum.add_known_tx(&lwk_wollet::elements::encode::serialize(&tx));
                electrum.add_history(to.script_pubkey().as_bytes(), &txid, 50 + index);
            }
            electrum.on("blockchain.block.header", |p| {
                use lwk_wollet::elements::{encode, hashes::Hash, BlockHash, BlockHeader, TxMerkleNode};
                Ok(serde_json::json!(encode::serialize_hex(&BlockHeader {
                    version: 0,
                    prev_blockhash: BlockHash::all_zeros(),
                    merkle_root: TxMerkleNode::all_zeros(),
                    time: 1_700_000_000,
                    height: p[0].as_u64().unwrap() as u32,
                    ext: Default::default(),
                })))
            });
            Setup { w, kv, electrum }
        }

        /// Runs a sync until the server holds a call of `method`, then stops
        /// it. Gives the call, still held, and the connection of that sync.
        fn stop_at(s: &mut Setup, method: &str) -> (HeldCall, LiquidElectrum) {
            let endpoints = s.electrum.resolver();
            on_threads(s, endpoints);
            let ChainBackend::Electrum(config) = s.w.backend.clone() else { unreachable!() };
            let connection = block_on(s.w.electrum_client(&config)).unwrap();
            let held = s.electrum.hold_next(method);
            let timer = ManualTimer::new();
            let mut sync = Box::pin(s.w.sync_until(timer.sleep(1_000)));
            poll_until_held(&mut sync, &held);
            timer.advance(1_000);
            assert!(matches!(ready_soon(&mut sync), Err(Error::Timeout(_))));
            (held, connection)
        }

        #[test]
        fn a_stopped_scan_keeps_what_it_downloaded() {
            let mut s = paid_in_blocks(3);
            let downloaded =
                |s: &Setup| s.electrum.methods().iter().filter(|m| *m == "blockchain.transaction.get").count();
            // The headers come after the transactions.
            let (held, _) = stop_at(&mut s, "blockchain.block.header");
            assert_eq!(downloaded(&s), 3);
            assert!(s.w.wollet.transactions().unwrap().is_empty(), "nothing of a stopped scan is applied");

            block_on(s.w.sync()).unwrap();

            assert!(held.is_held());
            assert_eq!(s.electrum.connections(), 2);
            assert_eq!(downloaded(&s), 3, "none of them twice");
            assert_eq!(s.w.list_transactions().len(), 3);
            assert_eq!(s.w.asset_balance(s.w.policy_asset()).unwrap(), 300_000);
            assert!(s.w.downloads.is_empty(), "the wallet holds them now");
        }

        #[test]
        fn only_the_first_scan_tells_how_far_it_is() {
            let mut s = paid_in_blocks(3);
            let progress = ScanProgress::default();
            s.w.set_progress(progress.clone());
            assert!(s.w.never_synced());

            let endpoints = s.electrum.resolver();
            on_threads(&mut s, endpoints);
            let held = s.electrum.hold_next("blockchain.transaction.get");
            let timer = ManualTimer::new();
            let mut sync = Box::pin(s.w.sync_until(timer.sleep(1_000)));
            poll_until_held(&mut sync, &held);
            let downloads = ScanPoint { step: ScanStep::Transactions, done: 0, total: Some(3) };
            assert_eq!(progress.point(), Some(downloads));
            timer.advance(1_000);
            ready_soon(&mut sync).unwrap_err();
            drop(sync);
            assert_eq!(progress.point(), None, "a stopped scan is over");
            assert!(s.w.never_synced());

            block_on(s.w.sync()).unwrap();
            assert!(!s.w.never_synced());
            assert_eq!(progress.point(), None);
            assert!(s.w.scripts.len() >= 40, "the next scan goes through them again");

            let later = s.electrum.hold_next("blockchain.scripthash.get_history");
            let mut sync = Box::pin(s.w.sync_until(timer.sleep(1_000)));
            poll_until_held(&mut sync, &later);
            assert_eq!(progress.point(), None, "a later scan is short");
        }

        /// A store that dies after `left` more writes, as the app does when
        /// the system closes it.
        #[derive(Clone)]
        struct DyingKv {
            kv: MemoryKv,
            left: Arc<std::sync::atomic::AtomicUsize>,
        }

        impl DyingKv {
            fn dies(&self) -> Result<()> {
                use std::sync::atomic::Ordering::SeqCst;
                let left = self.left.load(SeqCst).checked_sub(1).ok_or_else(|| Error::storage("the app closed"))?;
                self.left.store(left, SeqCst);
                Ok(())
            }
        }

        impl KvStore for DyingKv {
            async fn get(&self, key: &str) -> Result<Option<Vec<u8>>> {
                self.kv.get(key).await
            }
            async fn put(&self, key: &str, value: Vec<u8>) -> Result<()> {
                self.dies()?;
                self.kv.put(key, value).await
            }
            async fn delete(&self, key: &str) -> Result<()> {
                self.dies()?;
                self.kv.delete(key).await
            }
            async fn list_keys(&self, prefix: &str) -> Result<Vec<String>> {
                self.kv.list_keys(prefix).await
            }
        }

        // The summary of the wallet went to the disk before its
        // transactions: an app closed in between lost them for good.
        #[test]
        fn an_app_closed_while_it_saves_a_scan_loses_nothing() {
            let s = paid_in_blocks(3);
            let creds = WalletCredentials { mnemonic: ABANDON.into(), network: AppNetwork::Testnet };
            let backend = || ChainBackend::Electrum(s.electrum.config());
            let mut died = 0;
            for left in 0.. {
                let kv = DyingKv { kv: MemoryKv::new(), left: Arc::new(left.into()) };
                let connect = LiquidWallet::connect(&creds, kv.clone(), FixedClock::new(1000), s.electrum.resolver());
                let Ok(mut w) = block_on(connect) else { continue };
                w.set_backend(backend(), s.electrum.resolver()).unwrap();
                let saved = block_on(w.sync()).is_ok();
                drop(w);

                let again = LiquidWallet::connect(&creds, kv.kv, FixedClock::new(2000), s.electrum.resolver());
                let mut w = block_on(again).unwrap();
                let stored = w.wollet.transactions().unwrap().len();
                assert_eq!(stored, if w.never_synced() { 0 } else { 3 }, "after {left} writes");
                w.set_backend(backend(), s.electrum.resolver()).unwrap();
                block_on(w.sync()).unwrap();
                assert_eq!(w.list_transactions().len(), 3, "after {left} writes");
                assert_eq!(w.asset_balance(w.policy_asset()).unwrap(), 300_000, "after {left} writes");
                if saved {
                    break;
                }
                died += 1;
            }
            assert!(died >= 5, "a scan writes the summary, the list and each transaction: {died}");
        }

        // The scan leaves out the proofs that only the network checks.
        #[test]
        fn coins_a_scan_found_can_be_spent() {
            let mut s = paid_in_blocks(2);
            block_on(s.w.sync()).unwrap();
            let stored = s.w.wollet.transactions().unwrap();
            let proofs = |t: &lwk_wollet::WalletTx| t.tx.output[0].witness.clone();
            assert!(stored.iter().all(|t| proofs(t).rangeproof.is_some() && proofs(t).surjection_proof.is_none()));

            let mut req = request(&s.w);
            req.amount_sat = 150_000;
            block_on(s.w.send_onchain(&req, ABANDON)).unwrap();

            assert_eq!(sent_inputs(&s.electrum, 0).len(), 2);
        }

        #[test]
        fn a_stopped_scan_asks_nothing_more() {
            let mut s = paid_in_blocks(1);
            let (held, connection) = stop_at(&mut s, "blockchain.scripthash.get_history");

            // The server answers at last, the whole batch it held. The next
            // call on the connection waits for the scan to end.
            drop(held);
            let err = block_on(connection.full_scan(&s.w.wollet, &s.w.scripts, &ScanProgress::default())).unwrap_err();
            assert!(err.to_string().contains("given up"), "{err}");
            assert_eq!(scans(&s.electrum), 20, "one batch of scripts, and a scan asks for more");
        }

        #[test]
        fn a_send_waits_for_a_hung_scan_no_longer_than_the_sync_limit() {
            let mut s = setup();
            let endpoints = s.electrum.resolver();
            on_threads(&mut s, endpoints);
            let scan = s.electrum.hold_next("blockchain.scripthash.get_history");
            let timer = Arc::new(ManualTimer::new());
            s.w.set_sync_limit(timer.clone(), 1_000);
            let req = request(&s.w);

            // The scan before the build hangs until the limit.
            let mut send = Box::pin(s.w.send_onchain(&req, ABANDON));
            poll_until_held(&mut send, &scan);
            timer.advance(1_000);
            ready_soon(&mut send).unwrap();
            drop(send);

            // Built from what the wallet knew, sent over a new connection.
            assert_eq!(s.electrum.broadcasts().len(), 1);
            assert_eq!(s.electrum.connections(), 2);
            assert_eq!(block_on(journal(&s.kv).list()).unwrap()[0].state, OperationState::Submitted);
        }

        #[test]
        fn an_explicit_refusal_is_rejected_not_unknown_and_does_not_block() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::Reject("bad-txns-in-belowout".into()));
            let req = request(&s.w);

            let err = block_on(s.w.send_onchain(&req, ABANDON)).unwrap_err();

            assert!(!matches!(err, Error::SubmissionUnknown { .. }), "{err:?}");
            assert_eq!(block_on(journal(&s.kv).list()).unwrap()[0].state, OperationState::Rejected);
            assert!(block_on(journal(&s.kv).blocking(ChainId::Liquid, SpendKind::Send)).unwrap().is_none());
        }

        // The funding of a peg-out is the quoted transaction, journaled as a
        // peg-out of its order before it goes out. Before, it went out with
        // no journal record, and an unanswered broadcast read as failed.
        #[test]
        fn a_peg_out_funding_is_journaled_with_its_order_before_the_broadcast() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            let destination = s.w.wollet.address(Some(1)).unwrap().address().to_string();
            let draft = block_on(s.w.build_lbtc_send(&destination, 30_000, Some(0.1), false)).unwrap();

            let signed = block_on(s.w.sign_peg_funding(&draft, ABANDON, "order-7")).unwrap();

            assert!(s.electrum.broadcasts().is_empty(), "nothing goes out when signing");
            assert_eq!((signed.amount_sat, signed.fee_sat), (30_000, draft.fee_sat));
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!((op.kind, op.state), (OperationKind::PegOut, OperationState::Signed));
            assert_eq!(op.peg_order_id.as_deref(), Some("order-7"));
            assert_eq!(op.txid.as_deref(), Some(signed.txid.as_str()));
            assert!(block_on(journal(&s.kv).blocking(ChainId::Liquid, SpendKind::PegOut)).unwrap().is_some());

            let txid = signed.txid.clone();
            let err = block_on(s.w.submit_journaled(signed)).unwrap_err();

            assert!(matches!(err, Error::SubmissionUnknown { chain: ChainId::Liquid, .. }), "{err:?}");
            assert!(s.electrum.knows(&txid));
            assert_eq!(block_on(journal(&s.kv).list()).unwrap()[0].state, OperationState::Unknown);
        }

        // A signed funding that will never go out frees its coins and blocks
        // nothing.
        #[test]
        fn an_abandoned_peg_out_funding_frees_its_coins() {
            let mut s = setup();
            let destination = s.w.wollet.address(Some(1)).unwrap().address().to_string();
            let draft = block_on(s.w.build_lbtc_send(&destination, 30_000, Some(0.1), false)).unwrap();
            let signed = block_on(s.w.sign_peg_funding(&draft, ABANDON, "order-7")).unwrap();
            assert!(block_on(s.w.build_send(&request(&s.w))).is_err(), "its coin is reserved");

            block_on(s.w.abandon_journaled(signed, "store down")).unwrap();

            assert_eq!(block_on(journal(&s.kv).list()).unwrap()[0].state, OperationState::FailedBeforeSubmit);
            assert!(block_on(journal(&s.kv).blocking(ChainId::Liquid, SpendKind::PegOut)).unwrap().is_none());
            assert!(block_on(s.w.build_send(&request(&s.w))).is_ok());
            assert!(s.electrum.broadcasts().is_empty());
        }

        fn outpoints(utxos: &[LiquidUtxo]) -> Vec<String> {
            utxos.iter().map(|u| format!("{}:{}", u.txid, u.vout)).collect()
        }

        // A send with an unknown outcome blocks new sends only. A swap and
        // a peg-out go on, and neither touches its coin: a swap is offered
        // only the coin that arrived since, and the peg-out spends that one.
        #[test]
        fn an_unknown_send_blocks_sends_only_and_its_coin_stays_out_of_a_swap_and_a_peg_out() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            block_on(s.w.send_onchain(&request(&s.w), ABANDON)).unwrap_err();
            let sent = sent_inputs(&s.electrum, 0);
            let fresh = outpoint_text(&deposit(&mut s.w, 1)[0]);

            let gate = |kind| block_on(journal(&s.kv).blocking(ChainId::Liquid, kind)).unwrap();
            assert!(gate(SpendKind::Send).is_some());
            for kind in [SpendKind::Swap, SpendKind::PegOut, SpendKind::PixWithdrawal] {
                assert!(gate(kind).is_none(), "{kind:?}");
            }
            assert_eq!(outpoints(&block_on(s.w.utxos()).unwrap()), std::slice::from_ref(&fresh), "the swap offer");

            s.electrum.set_broadcast(Broadcast::Accept);
            let destination = s.w.wollet.address(Some(1)).unwrap().address().to_string();
            let draft = block_on(s.w.build_lbtc_send(&destination, 30_000, Some(0.1), false)).unwrap();
            let signed = block_on(s.w.sign_peg_funding(&draft, ABANDON, "order-7")).unwrap();
            block_on(s.w.submit_journaled(signed)).unwrap();

            let peg_out = sent_inputs(&s.electrum, s.electrum.broadcasts().len() - 1);
            assert_eq!(peg_out, [fresh]);
            assert!(peg_out.iter().all(|i| !sent.contains(i)), "{sent:?} spent twice");
            assert!(gate(SpendKind::Send).is_some(), "the send is still unknown");
        }

        // With every coin held by the unknown send, a swap finds nothing to
        // offer and a peg-out cannot be built: the usual short balance.
        #[test]
        fn with_every_coin_reserved_a_swap_and_a_peg_out_meet_a_short_balance() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            block_on(s.w.send_onchain(&request(&s.w), ABANDON)).unwrap_err();

            assert!(block_on(s.w.utxos()).unwrap().is_empty());
            let destination = s.w.wollet.address(Some(1)).unwrap().address().to_string();
            let err = block_on(s.w.build_lbtc_send(&destination, 30_000, Some(0.1), false)).unwrap_err();
            assert!(err.to_string().contains("Insufficient funds"), "{err}");
        }

        // A peg-out quoted before a send took its coin signs nothing: its
        // funding is the quoted transaction, never built again.
        #[test]
        fn a_peg_out_whose_coin_a_send_took_since_the_quote_signs_nothing() {
            let mut s = setup();
            let destination = s.w.wollet.address(Some(1)).unwrap().address().to_string();
            let draft = block_on(s.w.build_lbtc_send(&destination, 30_000, Some(0.1), false)).unwrap();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            block_on(s.w.send_onchain(&request(&s.w), ABANDON)).unwrap_err();
            let broadcasts = s.electrum.broadcasts().len();

            let err = block_on(s.w.sign_peg_funding(&draft, ABANDON, "order-7")).unwrap_err();

            assert!(matches!(err, Error::DraftStale { .. }), "{err:?}");
            let ops = block_on(journal(&s.kv).list()).unwrap();
            assert_eq!(ops.iter().map(|o| o.kind).collect::<Vec<_>>(), [OperationKind::LiquidSend]);
            assert_eq!(s.electrum.broadcasts().len(), broadcasts);
        }

        // The deposit of a Pix withdrawal is journaled apart from a payment:
        // an unknown outcome of it blocks Pix withdrawals, not sends.
        #[test]
        fn a_pix_withdrawal_is_journaled_apart_and_blocks_only_pix_withdrawals() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            let draft = block_on(s.w.prepare_draft(&request(&s.w))).unwrap();

            let err = block_on(s.w.send_draft(&draft.draft_id, ABANDON, SendPurpose::PixWithdrawal)).unwrap_err();

            assert!(matches!(err, Error::SubmissionUnknown { .. }), "{err:?}");
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!((op.kind, op.purpose), (OperationKind::LiquidSend, Some(SendPurpose::PixWithdrawal)));
            let gate = |kind| block_on(journal(&s.kv).blocking(ChainId::Liquid, kind)).unwrap();
            assert_eq!(gate(SpendKind::PixWithdrawal).map(|o| o.local_id), Some(op.local_id.clone()));
            assert!(gate(SpendKind::Send).is_none());
        }

        // A peg-out with an unknown outcome blocks peg-outs only: a send
        // goes on, and never spends the coin of the peg-out.
        #[test]
        fn an_unknown_peg_out_blocks_peg_outs_only_and_a_send_never_spends_its_coin() {
            let mut s = setup();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            let destination = s.w.wollet.address(Some(1)).unwrap().address().to_string();
            let draft = block_on(s.w.build_lbtc_send(&destination, 30_000, Some(0.1), false)).unwrap();
            let signed = block_on(s.w.sign_peg_funding(&draft, ABANDON, "order-7")).unwrap();
            block_on(s.w.submit_journaled(signed)).unwrap_err();
            let fresh = outpoint_text(&deposit(&mut s.w, 1)[0]);

            let gate = |kind| block_on(journal(&s.kv).blocking(ChainId::Liquid, kind)).unwrap();
            assert!(gate(SpendKind::PegOut).is_some());
            for kind in [SpendKind::Send, SpendKind::Swap, SpendKind::PixWithdrawal] {
                assert!(gate(kind).is_none(), "{kind:?}");
            }

            s.electrum.set_broadcast(Broadcast::Accept);
            block_on(s.w.send_onchain(&request(&s.w), ABANDON)).unwrap();

            assert_eq!(sent_inputs(&s.electrum, s.electrum.broadcasts().len() - 1), [fresh]);
        }

        fn drain(w: &LiquidWallet<MemoryKv, FixedClock>) -> SendRequest {
            let mut r = request(w);
            r.amount_sat = 0;
            r.drain = true;
            r
        }

        // A drain is reviewed, a deposit arrives, and the user confirms:
        // the reviewed coins go out with the reviewed amount and fee, and
        // the deposit stays. Before, the confirm built the drain again and
        // swept the deposit with it.
        #[test]
        fn a_reviewed_drain_leaves_a_later_deposit_in_the_wallet() {
            let mut s = setup();
            let draft = block_on(s.w.prepare_draft(&drain(&s.w))).unwrap();
            assert!(draft.drain);
            assert_eq!(draft.amount_sat, 100_000 - draft.fee_sat);
            assert_eq!(draft.asset_id.as_deref(), Some(s.w.policy_asset()));
            let later = deposit(&mut s.w, 1);

            let result = block_on(s.w.send_draft(&draft.draft_id, ABANDON, SendPurpose::Payment)).unwrap();

            assert_eq!(sent_inputs(&s.electrum, 0), draft.inputs);
            assert!(!draft.inputs.contains(&outpoint_text(&later[0])), "the deposit was swept");
            assert_eq!(result.transaction.amount_sat, draft.amount_sat as i64);
            assert_eq!(result.fee_paid_sat, Some(draft.fee_sat));
            let op = &block_on(journal(&s.kv).list()).unwrap()[0];
            assert_eq!((op.kind, op.state), (OperationKind::LiquidSend, OperationState::Submitted));
            assert_eq!((op.summary.amount_sat, op.summary.fee_sat), (draft.amount_sat, draft.fee_sat));
        }

        // The wallet itself knows a coin of the draft is spent (the send
        // that spent it is settled, so the journal no longer reserves it):
        // the draft is stale, and nothing more is journaled or sent.
        #[test]
        fn a_draft_whose_coin_was_spent_signs_nothing() {
            let mut s = setup();
            let draft = block_on(s.w.prepare_draft(&request(&s.w))).unwrap();
            block_on(s.w.send_onchain(&request(&s.w), ABANDON)).unwrap();
            let id = block_on(journal(&s.kv).list()).unwrap()[0].local_id.clone();
            block_on(journal(&s.kv).record_outcome(&id, OperationState::Succeeded)).unwrap();
            assert!(block_on(s.w.reserved_outpoints()).unwrap().is_empty());

            let err = block_on(s.w.send_draft(&draft.draft_id, ABANDON, SendPurpose::Payment)).unwrap_err();

            assert!(matches!(err, Error::DraftStale { .. }), "{err:?}");
            assert_eq!(block_on(journal(&s.kv).list()).unwrap().len(), 1);
            assert_eq!(s.electrum.broadcasts().len(), 1);
        }

        // A send of the same coin went out with no answer: the coin is
        // reserved, though the wallet still holds it, so the draft is stale.
        #[test]
        fn a_draft_whose_coin_is_reserved_signs_nothing() {
            let mut s = setup();
            let draft = block_on(s.w.prepare_draft(&request(&s.w))).unwrap();
            s.electrum.set_broadcast(Broadcast::AcceptThenDrop);
            assert!(block_on(s.w.send_onchain(&request(&s.w), ABANDON)).is_err());
            s.electrum.set_broadcast(Broadcast::Accept);
            let held: Vec<String> = s.w.wollet.utxos().unwrap().iter().map(|u| outpoint_text(&u.outpoint)).collect();
            assert!(held.contains(&draft.inputs[0]), "the wallet still holds the coin");
            let relayed = s.electrum.broadcasts().len();

            let err = block_on(s.w.send_draft(&draft.draft_id, ABANDON, SendPurpose::Payment)).unwrap_err();

            assert!(matches!(err, Error::DraftStale { .. }), "{err:?}");
            assert_eq!(block_on(journal(&s.kv).list()).unwrap().len(), 1, "only the unknown send");
            assert_eq!(s.electrum.broadcasts().len(), relayed);
        }

        // A draft is signed once, and not at all ten minutes after review.
        #[test]
        fn a_draft_is_signed_once_and_not_after_it_expires() {
            let mut s = setup();
            let first = block_on(s.w.prepare_draft(&request(&s.w))).unwrap();
            block_on(s.w.send_draft(&first.draft_id, ABANDON, SendPurpose::Payment)).unwrap();
            let again = block_on(s.w.send_draft(&first.draft_id, ABANDON, SendPurpose::Payment)).unwrap_err();
            assert!(matches!(again, Error::DraftStale { .. }), "{again:?}");

            deposit(&mut s.w, 1);
            let late = block_on(s.w.prepare_draft(&request(&s.w))).unwrap();
            s.w.clock.advance(crate::wallet::drafts::DRAFT_TTL_MS);
            let expired = block_on(s.w.send_draft(&late.draft_id, ABANDON, SendPurpose::Payment)).unwrap_err();

            assert!(matches!(expired, Error::DraftStale { .. }), "{expired:?}");
            assert_eq!(s.electrum.broadcasts().len(), 1);
            assert_eq!(block_on(journal(&s.kv).list()).unwrap().len(), 1);
        }

        // What is signed is what the review showed: a draft whose PSET
        // pays a higher fee, or another amount, than its review is refused
        // before anything is signed.
        #[test]
        fn a_draft_that_differs_from_its_review_signs_nothing() {
            let mut s = setup();
            let reviewed = block_on(s.w.prepare_draft(&request(&s.w))).unwrap();
            let mut tampered = |amount_sat: u64, fee_sat: u64| {
                let req = request(&s.w);
                let built = block_on(s.w.build_send(&req)).unwrap();
                let draft = LiquidDraft {
                    pset: built.pset,
                    address: Address::from_str(&req.destination).unwrap(),
                    request: req,
                    asset_id: built.asset_id,
                    amount_sat,
                    fee_sat,
                    payjoin: None,
                };
                let (id, _) = s.w.drafts.insert(1_000, draft);
                block_on(s.w.send_draft(&id, ABANDON, SendPurpose::Payment)).unwrap_err()
            };

            let cheaper = tampered(reviewed.amount_sat, reviewed.fee_sat - 1);
            assert!(matches!(cheaper, Error::FeeLimitExceeded { .. }), "{cheaper:?}");
            let other = tampered(reviewed.amount_sat + 1, reviewed.fee_sat);
            assert!(matches!(other, Error::AmountChanged { .. }), "{other:?}");

            assert!(block_on(journal(&s.kv).list()).unwrap().is_empty());
            assert!(s.electrum.broadcasts().is_empty());
        }
    }

    #[test]
    fn outpoints_round_trip_as_plain_text() {
        let o = OutPoint::new(
            Txid::from_str("02376f57790246d3ecb9fae212a00014d8a48718b75f4915522e400f5ae6deb2").unwrap(),
            7,
        );
        assert_eq!(outpoint_text(&o), "02376f57790246d3ecb9fae212a00014d8a48718b75f4915522e400f5ae6deb2:7");
        assert_eq!(parse_outpoint(&outpoint_text(&o)), Some(o));
        assert_eq!(parse_outpoint("junk"), None);
    }

    #[test]
    fn funded_testnet_build_preserves_policy_and_enforces_actual_fee() {
        let mut w = funded_testnet(MemoryKv::new(), EndpointResolver::new(Default::default(), 1));
        let mut request = SendRequest::new(CHAIN, w.wollet.address(Some(1)).unwrap().address().to_string(), 10_000);
        request.fee_rate_override_sat_per_vbyte = Some(0.1);
        let built = block_on(w.build_send(&request)).unwrap();
        assert_eq!(built.asset_id, super::super::descriptors::LIQUID_TESTNET_POLICY_ASSET);
        assert!(built.fee_sat > 0);
        assert!(w.sign_pset(&built.pset, ABANDON).is_ok());
        assert!(matches!(block_on(w.send_onchain_bounded(&request, ABANDON, 0)), Err(Error::FeeLimitExceeded { .. })));
        // Exact and looser bounds both reach the pre-sign authorization gate.
        for bound in [built.fee_sat, built.fee_sat + 100] {
            let result =
                block_on(w.send_onchain_authorized(&request, ABANDON, bound, || Err(Error::Session("revoked".into()))));
            assert!(matches!(result, Err(Error::Session(_))), "{result:?}");
        }
        let mut max_request = request.clone();
        max_request.drain = true;
        let maximum = block_on(w.build_send(&max_request)).unwrap();
        max_request.amount_sat = maximum.amount_sat;
        let resolved = block_on(w.send_onchain_authorized_exact(
            &max_request,
            ABANDON,
            maximum.fee_sat,
            maximum.amount_sat,
            || Err(Error::Session("revoked".into())),
        ));
        assert!(matches!(resolved, Err(Error::Session(_))), "{resolved:?}");
        let changed = block_on(w.send_onchain_authorized_exact(
            &max_request,
            ABANDON,
            maximum.fee_sat,
            maximum.amount_sat - 1,
            || Ok(()),
        ));
        assert!(matches!(changed, Err(Error::AmountChanged { .. })), "{changed:?}");
        let bounded = block_on(w.send_onchain_bounded(&request, ABANDON, built.fee_sat + 100));
        assert!(matches!(bounded, Err(Error::SubmissionUnknown { .. })));
        // That broadcast may have reached the network: its only coin stays
        // reserved, so a second send has nothing to spend.
        let again = block_on(w.send_onchain(&request, ABANDON));
        assert!(again.is_err());
        assert!(!matches!(again, Err(Error::SubmissionUnknown { .. })), "nothing was broadcast: {again:?}");
    }

    // Taking the fee out of an amount is refused on every path, for L-BTC
    // and for other assets, before anything is built or journaled. Before,
    // an L-BTC send of 10 000 with it drained the whole 100 000.
    #[test]
    fn a_send_that_subtracts_its_fee_is_refused_and_never_drains() {
        let kv = MemoryKv::new();
        let mut w = funded_testnet(kv.clone(), EndpointResolver::new(Default::default(), 1));
        let mut request = SendRequest::new(CHAIN, w.wollet.address(Some(1)).unwrap().address().to_string(), 10_000);
        request.fee_rate_override_sat_per_vbyte = Some(0.1);
        request.subtract_fee_from_amount = true;
        let mut drain = request.clone();
        drain.drain = true;
        let mut asset = request.clone();
        asset.asset_id = Some(crate::domain::USDT_ASSET_ID.into());
        let refused = |e: Error| matches!(&e, Error::InvalidInput(m) if m.contains("subtract_fee_from_amount"));

        for r in [&request, &drain, &asset] {
            assert!(refused(block_on(w.build_send(r)).unwrap_err()));
            assert!(refused(block_on(w.estimate_fee(r)).unwrap_err()));
            assert!(refused(block_on(w.prepare_draft(r)).unwrap_err()));
            assert!(refused(block_on(w.send_onchain(r, ABANDON)).unwrap_err()));
        }

        assert!(block_on(OperationJournal::new(kv, At(1_000)).list()).unwrap().is_empty());
        // The same amount without the flag: exactly that amount.
        request.subtract_fee_from_amount = false;
        let draft = block_on(w.prepare_draft(&request)).unwrap();
        assert_eq!((draft.amount_sat, draft.drain), (10_000, false));
    }

    // NaN, -1, 0 and infinity were built at the default 0.1 sat/vB, as if
    // the caller had given no rate, and 10^6 sat/vB at that rate. Every path
    // refuses them now, for L-BTC and for other assets, before anything is
    // built or journaled.
    #[test]
    fn a_send_at_an_invalid_fee_rate_is_refused() {
        let kv = MemoryKv::new();
        let mut w = funded_testnet(kv.clone(), EndpointResolver::new(Default::default(), 1));
        let destination = w.wollet.address(Some(1)).unwrap().address().to_string();
        let invalid = |e: Error| matches!(e, Error::InvalidFeeRate { chain: ChainId::Liquid, .. });

        for rate in [f64::NAN, -1.0, 0.0, f64::INFINITY, 1e6] {
            let mut request = SendRequest::new(CHAIN, destination.clone(), 10_000);
            request.fee_rate_override_sat_per_vbyte = Some(rate);
            let mut drain = request.clone();
            drain.drain = true;
            let mut asset = request.clone();
            asset.asset_id = Some(crate::domain::USDT_ASSET_ID.into());
            for r in [&request, &drain, &asset] {
                assert!(invalid(block_on(w.build_send(r)).unwrap_err()), "{rate}");
                assert!(invalid(block_on(w.estimate_fee(r)).unwrap_err()), "{rate}");
                assert!(invalid(block_on(w.prepare_draft(r)).unwrap_err()), "{rate}");
                assert!(invalid(block_on(w.send_onchain(r, ABANDON)).unwrap_err()), "{rate}");
            }
            // A peg-out funding.
            assert!(invalid(block_on(w.build_lbtc_send(&destination, 30_000, Some(rate), false)).unwrap_err()));
        }
        assert!(block_on(OperationJournal::new(kv, At(1_000)).list()).unwrap().is_empty());

        // No rate is the default, 0.1 sat/vB. A rate from the app's Bitcoin
        // editor is no invalid rate, though this wallet cannot pay 9,999.
        let mut request = SendRequest::new(CHAIN, destination, 10_000);
        assert_eq!(block_on(w.prepare_draft(&request)).unwrap().amount_sat, 10_000);
        request.fee_rate_override_sat_per_vbyte = Some(9_999.0);
        let err = block_on(w.prepare_draft(&request)).unwrap_err();
        assert!(!invalid(err.clone()), "{err:?}");
    }

    #[test]
    fn connect_receive_and_reload() {
        let kv = MemoryKv::new();
        let mut w = connect(kv.clone());
        assert!(w.state().is_operational());
        assert_eq!(w.policy_asset(), LBTC_ASSET_ID);
        let a = block_on(w.receive_address()).unwrap();
        assert!(a.starts_with("lq1"), "{a}");
        // Unused address repeats.
        assert_eq!(block_on(w.receive_address()).unwrap(), a);
        let r = block_on(w.next_receive_address(Some(crate::domain::USDT_ASSET_ID), Some("l"))).unwrap();
        assert_eq!(r.address, Some(format!("liquidnetwork:{a}?assetid={}", crate::domain::USDT_ASSET_ID)));
        let r = block_on(w.next_receive_address(Some(LBTC_ASSET_ID), None)).unwrap();
        assert_eq!(r.address.as_deref(), Some(a.as_str()));
        assert!(block_on(w.utxos()).unwrap().is_empty());
        assert!(w.refresh_balance().unwrap().assets.iter().all(|b| b.amount_sat == 0));
        drop(w);
        let w2 = connect(kv);
        assert!(w2.list_transactions().is_empty());
    }

    #[test]
    fn recovers_from_drifted_store() {
        // A store entry LWK cannot decrypt must not wedge connect forever:
        // either LWK ignores it or connect fails with a service error.
        let kv = MemoryKv::new();
        block_on(kv.put(&format!("{STORE_PREFIX}garbage"), vec![1, 2, 3])).unwrap();
        let creds = WalletCredentials { mnemonic: ABANDON.into(), network: AppNetwork::Mainnet };
        let r = block_on(LiquidWallet::connect(
            &creds,
            kv,
            FixedClock::new(0),
            EndpointResolver::with_defaults(AppNetwork::Mainnet),
        ));
        if let Err(e) = r {
            assert!(matches!(e, Error::Service { chain: ChainId::Liquid, .. }), "{e}");
        }
        assert!(is_recoverable_persistence_error("UpdateOnDifferentStatus { wollet_status: 1 }"));
        assert!(is_recoverable_persistence_error("UpdateHeightTooOld"));
        assert!(!is_recoverable_persistence_error("Descriptor mismatch"));
    }

    #[test]
    fn starts_fresh_over_the_store_of_another_wallet() {
        use lwk_common::Store as _;

        // The store of the previous wallet of the device, encrypted with
        // the key of that wallet's descriptor. LWK reads update 0 first.
        let kv = MemoryKv::new();
        let previous =
            liquid_descriptor("zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong", AppNetwork::Mainnet).unwrap();
        let journal = JournalStore::new();
        lwk_common::EncryptedStore::new(journal.clone(), previous.encryption_key_bytes())
            .put("000000000000", b"update of the previous wallet")
            .unwrap();
        block_on(flush_journal(&kv, STORE_PREFIX, &journal, |_, _| ())).unwrap();

        let creds = WalletCredentials { mnemonic: ABANDON.into(), network: AppNetwork::Mainnet };
        let r = block_on(LiquidWallet::connect(
            &creds,
            kv.clone(),
            FixedClock::new(1_000),
            EndpointResolver::with_defaults(AppNetwork::Mainnet),
        ));

        if let Err(e) = &r {
            panic!("connect over another wallet's store failed: {e}");
        }
        assert!(block_on(kv.get(&format!("{STORE_PREFIX}000000000000"))).unwrap().is_none());
        assert!(is_recoverable_persistence_error("store error: encryption error: Aead error: aead::Error"));
    }

    #[test]
    fn send_validations() {
        let mut w = connect(MemoryKv::new());
        let btc = SendRequest::new(ChainId::Bitcoin, "bc1q", 1);
        assert!(block_on(w.build_send(&btc))
            .unwrap_err()
            .to_string()
            .contains("only handles Liquid sends (got: bitcoin)"));
        let empty = SendRequest::new(ChainId::Liquid, "  ", 1);
        assert!(block_on(w.build_send(&empty)).unwrap_err().to_string().contains("destination is empty"));
        assert!(block_on(w.build_lbtc_send("lq1x", 0, None, false))
            .unwrap_err()
            .to_string()
            .contains("amount must be positive"));
        assert!(w.sign_pset("", ABANDON).unwrap_err().to_string().contains("pset is empty"));
        assert!(w.sign_pset("cHNldP8=", " ").unwrap_err().to_string().contains("mnemonic is empty"));
    }

    #[test]
    fn optimistic_delta_updates_cache() {
        let mut w = connect(MemoryKv::new());
        let b = w.apply_optimistic_balance_delta(&[(LBTC_ASSET_ID.into(), 500)]).clone();
        assert_eq!(b.amount_for_asset(LBTC_ASSET_ID), 500);
        assert_eq!(w.balance().amount_for_asset(LBTC_ASSET_ID), 500);
    }

    #[test]
    fn explorer_derives_checks_ownership_and_reveals_nothing() {
        let mut w = connect(MemoryKv::new());
        let ext = w.derived_addresses(Keychain::External, 0, 4).unwrap();
        assert_eq!(ext.iter().map(|a| a.index).collect::<Vec<_>>(), [0, 1, 2, 3]);
        assert!(ext.iter().all(|a| a.address.starts_with("lq1") && !a.used && a.keychain == Keychain::External));
        assert!(ext.iter().all(|a| a.unconfidential.as_deref().is_some_and(|u| u.starts_with("ex1"))));
        assert_eq!(ext[0].address, block_on(w.receive_address()).unwrap());
        let int = w.derived_addresses(Keychain::Internal, 0, 3).unwrap();
        assert_ne!(int[0].address, ext[0].address);
        assert_eq!(w.derived_addresses(Keychain::External, 2, 1).unwrap()[0], ext[2]);

        let own = |k, i| Some(AddressOwnership { keychain: k, index: i });
        assert_eq!(w.is_mine(&ext[3].address, OWNERSHIP_SCAN_LIMIT).unwrap(), own(Keychain::External, 3));
        assert_eq!(w.is_mine(ext[3].unconfidential.as_ref().unwrap(), 200).unwrap(), own(Keychain::External, 3));
        assert_eq!(w.is_mine(&int[2].address, 200).unwrap(), own(Keychain::Internal, 2));
        assert_eq!(w.is_mine(&ext[3].address, 3).unwrap(), None);
        assert!(matches!(w.is_mine("garbage", 200), Err(Error::InvalidInput(_))));
        assert!(matches!(w.is_mine("bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu", 200), Err(Error::InvalidInput(_))));

        assert!(w.unspent_outputs().unwrap().is_empty());
        let next = block_on(w.next_unused_address()).unwrap();
        assert_eq!(next, NextUnusedAddress { index: 0, address: ext[0].address.clone(), used: false });
        // Nothing is revealed: the same address comes back.
        assert_eq!(block_on(w.next_unused_address()).unwrap(), next);
    }

    #[test]
    fn an_address_that_was_paid_is_owned_at_any_index() {
        let mut w = funded_testnet(MemoryKv::new(), EndpointResolver::new(Default::default(), 1));
        let own = |k, i| Some(AddressOwnership { keychain: k, index: i });
        // Far beyond the scan, as in a wallet with a long history: a deposit
        // and a change.
        let paid = w.wollet.address(Some(5_000)).unwrap().address().clone();
        let change = w.wollet.change(Some(4_000)).unwrap().address().clone();
        assert_eq!(w.is_mine(&paid.to_string(), 5).unwrap(), None, "not paid yet, and out of the scan");
        deposit_to(&mut w, (Chain::External, 5_000, &paid), 1);
        deposit_to(&mut w, (Chain::Internal, 4_000, &change), 1);

        assert_eq!(w.is_mine(&paid.to_string(), 5).unwrap(), own(Keychain::External, 5_000));
        assert_eq!(w.is_mine(&paid.to_unconfidential().to_string(), 5).unwrap(), own(Keychain::External, 5_000));
        assert_eq!(w.is_mine(&change.to_string(), 5).unwrap(), own(Keychain::Internal, 4_000));
        // Given out after the last deposit, and not paid yet.
        let next = w.wollet.address(Some(5_003)).unwrap().address().to_string();
        assert_eq!(w.is_mine(&next, 5).unwrap(), own(Keychain::External, 5_003));
        // The same script under the blinding key of another address: the
        // wallet could not read what it receives.
        let mut foreign = paid.clone();
        foreign.blinding_pubkey = change.blinding_pubkey;
        assert_eq!(w.is_mine(&foreign.to_string(), 5).unwrap(), None);
    }

    #[test]
    fn futures_are_send_on_native() {
        fn assert_send<T: Send>(_: &T) {}
        let mut w = connect(MemoryKv::new());
        let f = w.sync();
        assert_send(&f);
        drop(f);
        let req = SendRequest::new(ChainId::Liquid, "lq1", 1);
        let f = w.send_onchain(&req, ABANDON);
        assert_send(&f);
    }
}
