//! Wires the App wallets into the core feature traits.
//!
//! - [`LiquidPort`]: the Liquid wallet as PIX `AddressProvider` and SideSwap
//!   `SwapSigner`. Signing reads the mnemonic from the secure store.
//! - [`WalletPegPort`]: both wallets as the `PegWallet`.
//! - [`CrossChainWalletPort`]: the Liquid wallet as the payer of
//!   cross-chain transfers (SideShift).
//! - [`SideSwapState`]: one SideSwap connection shared by swaps and pegs,
//!   the peg tracker, and the event driver task.
//!
//! The ports hold a `Weak` reference to the app state, so a port stored
//! inside that state never keeps it alive.

// Trait impls return explicit futures so the MaybeSend bound stays visible.
#![allow(clippy::manual_async_fn)]

use std::future::Future;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex as StdMutex, Weak};

use futures::future::{select, Either};
use futures::pin_mut;
use mooze_core::sideswap::AcceptedQuote;
use mooze_core::adapters::{PegFunding, PegSigned};
use mooze_core::domain::{ChainId, LiquidUtxo, SendRequest, USDT_ASSET_ID};
use mooze_core::peg::{PegError, PegFundingQuote, PegTracker, PegWallet, SignedPegFunding};
use mooze_core::pix::AddressProvider;
use mooze_core::ports::{Clock, MaybeSend, Spawner, Timer};
use mooze_core::secret::SecretString;
use mooze_core::sideshift::{
    CrossChainWallet, DepositFee, Funding, PreparedDeposit, PreparedFunding, SwapAsset, SwapWallet,
};
use mooze_core::sideswap::{Notification, ReconnectPolicy, SwapService, SwapSigner};
use mooze_core::store::operations::{OperationJournal, OperationKind, OutgoingOperation, SendPurpose};
use mooze_core::wallet::bitcoin::PreparedBitcoinSend;
use mooze_core::{Error, Result};
use tokio::sync::{Mutex, MutexGuard, Notify};

use crate::convert::{
    sideswap_balance_event, sideswap_closed_event, sideswap_disconnected_event, sideswap_quote_event,
};
use crate::dto::{QuoteDto, SideSwapEventDto, SideSwapEventKind};

use crate::app::wallets::load_mnemonic;
use crate::app::Inner;
use crate::Platform;

fn gone() -> Error {
    Error::InvalidState("core closed".into())
}

fn not_connected(chain: ChainId) -> Error {
    Error::InvalidState(format!("{} wallet not connected", chain.as_str()))
}

/// Reads the mnemonic, mapping the facade error back to the core error.
async fn mnemonic<P: Platform>(inner: &Inner<P>) -> Result<SecretString> {
    load_mnemonic(inner).await.map_err(|e| Error::Credential(e.message))
}

// ───────────────────────────── Liquid port

/// The Liquid wallet as address source and swap signer.
pub struct LiquidPort<P: Platform> {
    inner: Weak<Inner<P>>,
}

impl<P: Platform> Clone for LiquidPort<P> {
    fn clone(&self) -> Self {
        Self { inner: self.inner.clone() }
    }
}

impl<P: Platform> LiquidPort<P> {
    pub(crate) fn new(inner: &Arc<Inner<P>>) -> Self {
        Self { inner: Arc::downgrade(inner) }
    }

    fn inner(&self) -> Result<Arc<Inner<P>>> {
        self.inner.upgrade().ok_or_else(gone)
    }

    async fn receive_address(&self) -> Result<String> {
        let inner = self.inner()?;
        let mut guard = inner.liquid.lock().await;
        let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        wallet.receive_address().await
    }
}

impl<P: Platform> AddressProvider for LiquidPort<P> {
    fn liquid_receive_address(&self) -> impl Future<Output = Result<String>> + MaybeSend {
        async move { self.receive_address().await }
    }
}

impl<P: Platform> SwapSigner for LiquidPort<P> {
    fn liquid_utxos(&self) -> impl Future<Output = Result<Vec<LiquidUtxo>>> + MaybeSend {
        async move {
            let inner = self.inner()?;
            let guard = inner.liquid.lock().await;
            guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?.utxos().await
        }
    }

    fn swap_address(&self) -> impl Future<Output = Result<String>> + MaybeSend {
        async move { self.receive_address().await }
    }

    fn sign_swap_pset_authorized(
        &self,
        pset_b64: &str,
        quote: &AcceptedQuote,
        authorize: &(dyn Fn() -> Result<()> + Send + Sync),
    ) -> impl Future<Output = Result<String>> + MaybeSend {
        let pset = pset_b64.to_owned();
        let quote = quote.clone();
        async move {
            let inner = self.inner()?;
            let mnemonic = mnemonic(&inner).await?;
            let guard = inner.liquid.lock().await;
            authorize()?;
            guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?.sign_swap_pset(&pset, &mnemonic, &quote)
        }
    }

    fn sign_swap_pset(&self, pset_b64: &str, quote: &AcceptedQuote) -> impl Future<Output = Result<String>> + MaybeSend {
        let pset = pset_b64.to_owned();
        let quote = quote.clone();
        async move {
            let inner = self.inner()?;
            let mnemonic = mnemonic(&inner).await?;
            let guard = inner.liquid.lock().await;
            guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?.sign_swap_pset(&pset, &mnemonic, &quote)
        }
    }

    fn journal_swap(
        &self,
        quote: &AcceptedQuote,
        signed_pset: &str,
    ) -> impl Future<Output = Result<Option<String>>> + MaybeSend {
        let signed = signed_pset.to_owned();
        let quote = quote.clone();
        async move {
            let inner = self.inner()?;
            let guard = inner.liquid.lock().await;
            let wallet = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
            Ok(Some(wallet.journal_swap(&quote, &signed).await?))
        }
    }

    fn journal_swap_outcome(
        &self,
        local_id: &str,
        submitted: std::result::Result<(), String>,
    ) -> impl Future<Output = ()> + MaybeSend {
        let local_id = local_id.to_owned();
        async move {
            let Ok(inner) = self.inner() else { return };
            let guard = inner.liquid.lock().await;
            if let Some(wallet) = guard.as_ref() {
                wallet.journal_swap_outcome(&local_id, submitted).await;
            }
        }
    }
}

// ───────────────────────────── peg wallet port

fn peg_error(e: Error) -> PegError {
    PegError::from_wallet(e)
}

/// Both wallets as the funding source of pegs. Port of `WalletPeg`.
pub struct WalletPegPort<P: Platform> {
    inner: Weak<Inner<P>>,
}

impl<P: Platform> WalletPegPort<P> {
    pub(crate) fn new(inner: &Arc<Inner<P>>) -> Self {
        Self { inner: Arc::downgrade(inner) }
    }

    fn inner(&self) -> std::result::Result<Arc<Inner<P>>, PegError> {
        self.inner.upgrade().ok_or_else(|| peg_error(gone()))
    }
}

impl<P: Platform> PegWallet for WalletPegPort<P> {
    type Handle = PegFunding;
    type Signed = PegSigned;

    fn liquid_payout_address(&self) -> impl Future<Output = std::result::Result<String, PegError>> + MaybeSend {
        async move {
            let inner = self.inner()?;
            let mut guard = inner.liquid.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| peg_error(not_connected(ChainId::Liquid)))?;
            wallet.receive_address().await.map_err(peg_error)
        }
    }

    fn bitcoin_payout_address(&self) -> impl Future<Output = std::result::Result<String, PegError>> + MaybeSend {
        async move {
            let inner = self.inner()?;
            let mut guard = inner.bitcoin.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| peg_error(not_connected(ChainId::Bitcoin)))?;
            let r = wallet.next_receive_address(None, None).await.map_err(peg_error)?;
            r.address.ok_or_else(|| PegError::WalletFailure("wallet returned no address".into()))
        }
    }

    fn quote_bitcoin_funding(
        &self,
        destination: &str,
        amount_sat: u64,
        fee_rate_sat_per_vbyte: Option<u32>,
        drain: bool,
    ) -> impl Future<Output = std::result::Result<PegFundingQuote<PegFunding>, PegError>> + MaybeSend {
        let destination = destination.to_owned();
        async move {
            let inner = self.inner()?;
            let mut guard = inner.bitcoin.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| peg_error(not_connected(ChainId::Bitcoin)))?;
            // BDK rejects addresses of other networks, so a Liquid
            // destination fails here instead of burning funds.
            let prepared = wallet
                .prepare_send(&destination, amount_sat, drain, fee_rate_sat_per_vbyte.map(u64::from))
                .await
                .map_err(peg_error)?;
            Ok(PegFundingQuote {
                amount_sat: prepared.amount_sat,
                network_fee_sat: prepared.network_fee_sat,
                handle: PegFunding::Bitcoin(prepared),
            })
        }
    }

    fn quote_liquid_funding(
        &self,
        destination: &str,
        amount_sat: u64,
        fee_rate_sat_per_vb: Option<f64>,
        drain: bool,
    ) -> impl Future<Output = std::result::Result<PegFundingQuote<PegFunding>, PegError>> + MaybeSend {
        let destination = destination.to_owned();
        async move {
            let inner = self.inner()?;
            let mut guard = inner.liquid.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| peg_error(not_connected(ChainId::Liquid)))?;
            let draft = wallet
                .build_lbtc_send(&destination, amount_sat, fee_rate_sat_per_vb, drain)
                .await
                .map_err(peg_error)?;
            Ok(PegFundingQuote {
                amount_sat: draft.amount_sat,
                network_fee_sat: draft.fee_sat,
                handle: PegFunding::Liquid(draft),
            })
        }
    }

    fn sign_bitcoin_funding(
        &self,
        order_id: &str,
        quote: PegFundingQuote<PegFunding>,
    ) -> impl Future<Output = std::result::Result<SignedPegFunding<PegSigned>, PegError>> + MaybeSend {
        let order_id = order_id.to_owned();
        async move {
            let PegFunding::Bitcoin(prepared) = quote.handle else {
                return Err(PegError::WalletFailure("expected a Bitcoin funding handle".into()));
            };
            let inner = self.inner()?;
            let mut guard = inner.bitcoin.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| peg_error(not_connected(ChainId::Bitcoin)))?;
            let signed = wallet.sign_peg_funding(&prepared, &order_id).await.map_err(peg_error)?;
            let (txid, amount_sat, network_fee_sat) = (signed.txid.clone(), signed.amount_sat, signed.fee_sat);
            Ok(SignedPegFunding { signed: PegSigned::Bitcoin(signed), txid, amount_sat, network_fee_sat })
        }
    }

    fn sign_liquid_funding(
        &self,
        order_id: &str,
        quote: PegFundingQuote<PegFunding>,
    ) -> impl Future<Output = std::result::Result<SignedPegFunding<PegSigned>, PegError>> + MaybeSend {
        let order_id = order_id.to_owned();
        async move {
            let PegFunding::Liquid(draft) = quote.handle else {
                return Err(PegError::WalletFailure("expected a Liquid funding handle".into()));
            };
            let inner = self.inner()?;
            let mnemonic = mnemonic(&inner).await.map_err(peg_error)?;
            let mut guard = inner.liquid.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| peg_error(not_connected(ChainId::Liquid)))?;
            let signed = wallet.sign_peg_funding(&draft, &mnemonic, &order_id).await.map_err(peg_error)?;
            let (txid, amount_sat, network_fee_sat) = (signed.txid.clone(), signed.amount_sat, signed.fee_sat);
            Ok(SignedPegFunding { signed: PegSigned::Liquid(signed), txid, amount_sat, network_fee_sat })
        }
    }

    fn broadcast_funding(
        &self,
        signed: SignedPegFunding<PegSigned>,
    ) -> impl Future<Output = std::result::Result<String, PegError>> + MaybeSend {
        async move {
            let inner = self.inner()?;
            match signed.signed {
                PegSigned::Bitcoin(s) => {
                    let mut guard = inner.bitcoin.lock().await;
                    let wallet = guard.as_mut().ok_or_else(|| peg_error(not_connected(ChainId::Bitcoin)))?;
                    Ok(wallet.submit_journaled(s).await.map_err(peg_error)?.tx_id)
                }
                PegSigned::Liquid(s) => {
                    let mut guard = inner.liquid.lock().await;
                    let wallet = guard.as_mut().ok_or_else(|| peg_error(not_connected(ChainId::Liquid)))?;
                    wallet.submit_journaled(s).await.map_err(peg_error)
                }
            }
        }
    }

    fn abandon_funding(
        &self,
        signed: SignedPegFunding<PegSigned>,
        reason: &str,
    ) -> impl Future<Output = ()> + MaybeSend {
        let reason = reason.to_owned();
        async move {
            let Ok(inner) = self.inner() else { return };
            // Best effort: a record left signed reads as unknown at the next
            // start, and the reconciler frees its coins on proof.
            match signed.signed {
                PegSigned::Bitcoin(s) => {
                    if let Some(wallet) = inner.bitcoin.lock().await.as_ref() {
                        let _ = wallet.abandon_journaled(s, &reason).await;
                    }
                }
                PegSigned::Liquid(s) => {
                    if let Some(wallet) = inner.liquid.lock().await.as_ref() {
                        let _ = wallet.abandon_journaled(s, &reason).await;
                    }
                }
            }
        }
    }
}

// ───────────────────────────── cross-chain wallet port

/// The Liquid wallet as the payer of cross-chain transfers. Pays USDT;
/// signing reads the mnemonic from the secure store.
pub struct CrossChainWalletPort<P: Platform> {
    inner: Weak<Inner<P>>,
}

impl<P: Platform> CrossChainWalletPort<P> {
    pub(crate) fn new(inner: &Arc<Inner<P>>) -> Self {
        Self { inner: Arc::downgrade(inner) }
    }

    fn inner(&self) -> Result<Arc<Inner<P>>> {
        self.inner.upgrade().ok_or_else(gone)
    }
}

/// A send of `units` USDT to `destination`.
fn usdt_send(destination: &str, units: u64) -> SendRequest {
    let mut request = SendRequest::new(ChainId::Liquid, destination, units);
    request.asset_id = Some(USDT_ASSET_ID.to_owned());
    request
}

/// The newest journal record of a cross-chain deposit to `destination`
/// that started at or after `since_ms`. A shift has its own deposit
/// address, so this is the send of that shift.
pub(crate) async fn cross_chain_op<P: Platform>(
    inner: &Inner<P>,
    destination: &str,
    since_ms: u64,
) -> Option<OutgoingOperation> {
    sideshift_deposit_op(inner, OperationKind::LiquidSend, destination, since_ms).await
}

/// The newest journal record of a SideShift deposit of `kind` (a Bitcoin
/// or a Liquid send) to `destination`, started at or after `since_ms`.
async fn sideshift_deposit_op<P: Platform>(
    inner: &Inner<P>,
    kind: OperationKind,
    destination: &str,
    since_ms: u64,
) -> Option<OutgoingOperation> {
    let journal = OperationJournal::new(inner.platform.kv(), inner.platform.clock());
    let ops = journal.list().await.ok()?;
    ops.into_iter().rev().find(|op| {
        op.kind == kind
            && op.purpose == Some(SendPurpose::CrossChain)
            && op.summary.destination == destination
            && op.created_at_ms >= since_ms
    })
}

/// What a broadcast of a SideShift deposit left: the txid, from the journal
/// when the broadcast got no answer. `Err` only when nothing went out.
fn deposit_funding<T>(
    sent: Result<T>,
    txid: impl FnOnce(&T) -> String,
    op: Option<OutgoingOperation>,
) -> Result<Funding> {
    match sent {
        Ok(result) => Ok(Funding { txid: Some(txid(&result)), op_id: op.map(|o| o.local_id), outcome_unknown: false }),
        Err(Error::SubmissionUnknown { .. }) => Ok(Funding {
            txid: op.as_ref().and_then(|o| o.txid.clone()),
            op_id: op.map(|o| o.local_id),
            outcome_unknown: true,
        }),
        // Signed, and the journal cannot tell whether it went out: never
        // read as "not sent".
        Err(e) => match op.filter(|o| o.state.outcome_unknown()) {
            Some(o) => Ok(Funding { txid: o.txid, op_id: Some(o.local_id), outcome_unknown: true }),
            None => Err(e),
        },
    }
}

impl<P: Platform> CrossChainWallet for CrossChainWalletPort<P> {
    fn own_address(&self) -> impl Future<Output = Result<String>> + MaybeSend {
        async move {
            let inner = self.inner()?;
            let mut guard = inner.liquid.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
            wallet.receive_address().await
        }
    }

    fn estimate_usdt_fee(&self, destination: &str, units: u64) -> impl Future<Output = Result<u64>> + MaybeSend {
        let request = usdt_send(destination, units);
        async move {
            let inner = self.inner()?;
            let mut guard = inner.liquid.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
            Ok(wallet.estimate_fee(&request).await?.absolute_fee_sat)
        }
    }

    fn prepare_usdt_send(
        &self,
        destination: &str,
        units: u64,
    ) -> impl Future<Output = Result<PreparedFunding>> + MaybeSend {
        let request = usdt_send(destination, units);
        async move {
            let inner = self.inner()?;
            let mut guard = inner.liquid.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
            let draft = wallet.prepare_draft(&request).await?;
            Ok(PreparedFunding { draft_id: draft.draft_id, amount_units: draft.amount_sat, fee_sat: draft.fee_sat })
        }
    }

    fn fund(&self, draft_id: &str, destination: &str) -> impl Future<Output = Result<Funding>> + MaybeSend {
        let draft_id = draft_id.to_owned();
        let destination = destination.to_owned();
        async move {
            let inner = self.inner()?;
            let mnemonic = mnemonic(&inner).await?;
            let started = inner.platform.clock().now_ms();
            let sent = {
                let mut guard = inner.liquid.lock().await;
                let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
                wallet.send_draft(&draft_id, &mnemonic, SendPurpose::CrossChain).await
            };
            // The journal knows the txid even when the broadcast got no answer.
            let op = cross_chain_op(&inner, &destination, started).await;
            deposit_funding(sent, |r| r.tx_id.clone(), op)
        }
    }
}

// ───────────────────────────── swap wallet port

/// The Bitcoin and Liquid wallets as the two sides of a SideShift swap.
/// BTC leaves the Bitcoin wallet; USDT and DePix leave the Liquid wallet,
/// paying the fee in L-BTC, or in the asset through a SideSwap PayJoin when
/// the wallet has too little L-BTC.
pub struct SwapWalletPort<P: Platform> {
    inner: Weak<Inner<P>>,
    /// The app's SideSwap key, for a PayJoin.
    sideswap_api_key: Option<String>,
}

impl<P: Platform> SwapWalletPort<P> {
    pub(crate) fn new(inner: &Arc<Inner<P>>, sideswap_api_key: Option<String>) -> Self {
        Self { inner: Arc::downgrade(inner), sideswap_api_key }
    }

    fn inner(&self) -> Result<Arc<Inner<P>>> {
        self.inner.upgrade().ok_or_else(gone)
    }
}

/// A send of `units` of the Liquid `asset` to `destination`.
fn liquid_asset_send(asset: SwapAsset, destination: &str, units: u64, drain: bool) -> SendRequest {
    let mut request = SendRequest::new(ChainId::Liquid, destination, units);
    request.asset_id = Some(asset.asset_id().to_owned());
    request.drain = drain;
    request
}

/// An address of the Bitcoin wallet, fresh.
async fn bitcoin_address<P: Platform>(inner: &Inner<P>) -> Result<String> {
    let mut guard = inner.bitcoin.lock().await;
    let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
    wallet.next_unused_address().await.map(|a| a.address)
}

/// The last unused confidential address of the Liquid wallet.
async fn liquid_address<P: Platform>(inner: &Inner<P>) -> Result<String> {
    let mut guard = inner.liquid.lock().await;
    let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
    wallet.receive_address().await
}

impl<P: Platform> SwapWalletPort<P> {
    async fn address(&self, asset: SwapAsset) -> Result<String> {
        let inner = self.inner()?;
        match asset {
            SwapAsset::Btc => bitcoin_address(&inner).await,
            SwapAsset::Usdt | SwapAsset::Depix => liquid_address(&inner).await,
        }
    }

    /// A Liquid draft of `request`: an ordinary one paid in L-BTC, or a
    /// PayJoin when the wallet has too little L-BTC for the fee.
    async fn liquid_draft(&self, request: &SendRequest) -> Result<mooze_core::domain::SendDraft> {
        let inner = self.inner()?;
        let ordinary = {
            let mut guard = inner.liquid.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
            wallet.prepare_draft(request).await
        };
        match ordinary {
            Err(Error::InsufficientFeeAsset { .. }) => {
                crate::app::payjoin::prepare_payjoin_draft(&inner, request, self.sideswap_api_key.clone()).await
            }
            other => other,
        }
    }
}

fn liquid_fee(draft: &mooze_core::domain::SendDraft) -> DepositFee {
    match draft.asset_fee_sat {
        Some(asset_fee) => {
            DepositFee { network_fee_sat: 0, asset_fee_units: Some(asset_fee), fee_rate_sat_per_vbyte: None }
        }
        None => DepositFee { network_fee_sat: draft.fee_sat, asset_fee_units: None, fee_rate_sat_per_vbyte: None },
    }
}

impl<P: Platform> SwapWallet for SwapWalletPort<P> {
    fn settle_address(&self, asset: SwapAsset) -> impl Future<Output = Result<String>> + MaybeSend {
        self.address(asset)
    }

    fn refund_address(&self, asset: SwapAsset) -> impl Future<Output = Result<String>> + MaybeSend {
        self.address(asset)
    }

    fn deposit_fee_rate(&self) -> impl Future<Output = Result<u64>> + MaybeSend {
        async move {
            let inner = self.inner()?;
            let mut guard = inner.bitcoin.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
            Ok(wallet.fee_estimates().await?.fast_fee_sat_per_vbyte)
        }
    }

    fn max_deposit(&self, asset: SwapAsset, rate: Option<u64>) -> impl Future<Output = Result<u64>> + MaybeSend {
        async move {
            let inner = self.inner()?;
            match asset {
                SwapAsset::Btc => {
                    let own = bitcoin_address(&inner).await?;
                    let mut guard = inner.bitcoin.lock().await;
                    let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
                    Ok(wallet.prepare_send(&own, 0, true, rate).await?.amount_sat)
                }
                SwapAsset::Usdt | SwapAsset::Depix => {
                    let own = liquid_address(&inner).await?;
                    Ok(self.liquid_draft(&liquid_asset_send(asset, &own, 0, true)).await?.amount_sat)
                }
            }
        }
    }

    fn estimate_deposit(
        &self,
        asset: SwapAsset,
        units: u64,
        rate: Option<u64>,
    ) -> impl Future<Output = Result<DepositFee>> + MaybeSend {
        async move {
            let inner = self.inner()?;
            match asset {
                SwapAsset::Btc => {
                    let own = bitcoin_address(&inner).await?;
                    let mut guard = inner.bitcoin.lock().await;
                    let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
                    let prepared = wallet.prepare_send(&own, units, false, rate).await?;
                    Ok(DepositFee {
                        network_fee_sat: prepared.network_fee_sat,
                        asset_fee_units: None,
                        fee_rate_sat_per_vbyte: rate,
                    })
                }
                SwapAsset::Usdt | SwapAsset::Depix => {
                    let own = liquid_address(&inner).await?;
                    Ok(liquid_fee(&self.liquid_draft(&liquid_asset_send(asset, &own, units, false)).await?))
                }
            }
        }
    }

    fn prepare_deposit(
        &self,
        asset: SwapAsset,
        destination: &str,
        units: u64,
        rate: Option<u64>,
    ) -> impl Future<Output = Result<PreparedDeposit>> + MaybeSend {
        let destination = destination.to_owned();
        async move {
            let inner = self.inner()?;
            match asset {
                SwapAsset::Btc => {
                    let mut guard = inner.bitcoin.lock().await;
                    let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
                    // BDK rejects addresses of other networks.
                    let prepared = wallet.prepare_send(&destination, units, false, rate).await?;
                    let fee = DepositFee {
                        network_fee_sat: prepared.network_fee_sat,
                        asset_fee_units: None,
                        fee_rate_sat_per_vbyte: rate,
                    };
                    Ok(PreparedDeposit { asset, draft_id: None, destination, amount_units: prepared.amount_sat, fee })
                }
                SwapAsset::Usdt | SwapAsset::Depix => {
                    let draft = self.liquid_draft(&liquid_asset_send(asset, &destination, units, false)).await?;
                    Ok(PreparedDeposit {
                        asset,
                        fee: liquid_fee(&draft),
                        amount_units: draft.amount_sat,
                        draft_id: Some(draft.draft_id),
                        destination,
                    })
                }
            }
        }
    }

    fn fund_deposit(&self, deposit: PreparedDeposit) -> impl Future<Output = Result<Funding>> + MaybeSend {
        async move {
            let inner = self.inner()?;
            let started = inner.platform.clock().now_ms();
            match deposit.asset {
                SwapAsset::Btc => {
                    let prepared = PreparedBitcoinSend {
                        destination: deposit.destination.clone(),
                        amount_sat: deposit.amount_units,
                        network_fee_sat: deposit.fee.network_fee_sat,
                        drain: false,
                        fee_rate_sat_per_vbyte: deposit.fee.fee_rate_sat_per_vbyte,
                    };
                    let sent = {
                        let mut guard = inner.bitcoin.lock().await;
                        let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
                        match wallet.sign_sideshift_deposit(&prepared).await {
                            Ok(signed) => wallet.submit_journaled(signed).await,
                            Err(e) => Err(e),
                        }
                    };
                    let op = sideshift_deposit_op(&inner, OperationKind::BtcSend, &deposit.destination, started).await;
                    deposit_funding(sent, |r| r.tx_id.clone(), op)
                }
                SwapAsset::Usdt | SwapAsset::Depix => {
                    let draft_id =
                        deposit.draft_id.ok_or_else(|| Error::invalid("a Liquid deposit needs its draft"))?;
                    let mnemonic = mnemonic(&inner).await?;
                    let payjoin = {
                        let guard = inner.liquid.lock().await;
                        let wallet = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
                        wallet.is_payjoin_draft(&draft_id)
                    };
                    let sent = if payjoin {
                        crate::app::payjoin::confirm_payjoin(&inner, &draft_id, &mnemonic, SendPurpose::CrossChain)
                            .await
                    } else {
                        let mut guard = inner.liquid.lock().await;
                        let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
                        wallet.send_draft(&draft_id, &mnemonic, SendPurpose::CrossChain).await
                    };
                    let op = cross_chain_op(&inner, &deposit.destination, started).await;
                    deposit_funding(sent, |r| r.tx_id.clone(), op)
                }
            }
        }
    }
}

// ───────────────────────────── SideSwap state and driver

pub(crate) type Swap<P> = SwapService<<P as Platform>::Ws, LiquidPort<P>>;

/// How often the driver checks the quote timeout and yields the lock.
const DRIVER_TICK_MS: u64 = 500;

/// Receives driver events. Returns false when no receiver is left, which
/// stops the driver.
#[cfg(not(target_arch = "wasm32"))]
pub(crate) type Emit = Arc<dyn Fn(SideSwapEventDto) -> bool + Send + Sync>;
/// Receives driver events. Returns false when no receiver is left, which
/// stops the driver.
#[cfg(target_arch = "wasm32")]
pub(crate) type Emit = Arc<dyn Fn(SideSwapEventDto) -> bool>;

/// Control block of one driver task.
#[derive(Default)]
pub(crate) struct DriverCtl {
    cancelled: AtomicBool,
    /// Wakes the driver: a command wants the session lock, or a cancel.
    wake: Notify,
}

impl DriverCtl {
    fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::SeqCst)
    }

    pub(crate) fn cancel(&self) {
        self.cancelled.store(true, Ordering::SeqCst);
        self.wake.notify_one();
    }

    /// Waits up to `ms`, or less if woken. Returns true when cancelled.
    async fn pause(&self, timer: &dyn Timer, ms: u64) -> bool {
        let sleep = timer.sleep(ms);
        let woken = self.wake.notified();
        pin_mut!(sleep, woken);
        let _ = select(sleep, woken).await;
        self.is_cancelled()
    }
}

/// SideSwap connection, peg tracker and event driver of one app.
pub(crate) struct SideSwapState<P: Platform> {
    /// Swap service over the client. `None` until `sideswap_connect`.
    session: Mutex<Option<Swap<P>>>,
    /// Tracked pegs. Lock after `session` when both are needed.
    pub(crate) pegs: Mutex<PegTracker>,
    driver: StdMutex<Option<Arc<DriverCtl>>>,
}

impl<P: Platform> Default for SideSwapState<P> {
    fn default() -> Self {
        Self { session: Mutex::new(None), pegs: Mutex::new(PegTracker::default()), driver: StdMutex::new(None) }
    }
}

impl<P: Platform> SideSwapState<P> {
    fn driver(&self) -> Option<Arc<DriverCtl>> {
        self.driver.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    /// Locks the session for a command. Wakes the driver first, so it
    /// releases the lock instead of waiting for the next frame.
    pub(crate) async fn lock(&self) -> MutexGuard<'_, Option<Swap<P>>> {
        if let Some(ctl) = self.driver() {
            ctl.wake.notify_one();
        }
        self.session.lock().await
    }

    /// True while a driver task runs.
    pub(crate) fn driver_running(&self) -> bool {
        self.driver().is_some_and(|c| !c.is_cancelled())
    }

    /// Stops the driver task, if any. Its event stream then ends.
    pub(crate) fn stop_driver(&self) {
        if let Some(ctl) = self.driver.lock().unwrap_or_else(|e| e.into_inner()).take() {
            ctl.cancel();
        }
    }

    /// Replaces the driver task.
    pub(crate) fn start_driver(
        self: &Arc<Self>,
        spawner: &dyn Spawner,
        timer: Arc<dyn Timer>,
        clock: Arc<dyn Clock>,
        emit: Emit,
    ) {
        let ctl = Arc::new(DriverCtl::default());
        if let Some(old) = self.driver.lock().unwrap_or_else(|e| e.into_inner()).replace(ctl.clone()) {
            old.cancel();
        }
        let state = self.clone();
        spawner.spawn(Box::pin(async move {
            drive(&state, &ctl, timer.as_ref(), clock.as_ref(), &emit).await;
            ctl.cancelled.store(true, Ordering::SeqCst);
            // `closed` ends this driver's stream. A replaced driver stays
            // silent: its successor owns the subscribers now, and the host
            // already closed the old stream itself.
            let current = state.driver();
            if current.is_none_or(|c| Arc::ptr_eq(&c, &ctl)) {
                let _ = emit(sideswap_closed_event());
            }
        }));
    }
}

/// What one driver step produced.
enum Step {
    /// No session: nothing to read.
    Idle,
    /// Woken by a command, a cancel or the tick.
    Woken,
    Quote(Result<mooze_core::sideswap::QuoteResponse>),
    Note(Result<Notification>),
}

/// Reads server pushes and emits them until cancelled or the receiver is gone.
///
/// Holds the session lock only while it waits for a frame, racing a wake-up
/// from commands and a tick. Frames are read with a cancel-safe receive, so
/// dropping the read loses nothing. Transport errors emit `disconnected` and
/// back off with the reconnect policy; the next read reconnects and logs in.
async fn drive<P: Platform>(
    state: &SideSwapState<P>,
    ctl: &DriverCtl,
    timer: &dyn Timer,
    clock: &dyn Clock,
    emit: &Emit,
) {
    let policy = ReconnectPolicy::default();
    let mut attempt: u32 = 0;
    while !ctl.is_cancelled() {
        let step = {
            let mut guard = state.session.lock().await;
            match guard.as_mut() {
                None => Step::Idle,
                Some(swap) => {
                    let mut ready: Vec<SideSwapEventDto> =
                        swap.drain_quotes().into_iter().map(|q| sideswap_quote_event(QuoteDto::from(&q))).collect();
                    if let Some(t) = swap.poll_quote_timeout(clock.now_ms()) {
                        ready.push(sideswap_quote_event(QuoteDto::from(&t)));
                    }
                    if !ready.is_empty() {
                        drop(guard);
                        for e in ready {
                            if !emit(e) {
                                return;
                            }
                        }
                        continue;
                    }
                    let active = swap.active().is_some();
                    let read = async move {
                        if active {
                            Step::Quote(swap.next_quote().await)
                        } else {
                            Step::Note(swap.client_mut().next_event().await)
                        }
                    };
                    let woken = ctl.pause(timer, DRIVER_TICK_MS);
                    pin_mut!(read, woken);
                    match select(read, woken).await {
                        Either::Left((step, _)) => step,
                        Either::Right(_) => Step::Woken,
                    }
                }
            }
        };
        let failed = match step {
            Step::Idle => {
                if ctl.pause(timer, DRIVER_TICK_MS).await {
                    return;
                }
                continue;
            }
            Step::Woken => {
                // Let the waiting command take the (fair) lock first.
                timer.sleep(0).await;
                continue;
            }
            Step::Quote(Ok(q)) => {
                attempt = 0;
                if !emit(sideswap_quote_event(QuoteDto::from(&q))) {
                    return;
                }
                continue;
            }
            Step::Note(Ok(n)) => {
                attempt = 0;
                let event = match n {
                    Notification::PegInWalletBalance(sat) => {
                        Some(sideswap_balance_event(SideSwapEventKind::PegInWalletBalance, sat))
                    }
                    Notification::PegOutWalletBalance(sat) => {
                        Some(sideswap_balance_event(SideSwapEventKind::PegOutWalletBalance, sat))
                    }
                    _ => None,
                };
                if let Some(e) = event {
                    if !emit(e) {
                        return;
                    }
                }
                continue;
            }
            // A quiet socket is not an error: the receive timed out.
            Step::Quote(Err(Error::Timeout(_))) | Step::Note(Err(Error::Timeout(_))) => continue,
            Step::Quote(Err(e)) | Step::Note(Err(e)) => e,
        };
        if !emit(sideswap_disconnected_event(failed.to_string())) {
            return;
        }
        attempt += 1;
        let Some(delay) = policy.next_delay_ms(attempt) else {
            // Reconnect budget spent: the stream ends with `closed`.
            return;
        };
        let deadline = clock.now_ms() + delay;
        loop {
            let now = clock.now_ms();
            if now >= deadline {
                break;
            }
            if ctl.pause(timer, deadline - now).await {
                return;
            }
            // Woken by a command: wait for it, then keep backing off.
            timer.sleep(0).await;
        }
    }
}
