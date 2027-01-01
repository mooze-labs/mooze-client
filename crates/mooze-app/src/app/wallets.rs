//! Bitcoin and Liquid wallet methods. Port of the bridge wallet calls.
//!
//! The Liquid signing methods read the mnemonic from the secure store,
//! so no host ever passes it across the boundary. They check the wallet
//! first, so a missing wallet reports `InvalidState` before any credential
//! error.

use std::future::Future;
use std::sync::{Arc, Mutex, PoisonError};

use futures::future::{select, Either};
use futures::pin_mut;
use mooze_core::domain::{ChainId, WalletCredentials};
use mooze_core::ports::Timer;
use mooze_core::secret::SecretString;
use mooze_core::store::operations::SendPurpose;
use mooze_core::store::CredentialStore;
use mooze_core::wallet::{BitcoinWallet, LiquidWallet, ScanProgress};

use super::{not_connected, App, Inner};
use crate::convert::send_request;
use crate::dto::*;
use crate::runtime::sync_loop::Cancel;
use crate::{AppError, ErrorCode, Platform, Result};

/// Longest a sync waits, for the wallet and for its server together, when
/// the host gives no limit. Dart allows a sync as long
/// (`defaultSyncTimeout`). It also bounds the syncs the Liquid wallet runs
/// itself before a build.
pub const DEFAULT_SYNC_TIMEOUT_MS: u64 = 60_000;

/// Runs `work` unless `stop` resolves first, then returns `None`.
async fn unless_stopped<T>(work: impl Future<Output = T>, stop: impl Future<Output = ()>) -> Option<T> {
    pin_mut!(work, stop);
    match select(work, stop).await {
        Either::Left((value, _)) => Some(value),
        Either::Right(((), _)) => None,
    }
}

/// The scans of one chain. Kept out of the wallet, whose lock a scan holds
/// to its end.
#[derive(Default)]
pub(crate) struct Scans {
    /// How far the first one is.
    progress: ScanProgress,
    /// Stops the scans of the wallet connected now.
    stop: Mutex<Arc<Cancel>>,
}

impl Scans {
    fn stop(&self) -> Arc<Cancel> {
        self.stop.lock().unwrap_or_else(PoisonError::into_inner).clone()
    }

    /// Ends the scan that runs: its wallet goes away. A first one could hold
    /// it for minutes.
    fn give_up(&self) {
        self.stop().cancel();
    }

    /// Lets the next wallet scan. Call it with the wallet locked, so no scan
    /// of the previous one sees it.
    fn renew(&self) {
        *self.stop.lock().unwrap_or_else(PoisonError::into_inner) = Arc::default();
    }

    /// Resolves when a scan that runs must stop. `limit` bounds it, except
    /// the first one, which reads the whole history: that one goes on while
    /// the server answers at least once every `ms`.
    async fn must_stop(&self, first: bool, timer: Arc<dyn Timer>, ms: u64, limit: impl Future<Output = ()>) {
        let stop = self.stop();
        let given_up = stop.cancelled();
        let out_of_time = async {
            if first {
                self.progress.stalled(timer, ms).await
            } else {
                limit.await
            }
        };
        pin_mut!(given_up, out_of_time);
        select(given_up, out_of_time).await;
    }
}

fn sync_timeout(chain: ChainId, ms: u64) -> AppError {
    AppError::new(ErrorCode::Timeout, format!("{} sync exceeded {ms} ms waiting for the wallet", chain.as_str()))
}

/// Mnemonic from the secure store (`mnemonic_mainWallet`), zeroed on drop.
pub(crate) async fn load_mnemonic<P: Platform>(inner: &Inner<P>) -> Result<SecretString> {
    let credentials = CredentialStore::new(inner.platform.secure(), inner.network).load().await?;
    if credentials.is_absent() {
        return Err(AppError::new(ErrorCode::Credential, "no mnemonic in the secure store"));
    }
    Ok(credentials.mnemonic)
}

impl<P: Platform> App<P> {
    pub async fn wallet_activity(&self) -> Result<Vec<WalletActivityDto>> {
        let mut rows = {
            let guard = self.inner.bitcoin.lock().await;
            let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
            let (views, tip) = w.activity_views();
            views.iter().map(|v| crate::activity::bitcoin_activity(v, tip)).collect::<Vec<_>>()
        };
        {
            let guard = self.inner.liquid.lock().await;
            let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
            let (views, tip) = w.activity_views()?;
            let policy = mooze_core::wallet::descriptors::liquid_policy_asset(self.inner.network);
            rows.extend(views.iter().map(|v| crate::activity::liquid_activity(v, tip, policy)));
        }
        rows.sort_by(|a, b| b.timestamp_ms.cmp(&a.timestamp_ms).then(a.id.cmp(&b.id)));
        Ok(rows)
    }
    /// Resolve the amount and fee without signing; Max uses the chain builder.
    pub async fn prepare_desktop_send(&self, chain: ChainDto, request: SendRequestDto) -> Result<(u64, u64)> {
        if chain == ChainDto::Bitcoin {
            let mut guard = self.inner.bitcoin.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
            Ok(wallet.prepare_exact_send(&send_request(&request, ChainId::Bitcoin)).await?)
        } else if chain == ChainDto::Liquid {
            let mut guard = self.inner.liquid.lock().await;
            let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
            let draft = wallet.build_send(&send_request(&request, ChainId::Liquid)).await?;
            Ok((draft.amount_sat, draft.fee_sat))
        } else {
            Err(AppError::new(ErrorCode::InvalidState, "unsupported chain"))
        }
    }
    pub async fn desktop_fee_rates(&self) -> Result<Vec<f64>> {
        let mut guard = self.inner.bitcoin.lock().await;
        let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        let estimates = wallet.fee_estimates().await?;
        Ok(desktop_live_rates(&estimates.fee_by_block_target))
    }
    /// Exact string amounts for new hosts; legacy balance DTOs remain unchanged.
    pub async fn wallet_holdings(&self) -> Result<Vec<HoldingDto>> {
        let network = match self.inner.network {
            mooze_core::domain::AppNetwork::Mainnet => NetworkDto::Mainnet,
            mooze_core::domain::AppNetwork::Testnet => NetworkDto::Testnet,
            mooze_core::domain::AppNetwork::Regtest => NetworkDto::Regtest,
        };
        let mut balances = self.bitcoin_balance().await?.assets;
        balances.extend(self.liquid_balance().await?.assets);
        let rows: Vec<_> = balances.iter().map(|b| crate::assets::holding_for_network(network, b)).collect();
        let keys = crate::assets::approved_assets(network).into_iter().map(|m| m.key).chain(
            self.wallet_activity()
                .await?
                .into_iter()
                .flat_map(|row| row.movements.into_iter().map(|movement| movement.asset)),
        );
        Ok(crate::assets::include_historical_assets_for_network(network, rows, keys))
    }

    // ───────────────────────────── bitcoin

    /// Loads or creates the Bitcoin wallet for `mnemonic`. The string
    /// becomes the zeroed-on-drop secret as is, without a copy.
    pub async fn bitcoin_connect(&self, mnemonic: String) -> Result<()> {
        let inner = &self.inner;
        let creds = WalletCredentials { mnemonic: mnemonic.into(), network: inner.network };
        let mut wallet =
            BitcoinWallet::connect(&creds, inner.platform.kv(), inner.platform.clock(), inner.endpoints.clone())
                .await?;
        if inner.backend.is_electrum() {
            wallet.set_backend(inner.backend.clone(), inner.endpoints.clone())?;
        }
        wallet.set_progress(inner.bitcoin_scans.progress.clone());
        inner.bitcoin_scans.give_up();
        let mut guard = inner.bitcoin.lock().await;
        inner.bitcoin_scans.renew();
        *guard = Some(wallet);
        Ok(())
    }

    /// Drops the Bitcoin wallet, and stops its sync. Idempotent.
    pub async fn bitcoin_disconnect(&self) -> Result<()> {
        self.inner.bitcoin_scans.give_up();
        *self.inner.bitcoin.lock().await = None;
        Ok(())
    }

    /// Syncs the Bitcoin wallet within `timeout_ms` (default
    /// [`DEFAULT_SYNC_TIMEOUT_MS`]), the wait for a busy wallet included.
    /// A sync out of time fails with `Timeout`, leaves the wallet as it was
    /// and frees it, so a send waiting for it goes on.
    ///
    /// The first sync of a wallet reads its whole history, which takes
    /// minutes when it is long. It goes on while the server answers, and is
    /// out of time once it leaves the wallet without an answer for
    /// `timeout_ms`. See [`Self::sync_progress`].
    pub async fn bitcoin_sync(&self, timeout_ms: Option<u64>) -> Result<SyncOutcomeDto> {
        let ms = timeout_ms.unwrap_or(DEFAULT_SYNC_TIMEOUT_MS);
        let timer = self.inner.platform.timer();
        let mut limit = timer.sleep(ms);
        let Some(mut guard) = unless_stopped(self.inner.bitcoin.lock(), &mut limit).await else {
            return Err(sync_timeout(ChainId::Bitcoin, ms));
        };
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        let stop = self.inner.bitcoin_scans.must_stop(w.never_synced(), timer, ms, limit);
        Ok((&w.sync_until(stop).await?).into())
    }

    /// How far the first sync of the `chain` wallet is, or `None` while none
    /// runs. Never waits for the wallet, which that sync holds.
    pub fn sync_progress(&self, chain: ChainDto) -> Option<SyncProgressDto> {
        let scans = match chain {
            ChainDto::Bitcoin => &self.inner.bitcoin_scans,
            ChainDto::Liquid => &self.inner.liquid_scans,
            _ => return None,
        };
        scans.progress.point().map(Into::into)
    }

    /// Bitcoin balance from local state.
    pub async fn bitcoin_balance(&self) -> Result<BalanceDto> {
        let guard = self.inner.bitcoin.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok(w.balance().into())
    }

    /// Bitcoin transactions from local state, newest first.
    pub async fn bitcoin_transactions(&self) -> Result<Vec<TransactionDto>> {
        let guard = self.inner.bitcoin.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok(w.list_transactions().iter().map(Into::into).collect())
    }

    /// Transaction changes since the last call.
    pub async fn bitcoin_take_events(&self) -> Result<Vec<TransactionEventDto>> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok(w.take_events().iter().map(Into::into).collect())
    }

    /// Next unused receive address.
    pub async fn bitcoin_receive_address(&self, label: Option<String>) -> Result<ReceiveAddressDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.next_receive_address(None, label.as_deref()).await?).into())
    }

    /// Fee estimate for a send.
    pub async fn bitcoin_estimate_fee(&self, request: SendRequestDto) -> Result<FeeEstimateDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.estimate_fee(&send_request(&request, ChainId::Bitcoin)).await?).into())
    }

    /// Fee rates of the wallet's own chain backend (Electrum or esplora).
    /// Mobile falls back to them when the public fee APIs fail. Fails when
    /// the backend is unreachable or has no rate for one of the speeds.
    pub async fn bitcoin_fee_rates(&self) -> Result<BitcoinFeeRatesDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.fee_estimates().await?).into())
    }

    /// Builds, signs and broadcasts a send.
    pub async fn bitcoin_send(&self, request: SendRequestDto) -> Result<BroadcastResultDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.send_onchain(&send_request(&request, ChainId::Bitcoin)).await?).into())
    }

    /// Builds a send for review. The wallet keeps the unsigned transaction
    /// for [`Self::bitcoin_confirm_send`].
    pub async fn bitcoin_prepare_send(&self, request: SendRequestDto) -> Result<SendDraftDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.prepare_draft(&send_request(&request, ChainId::Bitcoin)).await?).into())
    }

    /// Signs and broadcasts the reviewed send `draft_id`, as it was built.
    /// A draft that can no longer be signed as reviewed fails with
    /// `draft_stale` before anything is signed.
    pub async fn bitcoin_confirm_send(&self, draft_id: String) -> Result<BroadcastResultDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.send_draft(&draft_id).await?).into())
    }

    /// What a fee bump of the unconfirmed send `txid` starts from. Refused
    /// with `fee_bump_refused` when the wallet would not bump it.
    pub async fn bitcoin_fee_bump_quote(&self, txid: String) -> Result<FeeBumpQuoteDto> {
        let guard = self.inner.bitcoin.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.fee_bump_quote(&txid).await?).into())
    }

    /// Builds a fee bump of `txid` at `fee_rate_sat_per_vbyte` for review.
    /// The wallet keeps the unsigned transaction for
    /// [`Self::bitcoin_confirm_fee_bump`].
    pub async fn bitcoin_prepare_fee_bump(&self, txid: String, fee_rate_sat_per_vbyte: f64) -> Result<FeeBumpDraftDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.prepare_fee_bump(&txid, fee_rate_sat_per_vbyte).await?).into())
    }

    /// Signs and broadcasts the reviewed fee bump `draft_id`, as it was
    /// built. A draft that can no longer be signed as reviewed fails with
    /// `draft_stale` before anything is signed.
    pub async fn bitcoin_confirm_fee_bump(&self, draft_id: String) -> Result<BroadcastResultDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.send_fee_bump(&draft_id).await?).into())
    }

    pub async fn bitcoin_send_bounded(&self, request: SendRequestDto, max_fee_sat: u64) -> Result<BroadcastResultDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.send_onchain_bounded(&send_request(&request, ChainId::Bitcoin), max_fee_sat).await?).into())
    }

    /// Native hosts may revoke authorization while preparation awaits storage or a wallet lock.
    pub async fn bitcoin_send_authorized(
        &self,
        request: SendRequestDto,
        max_fee_sat: u64,
        authorize: impl FnOnce() -> mooze_core::Result<()> + Send,
    ) -> Result<BroadcastResultDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.send_onchain_authorized(&send_request(&request, ChainId::Bitcoin), max_fee_sat, authorize).await?)
            .into())
    }

    pub async fn liquid_send_authorized(
        &self,
        request: SendRequestDto,
        max_fee_sat: u64,
        authorize: impl FnOnce() -> mooze_core::Result<()> + Send,
    ) -> Result<BroadcastResultDto> {
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        let mnemonic = load_mnemonic(&self.inner).await?;
        Ok((&w
            .send_onchain_authorized(&send_request(&request, ChainId::Liquid), &mnemonic, max_fee_sat, authorize)
            .await?)
            .into())
    }

    pub async fn liquid_send_authorized_exact(
        &self,
        request: SendRequestDto,
        max_fee_sat: u64,
        expected_amount: u64,
        authorize: impl FnOnce() -> mooze_core::Result<()> + Send,
    ) -> Result<BroadcastResultDto> {
        let mut guard = self.inner.liquid.lock().await;
        let wallet = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        let mnemonic = load_mnemonic(&self.inner).await?;
        Ok((&wallet
            .send_onchain_authorized_exact(
                &send_request(&request, ChainId::Liquid),
                &mnemonic,
                max_fee_sat,
                expected_amount,
                authorize,
            )
            .await?)
            .into())
    }

    /// Chain tip height.
    pub async fn bitcoin_block_height(&self) -> Result<u32> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok(w.block_height().await?)
    }

    /// Addresses of `keychain` at `start..start + count`. Reveals nothing.
    pub async fn bitcoin_derived_addresses(
        &self,
        keychain: KeychainDto,
        start: u32,
        count: u32,
    ) -> Result<Vec<DerivedAddressDto>> {
        let guard = self.inner.bitcoin.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok(w.derived_addresses(keychain.into(), start, count).iter().map(Into::into).collect())
    }

    /// Unspent outputs with address, derivation and confirmation.
    pub async fn bitcoin_unspent_outputs(&self) -> Result<Vec<WalletUtxoDto>> {
        let guard = self.inner.bitcoin.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok(w.unspent_outputs().iter().map(Into::into).collect())
    }

    /// Derivation of `address` if the wallet owns it. Fails with
    /// `InvalidInput` for an address it cannot parse.
    pub async fn bitcoin_is_mine(&self, address: String) -> Result<Option<AddressOwnershipDto>> {
        let guard = self.inner.bitcoin.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok(w.is_mine(&address)?.map(Into::into))
    }

    /// Next receive address with no history. Reveals up to it and persists.
    pub async fn bitcoin_next_unused_address(&self) -> Result<NextUnusedAddressDto> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        Ok((&w.next_unused_address().await?).into())
    }

    /// Adds a transaction broadcast elsewhere, for example a peg-in funding.
    pub async fn bitcoin_register_external_broadcast(&self, transaction: TransactionDto) -> Result<()> {
        let mut guard = self.inner.bitcoin.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Bitcoin))?;
        w.register_external_broadcast((&transaction).into());
        Ok(())
    }

    // ───────────────────────────── liquid

    /// Loads or creates the Liquid wallet for `mnemonic`. The string
    /// becomes the zeroed-on-drop secret as is, without a copy.
    pub async fn liquid_connect(&self, mnemonic: String) -> Result<()> {
        let inner = &self.inner;
        let creds = WalletCredentials { mnemonic: mnemonic.into(), network: inner.network };
        let mut wallet =
            LiquidWallet::connect(&creds, inner.platform.kv(), inner.platform.clock(), inner.endpoints.clone()).await?;
        if inner.backend.is_electrum() {
            wallet.set_backend(inner.backend.clone(), inner.endpoints.clone())?;
        }
        // The wallet syncs by itself before a build when its last sync is
        // old, while a send holds it: a hung server must not hold the send.
        wallet.set_sync_limit(inner.platform.timer(), DEFAULT_SYNC_TIMEOUT_MS);
        wallet.set_progress(inner.liquid_scans.progress.clone());
        inner.liquid_scans.give_up();
        let mut guard = inner.liquid.lock().await;
        inner.liquid_scans.renew();
        *guard = Some(wallet);
        Ok(())
    }

    /// Drops the Liquid wallet, and stops its sync. Idempotent.
    pub async fn liquid_disconnect(&self) -> Result<()> {
        self.inner.liquid_scans.give_up();
        *self.inner.liquid.lock().await = None;
        Ok(())
    }

    /// Syncs the Liquid wallet within `timeout_ms`, as
    /// [`Self::bitcoin_sync`] does.
    pub async fn liquid_sync(&self, timeout_ms: Option<u64>) -> Result<SyncOutcomeDto> {
        let ms = timeout_ms.unwrap_or(DEFAULT_SYNC_TIMEOUT_MS);
        let timer = self.inner.platform.timer();
        let mut limit = timer.sleep(ms);
        let Some(mut guard) = unless_stopped(self.inner.liquid.lock(), &mut limit).await else {
            return Err(sync_timeout(ChainId::Liquid, ms));
        };
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        let stop = self.inner.liquid_scans.must_stop(w.never_synced(), timer, ms, limit);
        Ok((&w.sync_until(stop).await?).into())
    }

    /// Liquid balance from local state.
    pub async fn liquid_balance(&self) -> Result<BalanceDto> {
        let guard = self.inner.liquid.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.balance().into())
    }

    /// Re-reads balances from the local wallet, no network.
    pub async fn liquid_refresh_balance(&self) -> Result<BalanceDto> {
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.refresh_balance()?.into())
    }

    /// Applies known per-asset deltas to the cached balance.
    pub async fn liquid_apply_balance_delta(&self, asset_ids: Vec<String>, deltas: Vec<i64>) -> Result<BalanceDto> {
        if asset_ids.len() != deltas.len() {
            return Err(AppError::invalid_input("asset_ids and deltas differ in length"));
        }
        let pairs: Vec<(String, i64)> = asset_ids.into_iter().zip(deltas).collect();
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.apply_optimistic_balance_delta(&pairs).into())
    }

    /// Liquid transactions from local state, newest first.
    pub async fn liquid_transactions(&self) -> Result<Vec<TransactionDto>> {
        let guard = self.inner.liquid.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.list_transactions().iter().map(Into::into).collect())
    }

    /// What opens the amounts of `txid` in an explorer: the text for after
    /// `#blinded=` in its link. `None` when there is nothing to reveal, as
    /// for a send of another device. Whoever has the link sees the amounts:
    /// make one only when the user asks. It never opens the change.
    pub async fn liquid_unblinding(&self, txid: String) -> Result<Option<String>> {
        let guard = self.inner.liquid.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.unblinding(&txid).await?)
    }

    /// Transaction changes since the last call.
    pub async fn liquid_take_events(&self) -> Result<Vec<TransactionEventDto>> {
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.take_events().iter().map(Into::into).collect())
    }

    /// Receive address, optionally for one asset.
    pub async fn liquid_receive_address(
        &self,
        asset_id: Option<String>,
        label: Option<String>,
    ) -> Result<ReceiveAddressDto> {
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok((&w.next_receive_address(asset_id.as_deref(), label.as_deref()).await?).into())
    }

    /// Addresses of `keychain` at `start..start + count`. Reveals nothing.
    pub async fn liquid_derived_addresses(
        &self,
        keychain: KeychainDto,
        start: u32,
        count: u32,
    ) -> Result<Vec<DerivedAddressDto>> {
        let guard = self.inner.liquid.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.derived_addresses(keychain.into(), start, count)?.iter().map(Into::into).collect())
    }

    /// Unspent outputs with address, derivation, asset and confirmation.
    pub async fn liquid_unspent_outputs(&self) -> Result<Vec<WalletUtxoDto>> {
        let guard = self.inner.liquid.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.unspent_outputs()?.iter().map(Into::into).collect())
    }

    /// Derivation of `address` if the wallet owns it, change included: at
    /// any index once paid, else up to `scan_limit` past the last used of
    /// each chain. Fails with `InvalidInput` for an address it cannot parse.
    pub async fn liquid_is_mine(&self, address: String, scan_limit: u32) -> Result<Option<AddressOwnershipDto>> {
        let guard = self.inner.liquid.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.is_mine(&address, scan_limit)?.map(Into::into))
    }

    /// LWK's last unused receive address, with a history check.
    pub async fn liquid_next_unused_address(&self) -> Result<NextUnusedAddressDto> {
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok((&w.next_unused_address().await?).into())
    }

    /// Unblinded UTXOs a swap may spend: none of an operation that may be
    /// on the network.
    pub async fn liquid_utxos(&self) -> Result<Vec<LiquidUtxoDto>> {
        let guard = self.inner.liquid.lock().await;
        let w = guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok(w.utxos().await?.iter().map(Into::into).collect())
    }

    /// Fee estimate for a send.
    pub async fn liquid_estimate_fee(&self, request: SendRequestDto) -> Result<FeeEstimateDto> {
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok((&w.estimate_fee(&send_request(&request, ChainId::Liquid)).await?).into())
    }

    /// Builds an unsigned L-BTC send. A drain sends the whole L-BTC balance.
    pub async fn liquid_build_lbtc_send(
        &self,
        destination: String,
        amount_sat: u64,
        fee_rate_sat_per_vb: Option<f64>,
        drain: bool,
    ) -> Result<LiquidSendDraftDto> {
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok((&w.build_lbtc_send(&destination, amount_sat, fee_rate_sat_per_vb, drain).await?).into())
    }

    /// Builds a send for review. The wallet keeps the unsigned PSET for
    /// [`Self::liquid_confirm_send`].
    pub async fn liquid_prepare_send(&self, request: SendRequestDto) -> Result<SendDraftDto> {
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        Ok((&w.prepare_draft(&send_request(&request, ChainId::Liquid)).await?).into())
    }

    /// Signs and broadcasts the reviewed send `draft_id`, as it was built.
    /// Signs with the stored mnemonic. A draft that can no longer be signed
    /// as reviewed fails with `draft_stale` before anything is signed.
    pub async fn liquid_confirm_send(&self, draft_id: String) -> Result<BroadcastResultDto> {
        self.liquid_confirm_draft(draft_id, SendPurpose::Payment).await
    }

    /// [`Self::liquid_confirm_send`] for the DePix deposit of a Pix
    /// withdrawal. The journal records it as one: an unknown outcome of it
    /// blocks other Pix withdrawals, not sends.
    pub async fn liquid_confirm_pix_withdrawal(&self, draft_id: String) -> Result<BroadcastResultDto> {
        self.liquid_confirm_draft(draft_id, SendPurpose::PixWithdrawal).await
    }

    async fn liquid_confirm_draft(&self, draft_id: String, purpose: SendPurpose) -> Result<BroadcastResultDto> {
        let payjoin = {
            let guard = self.inner.liquid.lock().await;
            guard.as_ref().ok_or_else(|| not_connected(ChainId::Liquid))?.is_payjoin_draft(&draft_id)
        };
        if payjoin {
            return self.liquid_confirm_payjoin(&draft_id, purpose).await;
        }
        let mut guard = self.inner.liquid.lock().await;
        let w = guard.as_mut().ok_or_else(|| not_connected(ChainId::Liquid))?;
        let mnemonic = load_mnemonic(&self.inner).await?;
        Ok((&w.send_draft(&draft_id, &mnemonic, purpose).await?).into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{open_test_app, ABANDON};
    use crate::ErrorCode;
    use futures::FutureExt;
    use mooze_core::testing::{block_on, ManualTimer};

    #[test]
    fn derives_the_same_first_addresses_as_the_flutter_app() {
        let (app, _plat) = open_test_app();
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        let ext = block_on(app.bitcoin_derived_addresses(KeychainDto::External, 0, 2)).unwrap();
        assert_eq!(ext[0].address, "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu");
        assert_eq!(ext[1].address, "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g");
        let change = block_on(app.bitcoin_derived_addresses(KeychainDto::Internal, 0, 1)).unwrap();
        assert_eq!(change[0].address, "bc1q8c6fshw2dlwun7ekn9qwf37cu2rn755upcp6el");
        let own = block_on(app.bitcoin_is_mine(ext[1].address.clone())).unwrap().unwrap();
        assert_eq!((own.keychain, own.index), (KeychainDto::External, 1));
        assert!(block_on(app.bitcoin_is_mine("bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq".into())).unwrap().is_none());
        assert_eq!(block_on(app.bitcoin_is_mine("garbage".into())).unwrap_err().code, ErrorCode::InvalidInput);

        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        let lq = block_on(app.liquid_derived_addresses(KeychainDto::External, 0, 1)).unwrap();
        assert!(lq[0].address.starts_with("lq1"), "{}", lq[0].address);
        assert!(block_on(app.liquid_transactions()).unwrap().is_empty());
    }

    // A wallet held by a call that does not end, as a hung sync held it
    // before syncs could stop: a sync gives up within its time, waiting
    // included, and leaves no place in the queue before a later send.
    #[test]
    fn a_sync_stops_waiting_for_a_held_wallet_within_its_time() {
        use std::future::Future;
        use std::task::Context;

        let (app, plat) = open_test_app();
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        let mut cx = Context::from_waker(futures::task::noop_waker_ref());
        for chain in [ChainId::Bitcoin, ChainId::Liquid] {
            let held = match chain {
                ChainId::Bitcoin => (Some(block_on(app.inner.bitcoin.lock())), None),
                _ => (None, Some(block_on(app.inner.liquid.lock()))),
            };
            let mut sync: std::pin::Pin<Box<dyn Future<Output = Result<SyncOutcomeDto>>>> = match chain {
                ChainId::Bitcoin => Box::pin(app.bitcoin_sync(None)),
                _ => Box::pin(app.liquid_sync(None)),
            };
            assert!(sync.as_mut().poll(&mut cx).is_pending());
            plat.timer.advance(DEFAULT_SYNC_TIMEOUT_MS - 1);
            assert!(sync.as_mut().poll(&mut cx).is_pending(), "{chain:?} gave up early");
            plat.timer.advance(1);
            let err = block_on(sync).unwrap_err();
            assert_eq!(err.code, ErrorCode::Timeout, "{chain:?}: {err:?}");

            drop(held);
            // The next caller takes the wallet at once.
            let mut next = Box::pin(app.wallet_activity());
            assert!(next.as_mut().poll(&mut cx).is_ready(), "{chain:?}");
        }
    }

    /// Moves the time on by `ms`, and tells whether `stop` resolved.
    fn stops_after(stop: &mut (impl Future<Output = ()> + Unpin), timer: &ManualTimer, ms: u64) -> bool {
        timer.advance(ms);
        stop.now_or_never().is_some()
    }

    #[test]
    fn only_the_first_scan_outlives_the_limit() {
        let (scans, timer) = (Scans::default(), Arc::new(ManualTimer::new()));
        for first in [false, true] {
            let mut stop = Box::pin(scans.must_stop(first, timer.clone(), 60_000, timer.sleep(60_000)));
            assert!((&mut stop).now_or_never().is_none());
            // A first scan that hears nothing stops too, as this one.
            for _ in 0..3 {
                assert!(!stops_after(&mut stop, &timer, 15_000), "first: {first}");
            }
            assert!(stops_after(&mut stop, &timer, 15_000), "first: {first}");
        }
    }

    #[test]
    fn a_wallet_that_goes_away_stops_its_scan_and_not_the_next_ones() {
        let (scans, timer) = (Scans::default(), Arc::new(ManualTimer::new()));
        for first in [false, true] {
            let mut stop = Box::pin(scans.must_stop(first, timer.clone(), 60_000, timer.sleep(60_000)));
            assert!((&mut stop).now_or_never().is_none());
            scans.give_up();
            assert!((&mut stop).now_or_never().is_some());
            // One that was waiting for the wallet stops as soon as it has it.
            let mut late = Box::pin(scans.must_stop(first, timer.clone(), 60_000, timer.sleep(60_000)));
            assert!((&mut late).now_or_never().is_some());

            scans.renew();
            let mut next = Box::pin(scans.must_stop(first, timer.clone(), 60_000, timer.sleep(60_000)));
            assert!((&mut next).now_or_never().is_none());
        }
    }

    #[test]
    fn a_wallet_connected_again_scans_again() {
        let (app, _plat) = open_test_app();
        for _ in 0..2 {
            block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
            block_on(app.liquid_connect(ABANDON.into())).unwrap();
            for scans in [&app.inner.bitcoin_scans, &app.inner.liquid_scans] {
                assert!(!scans.stop().is_cancelled());
            }
            block_on(app.bitcoin_disconnect()).unwrap();
            block_on(app.liquid_disconnect()).unwrap();
            for scans in [&app.inner.bitcoin_scans, &app.inner.liquid_scans] {
                assert!(scans.stop().is_cancelled());
            }
        }
        for chain in [ChainDto::Bitcoin, ChainDto::Liquid, ChainDto::Lightning, ChainDto::Aggregate] {
            assert_eq!(app.sync_progress(chain), None);
        }
    }

    // What it reveals is tested in the core, where a wallet has coins.
    #[test]
    fn a_transaction_the_wallet_does_not_know_reveals_nothing() {
        let (app, _plat) = open_test_app();
        let txid = "ab".repeat(32);
        assert_eq!(block_on(app.liquid_unblinding(txid.clone())).unwrap_err().code, ErrorCode::InvalidState);

        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        assert_eq!(block_on(app.liquid_unblinding(txid)).unwrap(), None);
        assert_eq!(block_on(app.liquid_unblinding("garbage".into())).unwrap_err().code, ErrorCode::InvalidInput);
    }

    #[test]
    fn calls_before_connect_report_invalid_state() {
        let (app, _plat) = open_test_app();
        let err = block_on(app.bitcoin_balance()).unwrap_err();
        assert_eq!(err.code, ErrorCode::InvalidState);
        assert_eq!(err.message, "bitcoin wallet not connected");
        assert_eq!(block_on(app.bitcoin_fee_rates()).unwrap_err().code, ErrorCode::InvalidState);
    }

    // The core builds no Bitcoin send at an implicit rate, and the hosts can
    // tell why from the tag.
    #[test]
    fn a_bitcoin_send_without_a_fee_rate_says_so() {
        let (app, _plat) = open_test_app();
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        let request = SendRequestDto {
            destination: "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g".into(),
            amount_sat: 1_000,
            asset_id: None,
            fee_priority: FeePriorityDto::Medium,
            label: None,
            subtract_fee_from_amount: false,
            fee_rate_override_sat_per_vbyte: None,
            drain: false,
        };
        for err in [
            block_on(app.bitcoin_prepare_send(request.clone())).unwrap_err(),
            block_on(app.bitcoin_estimate_fee(request)).unwrap_err(),
        ] {
            assert_eq!(
                (err.code, err.details.as_deref()),
                (ErrorCode::InvalidInput, Some("fee_rate_required")),
                "{err}"
            );
        }
    }

    // A rate that is no rate is refused on both chains, through every host
    // entry point, and the hosts can tell why from the tag.
    #[test]
    fn a_send_at_an_invalid_fee_rate_says_so_on_both_chains() {
        let (app, _plat) = open_test_app();
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        let liquid_dest =
            block_on(app.liquid_derived_addresses(KeychainDto::External, 1, 1)).unwrap()[0].address.clone();
        let request = |destination: &str, rate: f64| SendRequestDto {
            destination: destination.to_owned(),
            amount_sat: 1_000,
            asset_id: None,
            fee_priority: FeePriorityDto::Medium,
            label: None,
            subtract_fee_from_amount: false,
            fee_rate_override_sat_per_vbyte: Some(rate),
            drain: false,
        };
        let check = |err: AppError| {
            assert_eq!(
                (err.code, err.details.as_deref()),
                (ErrorCode::InvalidInput, Some("invalid_fee_rate")),
                "{err}"
            );
        };

        for rate in [f64::NAN, -1.0, 0.0, f64::INFINITY, 1e6] {
            let btc = request("bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g", rate);
            let lbtc = request(&liquid_dest, rate);
            check(block_on(app.bitcoin_prepare_send(btc.clone())).unwrap_err());
            check(block_on(app.bitcoin_estimate_fee(btc.clone())).unwrap_err());
            check(block_on(app.prepare_desktop_send(ChainDto::Bitcoin, btc)).unwrap_err());
            check(block_on(app.liquid_prepare_send(lbtc.clone())).unwrap_err());
            check(block_on(app.liquid_estimate_fee(lbtc.clone())).unwrap_err());
            check(block_on(app.prepare_desktop_send(ChainDto::Liquid, lbtc)).unwrap_err());
            check(block_on(app.liquid_build_lbtc_send(liquid_dest.clone(), 30_000, Some(rate), false)).unwrap_err());
        }
    }

    // The hosts pass the flag through untouched; the core refuses it on
    // both chains, before anything is built, as an invalid input.
    #[test]
    fn a_send_that_subtracts_its_fee_is_refused_on_both_chains() {
        let (app, _plat) = open_test_app();
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        let liquid_dest =
            block_on(app.liquid_derived_addresses(KeychainDto::External, 1, 1)).unwrap()[0].address.clone();
        let request = |destination: String| SendRequestDto {
            destination,
            amount_sat: 1_000,
            asset_id: None,
            fee_priority: FeePriorityDto::Medium,
            label: None,
            subtract_fee_from_amount: true,
            fee_rate_override_sat_per_vbyte: Some(2.0),
            drain: false,
        };
        let btc = request("bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g".into());
        let lbtc = request(liquid_dest);
        let check = |err: AppError| {
            assert_eq!(err.code, ErrorCode::InvalidInput, "{err}");
            assert!(err.message.contains("subtract_fee_from_amount"), "{err}");
        };

        check(block_on(app.bitcoin_prepare_send(btc.clone())).unwrap_err());
        check(block_on(app.bitcoin_estimate_fee(btc.clone())).unwrap_err());
        check(block_on(app.prepare_desktop_send(ChainDto::Bitcoin, btc)).unwrap_err());
        check(block_on(app.liquid_prepare_send(lbtc.clone())).unwrap_err());
        check(block_on(app.liquid_estimate_fee(lbtc.clone())).unwrap_err());
        check(block_on(app.prepare_desktop_send(ChainDto::Liquid, lbtc)).unwrap_err());
    }

    // A draft id the wallet did not build (another wallet, an earlier run)
    // signs nothing, and says why with its own tag.
    #[test]
    fn confirming_a_draft_the_wallet_did_not_build_is_stale() {
        let (app, plat) = open_test_app();
        plat.secure_insert(mooze_core::store::MNEMONIC_KEY, ABANDON);
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        block_on(app.liquid_connect(ABANDON.into())).unwrap();

        for err in [
            block_on(app.bitcoin_confirm_send("not-a-draft".into())).unwrap_err(),
            block_on(app.liquid_confirm_send("not-a-draft".into())).unwrap_err(),
            block_on(app.liquid_confirm_pix_withdrawal("not-a-draft".into())).unwrap_err(),
        ] {
            assert_eq!((err.code, err.details.as_deref()), (ErrorCode::InvalidState, Some("draft_stale")), "{err}");
        }
        assert!(block_on(app.bitcoin_transactions()).unwrap().is_empty());
    }

    // The hosts tell a refused fee bump apart by its tag, and the reason by
    // the message; a draft the wallet did not build is stale.
    #[test]
    fn a_fee_bump_of_a_transaction_the_wallet_does_not_hold_is_refused() {
        let (app, _plat) = open_test_app();
        assert_eq!(block_on(app.bitcoin_fee_bump_quote("t".into())).unwrap_err().code, ErrorCode::InvalidState);
        block_on(app.bitcoin_connect(ABANDON.into())).unwrap();
        let txid = "4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b".to_owned();

        for err in [
            block_on(app.bitcoin_fee_bump_quote(txid.clone())).unwrap_err(),
            block_on(app.bitcoin_prepare_fee_bump(txid.clone(), 5.0)).unwrap_err(),
        ] {
            assert_eq!(
                (err.code, err.details.as_deref(), err.message.as_str()),
                (ErrorCode::InvalidState, Some("fee_bump_refused"), "fee bump refused: not_found")
            );
        }
        let rate = block_on(app.bitcoin_prepare_fee_bump(txid, f64::NAN)).unwrap_err();
        assert_eq!(rate.details.as_deref(), Some("invalid_fee_rate"));
        let stale = block_on(app.bitcoin_confirm_fee_bump("not-a-draft".into())).unwrap_err();
        assert_eq!(stale.details.as_deref(), Some("draft_stale"));
    }

    #[test]
    fn balance_delta_lengths_must_match() {
        let (app, _plat) = open_test_app();
        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        let err = block_on(app.liquid_apply_balance_delta(vec!["a".into()], vec![])).unwrap_err();
        assert_eq!(err.code, ErrorCode::InvalidInput);
    }
}

#[cfg(test)]
mod desktop_fee_tests {
    #[test]
    fn live_options_require_actual_backend_targets() {
        let partial = [("1".to_owned(), 5.0)].into_iter().collect();
        assert!(super::desktop_live_rates(&partial).is_empty());
        let complete = [("1".to_owned(), 5.0), ("6".into(), 2.0), ("25".into(), 1.0)].into_iter().collect();
        assert_eq!(super::desktop_live_rates(&complete), vec![1.0, 2.0, 5.0]);
    }
}

fn desktop_live_rates(rates: &std::collections::BTreeMap<String, f64>) -> Vec<f64> {
    let choose = |targets: &[&str]| {
        targets.iter().find_map(|target| rates.get(*target).copied().filter(|v| v.is_finite() && *v > 0.0))
    };
    match (choose(&["144", "25", "12"]), choose(&["6", "3"]), choose(&["1", "2"])) {
        (Some(low), Some(medium), Some(fast)) => vec![low, medium, fast],
        _ => vec![],
    }
}
