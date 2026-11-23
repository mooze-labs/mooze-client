//! On-chain bitcoin wallet.
//!
//! The BDK wallet lives in memory. Its `ChangeSet` is serialized to JSON in
//! a [`KvStore`] after every change, so the wallet reloads without a full
//! scan. Network calls use `bdk_esplora` with a no-op sleeper: wasm has no
//! timer runtime, and retry pacing belongs to the platform.

use std::collections::HashSet;
use std::str::FromStr;
use std::time::Duration;

use bdk_esplora::esplora_client::{self, r#async::Sleeper, AsyncClient};
use bdk_esplora::EsploraAsyncExt;
use bdk_wallet::bitcoin::secp256k1::Secp256k1;
use bdk_wallet::bitcoin::{Address, Amount, FeeRate, Psbt, ScriptBuf};
use bdk_wallet::chain::{ChainPosition, Merge};
use bdk_wallet::descriptor::IntoWalletDescriptor;
use bdk_wallet::signer::SignersContainer;
use bdk_wallet::{ChangeSet, KeychainKind, LoadError, SignOptions, Wallet};

use super::backend::ChainBackend;
#[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
use super::backend::{BitcoinElectrum, ElectrumConfig};
#[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
use super::broadcast::electrum_refusal;
use super::broadcast::{classify_broadcast, BroadcastFailure};
use super::descriptors::{bitcoin_descriptors, bitcoin_network, bitcoin_network_kind, BitcoinDescriptors};
use super::drafts::{stale, DraftBook};
use super::endpoints::EndpointResolver;
use super::explorer::{
    hex, index_range, AddressOwnership, DerivedAddressInfo, Keychain, NextUnusedAddress, WalletUtxoInfo,
};
use super::fees::{bitcoin_fee_rate, BitcoinFeeEstimate};
use super::tracker::{sort_newest_first, TxTracker};
use crate::domain::{
    AppNetwork, AssetBalance, Balance, BroadcastResult, ChainId, FeeEstimate, ReceiveAddress, SendDraft, SendRequest,
    ServiceLifecycle, ServiceState, SyncOutcome, Transaction, TransactionDirection, TransactionEvent,
    TransactionSource, TransactionStatus, WalletCredentials,
};
use crate::ports::{Clock, KvStore};
use crate::store::operations::{At, OperationJournal, OperationKind, OperationSummary};
use crate::{Error, Result};

/// KV key of the aggregated BDK `ChangeSet` (JSON).
pub const CHANGESET_KEY: &str = "wallet/bitcoin/changeset";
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

/// Classifies a BDK transaction.
///
/// Order: self-transfer (sent and received, delta within slack of the fee),
/// outgoing, incoming, internal. Slack is `max(1, fee / 100)` for fees over 100.
pub fn map_tx(t: &BdkTxView, now_ms: u64) -> Transaction {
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

    let (status, ts, confirmations) = match t.confirmation_time_s {
        // NOTE: any confirmed tx reports 1 confirmation, by design.
        Some(s) => (TransactionStatus::Confirmed, s * 1000, 1),
        None => (TransactionStatus::Pending, now_ms, 0),
    };
    let mut tx = Transaction::new(t.txid.clone(), CHAIN, direction, status, amount, fee, ts);
    tx.confirmations = confirmations;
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
    [desc.external.as_str(), desc.internal.as_str()]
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
    endpoints: EndpointResolver,
    client: Option<(String, AsyncClient<NoopSleeper>)>,
    backend: ChainBackend,
    #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
    electrum: Option<BitcoinElectrum>,
    needs_full_scan: bool,
    stop_gap: usize,
    tracker: TxTracker,
    last_list: Vec<Transaction>,
    last_balance: Balance,
    state: ServiceState,
    drafts: DraftBook<BitcoinDraft>,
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
        let stored = kv.get(CHANGESET_KEY).await?;
        let (wallet, persisted) = match stored {
            Some(bytes) => {
                let cs: ChangeSet = serde_json::from_slice(&bytes).map_err(Error::storage)?;
                let loaded = Wallet::load()
                    .descriptor(KeychainKind::External, Some(desc.external.clone()))
                    .descriptor(KeychainKind::Internal, Some(desc.internal.clone()))
                    .check_network(bitcoin_network(network))
                    .lookahead(LOOKAHEAD)
                    .load_wallet_no_persist(cs.clone());
                match loaded {
                    Ok(Some(w)) => (w, cs),
                    Ok(None) => (Self::create(&desc.external, &desc.internal, network)?, ChangeSet::default()),
                    // The store holds another wallet, for example the one the
                    // device had before a new wallet was created or imported:
                    // the key does not depend on the wallet. The state is a
                    // chain cache, so this wallet starts fresh, overwrites it
                    // below, and the first full scan rebuilds it.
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
            endpoints,
            client: None,
            backend: ChainBackend::Esplora,
            #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
            electrum: None,
            needs_full_scan: true,
            stop_gap: DEFAULT_STOP_GAP,
            tracker: TxTracker::new(),
            last_list: Vec::new(),
            last_balance: Balance::default(),
            state: ServiceState::default(),
            drafts: DraftBook::default(),
        };
        this.persist().await?;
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
        match BitcoinElectrum::connect(&url, config).await {
            Ok(c) => {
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

    /// Fetches a scan update through the configured backend.
    async fn fetch_update(&mut self, full: bool, start_s: u64) -> Result<bdk_wallet::Update> {
        #[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
        if let ChainBackend::Electrum(config) = self.backend.clone() {
            let client = self.electrum_client(&config, "bdk sync failed").await?;
            let result = if full {
                client.full_scan(self.wallet.start_full_scan_at(start_s).build(), self.stop_gap).await
            } else {
                client.sync(self.wallet.start_sync_with_revealed_spks_at(start_s).build()).await
            };
            return result.map_err(|e| self.electrum_err("bdk sync failed", e));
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
            let bytes = serde_json::to_vec(&self.persisted).map_err(Error::storage)?;
            self.kv.put(CHANGESET_KEY, bytes).await?;
        }
        Ok(())
    }

    fn refresh_cache(&mut self, now_ms: u64) {
        let mut mapped: Vec<Transaction> = tx_views(&self.wallet).iter().map(|v| map_tx(v, now_ms)).collect();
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
    /// NOTE: the platform enforces the sync timeout.
    pub async fn sync(&mut self) -> Result<SyncOutcome> {
        let t0 = self.clock.now_ms();
        let start_s = t0 / 1000;
        let full = self.needs_full_scan;
        let update = self.fetch_update(full, start_s).await?;
        self.endpoints.report_success(CHAIN);
        self.wallet.apply_update(update).map_err(|e| svc(format!("bdk sync failed: {e}")))?;
        self.persist().await?;
        if full {
            self.needs_full_scan = false;
        }
        let now = self.clock.now_ms();
        self.refresh_cache(now);
        let changed = self.tracker.diff(&self.last_list, now);
        let end = self.clock.now_ms();
        self.state = ServiceState { lifecycle: ServiceLifecycle::Connected, failure: None, last_sync_at_ms: Some(end) };
        Ok(SyncOutcome { chain: CHAIN, fetched: self.last_list.len(), changed, duration_ms: end.saturating_sub(t0) })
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
        self.sign_and_journal(psbt, request, amount, fee, kind, peg_order_id).await
    }

    /// Writes `psbt` to the journal as a `kind` operation, signs it, and
    /// records it `signed`, before anything goes out.
    async fn sign_and_journal(
        &mut self,
        psbt: Psbt,
        request: &SendRequest,
        amount: u64,
        fee: u64,
        kind: OperationKind,
        peg_order_id: Option<&str>,
    ) -> Result<SignedBitcoinSend> {
        let summary = OperationSummary {
            destination: request.destination.clone(),
            asset_id: None,
            amount_sat: request.amount_sat,
            fee_sat: fee,
        };
        let op = self.ops().begin(kind, summary).await?;
        if let Some(order_id) = peg_order_id {
            self.ops().attach(&op.local_id, None, Some(order_id.to_owned())).await?;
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
        self.sign_and_journal(psbt, &request, amount_sat, fee_sat, OperationKind::BtcSend, None).await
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
        let SignedBitcoinSend { op_id, txid, fee_sat: fee, request, tx, .. } = signed;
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
        // the journal keeps the inputs reserved meanwhile.
        self.wallet.apply_unconfirmed_txs([(tx.clone(), now / 1000)]);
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
        self.last_list.insert(0, mapped.clone());
        Ok(BroadcastResult { chain: CHAIN, tx_id: txid, transaction: mapped, fee_paid_sat: Some(fee) })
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
    use super::*;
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
        let t = map_tx(&view(0, 5_000, None, Some(1_700_000_000)), 9);
        assert_eq!(t.direction, TransactionDirection::Incoming);
        assert_eq!((t.amount_sat, t.fee_sat), (5_000, 0));
        assert_eq!((t.status, t.confirmations, t.timestamp_ms), (TransactionStatus::Confirmed, 1, 1_700_000_000_000));
        assert_eq!(t.source, Some(TransactionSource::Bdk));

        let t = map_tx(&view(10_000, 0, Some(200), None), 9);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::Outgoing, 10_000));
        assert_eq!((t.status, t.confirmations, t.timestamp_ms), (TransactionStatus::Pending, 0, 9));

        // Payment with change: sent 10_000, change 3_000, fee 200.
        let t = map_tx(&view(10_000, 3_000, Some(200), None), 9);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::Outgoing, 7_000));

        // Consolidation: change equals inputs minus fee.
        let t = map_tx(&view(10_000, 9_800, Some(200), None), 9);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::SelfTransfer, 200));
        // Slack: fee 5_000 -> slack 50.
        let t = map_tx(&view(100_000, 94_950, Some(5_000), None), 9);
        assert_eq!(t.direction, TransactionDirection::SelfTransfer);
        let t = map_tx(&view(100_000, 94_900, Some(5_000), None), 9);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::Outgoing, 5_100));

        // Received more than sent (payjoin-like).
        let t = map_tx(&view(1_000, 4_000, Some(100), None), 9);
        assert_eq!((t.direction, t.amount_sat), (TransactionDirection::Incoming, 3_000));

        let t = map_tx(&view(0, 0, None, None), 9);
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
        let foreign = block_on(kv.get(CHANGESET_KEY)).unwrap();

        connect(kv.clone());

        // The store now holds this wallet, so the next connect loads it as
        // it is.
        let own = block_on(kv.get(CHANGESET_KEY)).unwrap();
        assert_ne!(own, foreign);
        connect(kv.clone());
        assert_eq!(block_on(kv.get(CHANGESET_KEY)).unwrap(), own);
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
        let raw = block_on(kv.get(CHANGESET_KEY)).unwrap().unwrap();
        let cs: ChangeSet = serde_json::from_slice(&raw).unwrap();
        assert_eq!(cs.indexer.last_revealed.len(), 1);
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
        use super::*;
        use crate::store::operations::{At, OperationJournal, OperationState};
        use crate::testing::net::{Broadcast, FakeElectrum};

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
                block_on(journal(&s.kv).blocking(ChainId::Bitcoin)).unwrap().map(|o| o.local_id),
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
            assert!(block_on(journal(&s.kv).blocking(ChainId::Bitcoin)).unwrap().is_none());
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
