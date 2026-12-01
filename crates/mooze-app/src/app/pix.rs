//! PIX deposits, favorite payers and PIX flags.
//!
//! Deposits pay to the connected Liquid wallet. Backend calls use the
//! session of [`super::auth`]. The facade runs no timers here: a host or
//! the runtime calls `pix_poll_tick` every `rules::pix_poll_interval_ms`.

use std::sync::Arc;

use mooze_core::adapters::SessionTokens;
use mooze_core::domain::Asset;
use mooze_core::pix::client::create_deposit_error_message;
use mooze_core::pix::store::FavoritePayerSaveError;
use mooze_core::pix::tax_id;
use mooze_core::pix::{DepositStore, FavoritePayerStore, PixClient, PixFlagsStore, PixService};
use mooze_core::ports::Clock;

use mooze_core::pix::rules::DepositPoll;

use super::{auth, App, Inner, SerializedSession};
use crate::dto::*;
use crate::glue::LiquidPort;
use crate::{AppError, ErrorCode, Platform, Result};

type Pix<P> =
    PixService<<P as Platform>::Http, SessionTokens<SerializedSession<P>>, <P as Platform>::Kv, LiquidPort<P>>;

/// PIX service with the current session, base URL and Liquid wallet.
async fn pix_service<P: Platform>(inner: &Arc<Inner<P>>) -> Result<Pix<P>> {
    let auth = auth(inner).await?;
    let client = PixClient::new(inner.platform.http(), SessionTokens(auth.session.clone()), inner.api_base_url());
    Ok(PixService::new(client, DepositStore::new(inner.platform.kv()), LiquidPort::new(inner)))
}

impl<P: Platform> App<P> {
    /// Creates a PIX deposit (Dart `PixRepository.newDeposit`).
    ///
    /// Pays to `address`, or to a new address of the connected Liquid wallet
    /// when `None`. Stores the deposit and starts polling its status. A
    /// backend failure fails with the Portuguese text the Dart UI showed.
    ///
    /// A deposit request that timed out may have created the deposit, and
    /// nothing in the app can find it: it fails with code `timeout` and the
    /// `submission_unknown` details tag, so the host tells the user and
    /// offers no retry. This call never sends the request twice.
    pub async fn pix_create_deposit(
        &self,
        amount_in_cents: u64,
        asset_id: String,
        tax_id_number: Option<String>,
        address: Option<String>,
    ) -> Result<PixDepositDto> {
        let asset =
            Asset::from_id(&asset_id).ok_or_else(|| AppError::invalid_input(format!("unknown asset id {asset_id}")))?;
        let inner = &self.inner;
        let service = pix_service(inner).await?;
        let now = inner.platform.clock().now_ms();
        let created = match address {
            Some(a) => service.new_deposit_to_address(amount_in_cents, &a, asset, tax_id_number, now).await,
            None => service.new_deposit(amount_in_cents, asset, tax_id_number, now).await,
        };
        match created {
            Ok(outcome) => {
                inner.pix_polls.lock().unwrap_or_else(|e| e.into_inner()).polls.push(outcome.poll);
                Ok(outcome.deposit.into())
            }
            Err(e @ (mooze_core::Error::Network(_) | mooze_core::Error::Http { .. })) => {
                Err(AppError::new(ErrorCode::Network, create_deposit_error_message(&e)))
            }
            Err(e @ mooze_core::Error::Timeout(_)) => {
                Err(AppError::new(ErrorCode::Timeout, create_deposit_error_message(&e)))
            }
            Err(e @ mooze_core::Error::SubmissionUnknown { .. }) => {
                // The tag of every unknown submission, with the deposit's own text.
                let message = create_deposit_error_message(&e);
                Err(AppError { code: ErrorCode::Timeout, message, ..AppError::from(e) })
            }
            Err(e) => Err(e.into()),
        }
    }

    /// Runs one poll tick for every polled deposit and returns the status
    /// changes. A deposit stops polling when the server moves it past
    /// `pending`. Past the local timeout it becomes `expired_local` and is
    /// checked less often; only the server makes it `expired`.
    pub async fn pix_poll_tick(&self) -> Result<Vec<PixStatusEventDto>> {
        let inner = &self.inner;
        let (mut polls, generation) = self.pix_take_polls();
        if polls.is_empty() {
            return Ok(Vec::new());
        }
        let taken: Vec<String> = polls.iter().map(|p| p.deposit_id.clone()).collect();
        let service = match pix_service(inner).await {
            Ok(s) => s,
            Err(e) => {
                // Keep the polls for the next tick.
                self.pix_restore_polls(&taken, polls, generation);
                return Err(e);
            }
        };
        let mut events = Vec::new();
        for poll in &mut polls {
            events.extend(service.poll_tick(poll, inner.platform.clock().now_ms()).await);
        }
        polls.retain(|p| !p.is_finished());
        self.pix_restore_polls(&taken, polls, generation);
        Ok(events.into_iter().map(Into::into).collect())
    }

    /// Polls again the stored deposits that wait for the server (`pending`
    /// or `expired_local`, within the re-check window), and makes every
    /// poll fetch at the next tick. Call it when the app is ready and when
    /// it comes back to the foreground: polls live in memory only, so a
    /// restart loses them. Returns the number of polled deposits.
    pub async fn pix_resume_polls(&self) -> Result<u32> {
        let now = self.inner.platform.clock().now_ms();
        let generation = self.inner.pix_polls.lock().unwrap_or_else(|e| e.into_inner()).generation;
        let stored = DepositStore::new(self.inner.platform.kv()).get_deposits(None, None).await?;
        let mut state = self.inner.pix_polls.lock().unwrap_or_else(|e| e.into_inner());
        for poll in &mut state.polls {
            poll.fetch_now();
        }
        // A cancel during the read (wallet delete or import) wins.
        let stored = if state.generation == generation { stored } else { Vec::new() };
        for rec in &stored {
            let Some(poll) = DepositPoll::resume(&rec.to_deposit(), now) else { continue };
            let id = &poll.deposit_id;
            if state.in_flight.contains(id) || state.polls.iter().any(|p| &p.deposit_id == id) {
                continue;
            }
            state.polls.push(poll);
        }
        Ok((state.polls.len() + state.in_flight.len()) as u32)
    }

    /// Takes every active poll with the current cancel generation.
    pub(crate) fn pix_take_polls(&self) -> (Vec<DepositPoll>, u64) {
        let mut state = self.inner.pix_polls.lock().unwrap_or_else(|e| e.into_inner());
        let polls = std::mem::take(&mut state.polls);
        state.in_flight.extend(polls.iter().map(|p| p.deposit_id.clone()));
        (polls, state.generation)
    }

    /// Puts polls back unless `pix_cancel_polls` ran since they were taken.
    /// `taken` are the ids of every poll the tick took, finished or not.
    pub(crate) fn pix_restore_polls(&self, taken: &[String], polls: Vec<DepositPoll>, generation: u64) {
        let mut state = self.inner.pix_polls.lock().unwrap_or_else(|e| e.into_inner());
        if state.generation == generation {
            for id in taken {
                state.in_flight.remove(id);
            }
            state.polls.extend(polls);
        }
    }

    /// Number of deposits still polled.
    pub async fn pix_active_polls(&self) -> Result<u32> {
        Ok(self.inner.pix_polls.lock().unwrap_or_else(|e| e.into_inner()).polls.len() as u32)
    }

    /// Stops polling every deposit, including the ones a running tick holds.
    pub async fn pix_cancel_polls(&self) -> Result<()> {
        let mut state = self.inner.pix_polls.lock().unwrap_or_else(|e| e.into_inner());
        state.polls.clear();
        state.in_flight.clear();
        state.generation += 1;
        Ok(())
    }

    /// Reads one stored deposit.
    pub async fn pix_get_deposit(&self, deposit_id: String) -> Result<Option<PixDepositDto>> {
        let rec = DepositStore::new(self.inner.platform.kv()).get_deposit(&deposit_id).await?;
        Ok(rec.map(|r| r.to_deposit().into()))
    }

    /// Stored deposits, newest first. `offset` applies only with a `limit`.
    pub async fn pix_list_deposits(&self, limit: Option<u32>, offset: Option<u32>) -> Result<Vec<PixDepositDto>> {
        let recs = DepositStore::new(self.inner.platform.kv())
            .get_deposits(limit.map(|l| l as usize), offset.map(|o| o as usize))
            .await?;
        Ok(recs.iter().map(|r| r.to_deposit().into()).collect())
    }

    /// Refreshes deposits from the backend and returns the stored ones with
    /// these ids (Dart `updateDepositDetails`).
    pub async fn pix_update_deposit_details(&self, deposit_ids: Vec<String>) -> Result<Vec<PixDepositDto>> {
        let now = self.inner.platform.clock().now_ms();
        let list = pix_service(&self.inner).await?.update_deposit_details(&deposit_ids, now).await?;
        Ok(list.into_iter().map(Into::into).collect())
    }

    /// History page: stored deposits, with a backend refresh of the
    /// non-terminal ones. A failed refresh returns the local data.
    pub async fn pix_history(&self, limit: Option<u32>, offset: Option<u32>) -> Result<Vec<PixDepositDto>> {
        let (limit, offset) = (limit.map(|l| l as usize), offset.map(|o| o as usize));
        let now = self.inner.platform.clock().now_ms();
        let list = match pix_service(&self.inner).await {
            Ok(service) => service.get_pix_history(limit, offset, now).await?,
            // Without a session, show what is stored.
            Err(_) => DepositStore::new(self.inner.platform.kv())
                .get_deposits(limit, offset)
                .await?
                .iter()
                .map(|r| r.to_deposit())
                .collect(),
        };
        Ok(list.into_iter().map(Into::into).collect())
    }

    /// Deletes every stored deposit and stops polling (wallet delete or import).
    pub async fn pix_clear_deposits(&self) -> Result<()> {
        self.pix_cancel_polls().await?;
        Ok(DepositStore::new(self.inner.platform.kv()).clear_all_deposits().await?)
    }

    // ───────────────────────────── favorite payers

    /// The favorite payers. A payer's CPF or CNPJ is personal data, so it
    /// is kept in the secure store, with the mnemonic (Keychain on iOS,
    /// Keystore on Android). Payers that builds before kept in the
    /// key-value store move over first; once moved, the check is one empty
    /// list of keys.
    async fn payers(&self) -> Result<FavoritePayerStore<P::Secure>> {
        let store = FavoritePayerStore::new(self.inner.platform.secure());
        store.take_from(&self.inner.platform.kv()).await?;
        Ok(store)
    }

    /// Every favorite payer, newest first.
    pub async fn favorite_payers_list(&self) -> Result<Vec<FavoritePayerDto>> {
        let list = self.payers().await?.get_all().await?;
        Ok(list.into_iter().map(Into::into).collect())
    }

    /// Inserts (`id` null) or updates a payer: strips the CPF mask, trims the
    /// label, refuses a CPF that another payer has. Returns the refusal
    /// reason, or `None` when saved.
    pub async fn favorite_payer_save(
        &self,
        id: Option<u64>,
        label: String,
        cpf: String,
    ) -> Result<Option<FavoritePayerSaveErrorDto>> {
        let refused = self.payers().await?.save_checked(id, &label, &cpf, self.inner.platform.clock().now_ms()).await?;
        Ok(refused.map(|FavoritePayerSaveError::DuplicateCpf| FavoritePayerSaveErrorDto::DuplicateCpf))
    }

    /// Deletes one payer.
    pub async fn favorite_payer_delete(&self, id: u64) -> Result<()> {
        Ok(self.payers().await?.delete(id).await?)
    }

    /// True if a payer other than `excluding_id` has `cpf` (digits, or masked).
    pub async fn favorite_payer_cpf_exists(&self, cpf: String, excluding_id: Option<u64>) -> Result<bool> {
        Ok(self.payers().await?.cpf_exists(&tax_id::strip(&cpf), excluding_id).await?)
    }

    /// Deletes every payer (wallet delete or import), wherever it is kept.
    pub async fn favorite_payers_clear(&self) -> Result<()> {
        Ok(self.payers().await?.clear_all().await?)
    }

    // ───────────────────────────── flags

    /// True if `flag` is set.
    pub async fn pix_flag_is_set(&self, flag: PixFlagDto) -> Result<bool> {
        Ok(PixFlagsStore::new(self.inner.platform.kv()).is_set(flag.into()).await?)
    }

    /// Sets `flag`.
    pub async fn pix_flag_set(&self, flag: PixFlagDto) -> Result<()> {
        Ok(PixFlagsStore::new(self.inner.platform.kv()).set(flag.into()).await?)
    }

    /// Clears `flag`.
    pub async fn pix_flag_reset(&self, flag: PixFlagDto) -> Result<()> {
        Ok(PixFlagsStore::new(self.inner.platform.kv()).reset(flag.into()).await?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{open_test_app, ABANDON, JWT_1};
    use crate::ErrorCode;
    use mooze_core::domain::DEPIX_ASSET_ID;
    use mooze_core::ports::{HttpMethod, KvStore};
    use mooze_core::testing::block_on;
    use serde_json::json;

    fn ready_session(plat: &crate::testing::TestPlatform) {
        plat.secure_insert("mnemonic_mainWallet", ABANDON);
        plat.secure_insert("jwt", JWT_1);
        plat.secure_insert("refresh_token", "rt");
    }

    #[test]
    fn deposit_create_poll_and_read_back() {
        let (app, plat) = open_test_app();
        ready_session(&plat);
        let base = mooze_core::api::DEFAULT_BASE_URL;
        // Same answers as the bridge mock backend in api/pix.rs `pix_backend`.
        plat.http.on_json(
            HttpMethod::Post,
            &format!("{base}/v2/transactions"),
            200,
            json!({"data": {"transaction_id": "dep-1", "qr_copy_paste": "qr-copy", "qr_image_url": "https://img"}}),
        );
        plat.http.on_json(
            HttpMethod::Get,
            &format!("{base}/transactions/status?ids=dep-1"),
            200,
            json!({"data": [{"id": "dep-1", "status": "depix_sent", "amount_in_cents": 1000,
                             "blockchain_txid": "tx9", "asset_amount": 970000}]}),
        );

        // Without a Liquid wallet there is no address.
        let err = block_on(app.pix_create_deposit(1000, DEPIX_ASSET_ID.into(), None, None)).unwrap_err();
        assert!(err.message.contains("Erro ao gerar endereço"), "{}", err.message);
        let err = block_on(app.pix_create_deposit(1000, "nope".into(), None, None)).unwrap_err();
        assert_eq!(err.code, ErrorCode::InvalidInput);

        block_on(app.liquid_connect(ABANDON.into())).unwrap();
        let dep =
            block_on(app.pix_create_deposit(1000, DEPIX_ASSET_ID.into(), Some("52998224725".into()), None)).unwrap();
        assert_eq!((dep.deposit_id.as_str(), dep.pix_key.as_str()), ("dep-1", "qr-copy"));
        assert_eq!(dep.status, DepositStatusDto::Pending);
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 1);

        let events = block_on(app.pix_poll_tick()).unwrap();
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].status, DepositStatusDto::DepixSent);
        assert_eq!(events[0].asset_amount, Some(970_000));
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 0);
        assert!(block_on(app.pix_poll_tick()).unwrap().is_empty());

        let stored = block_on(app.pix_get_deposit("dep-1".into())).unwrap().unwrap();
        assert_eq!((stored.status, stored.blockchain_txid.as_deref()), (DepositStatusDto::DepixSent, Some("tx9")));
        assert_eq!(block_on(app.pix_list_deposits(Some(10), None)).unwrap().len(), 1);

        let reqs = plat.http.requests();
        assert_eq!(reqs[0].method, HttpMethod::Post);
        assert_eq!(reqs[0].headers.get("Authorization").map(String::as_str), Some(format!("Bearer {JWT_1}").as_str()));
        let body: serde_json::Value = serde_json::from_slice(reqs[0].body.as_deref().unwrap()).unwrap();
        assert!(body["address"].as_str().unwrap().starts_with("lq1"), "{body}");
        assert_eq!((body["tax_id"].as_str(), body["network"].as_str()), (Some("52998224725"), Some("liquid")));
        assert!(reqs[1].url.ends_with("/transactions/status?ids=dep-1"));

        block_on(app.pix_clear_deposits()).unwrap();
        assert!(block_on(app.pix_list_deposits(None, None)).unwrap().is_empty());
    }

    #[test]
    fn a_deposit_request_that_timed_out_is_unknown_never_retried_and_never_stored() {
        let (app, plat) = open_test_app();
        ready_session(&plat);
        let url = format!("{}/v2/transactions", mooze_core::api::DEFAULT_BASE_URL);
        plat.http.on_error(HttpMethod::Post, &url, mooze_core::Error::Timeout("operation timed out".into()));

        let err =
            block_on(app.pix_create_deposit(1000, DEPIX_ASSET_ID.into(), None, Some("lq1test".into()))).unwrap_err();
        assert_eq!((err.code, err.details.as_deref()), (ErrorCode::Timeout, Some("submission_unknown")));
        assert!(err.message.contains("pode ter sido criado"), "{}", err.message);
        let posts = plat.http.requests().iter().filter(|r| r.method == HttpMethod::Post).count();
        assert_eq!(posts, 1, "one request, no retry");
        assert_eq!(plat.http.last_request().unwrap().timeout_ms, Some(30_000));
        assert!(block_on(app.pix_list_deposits(None, None)).unwrap().is_empty());
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 0);

        // A transport failure stays a plain network error: no tag.
        plat.http.on_error(HttpMethod::Post, &url, mooze_core::Error::Network("connection refused".into()));
        let err =
            block_on(app.pix_create_deposit(1000, DEPIX_ASSET_ID.into(), None, Some("lq1test".into()))).unwrap_err();
        assert_eq!((err.code, err.details), (ErrorCode::Network, None));
    }

    #[test]
    fn cancel_during_an_in_flight_tick_wins() {
        let (app, plat) = open_test_app();
        ready_session(&plat);
        let base = mooze_core::api::DEFAULT_BASE_URL;
        plat.http.on_json(
            HttpMethod::Post,
            &format!("{base}/v2/transactions"),
            200,
            json!({"data": {"transaction_id": "dep-2", "qr_copy_paste": "qr", "qr_image_url": "https://img"}}),
        );
        block_on(app.pix_create_deposit(1000, DEPIX_ASSET_ID.into(), None, Some("lq1test".into()))).unwrap();
        // A tick takes the polls, then the user cancels before the tick puts them back.
        let (polls, generation) = app.pix_take_polls();
        assert_eq!(polls.len(), 1);
        block_on(app.pix_cancel_polls()).unwrap();
        app.pix_restore_polls(&["dep-2".into()], polls, generation);
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 0, "the cancel must not be undone");
    }

    const MIN: u64 = 60_000;

    fn status_url(id: &str) -> String {
        format!("{}/transactions/status?ids={id}", mooze_core::api::DEFAULT_BASE_URL)
    }

    fn answer_status(plat: &crate::testing::TestPlatform, id: &str, status: &str) {
        plat.http.on_json(
            HttpMethod::Get,
            &status_url(id),
            200,
            json!({"data": [{"id": id, "status": status, "amount_in_cents": 1000, "asset_amount": 970000}]}),
        );
    }

    fn status_requests(plat: &crate::testing::TestPlatform, id: &str) -> usize {
        plat.http.requests().iter().filter(|r| r.url == status_url(id)).count()
    }

    /// Stores a deposit as a previous run of the app left it.
    fn stored(plat: &crate::testing::TestPlatform, id: &str, status: &str, age_ms: u64) {
        let store = DepositStore::new(plat.kv.clone());
        let created = plat.clock.now_ms() - age_ms;
        block_on(store.add_new_deposit(id, "qr", DEPIX_ASSET_ID, 1000, created)).unwrap();
        block_on(store.update_deposit_status(id, status)).unwrap();
    }

    #[test]
    fn a_restart_resumes_the_deposits_that_wait_for_the_server() {
        let (app, plat) = open_test_app();
        ready_session(&plat);
        stored(&plat, "paid-late", "pending", 25 * MIN);
        stored(&plat, "waiting", "expired_local", 2 * 24 * 60 * MIN);
        stored(&plat, "done", "depix_sent", 5 * MIN);
        stored(&plat, "too-old", "pending", 8 * 24 * 60 * MIN);
        answer_status(&plat, "paid-late", "depix_sent");
        answer_status(&plat, "waiting", "pending");

        // Polls live in memory: a new run polls nothing until it resumes.
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 0);
        assert_eq!(block_on(app.pix_resume_polls()).unwrap(), 2);

        let events = block_on(app.pix_poll_tick()).unwrap();
        assert_eq!(events.len(), 1);
        assert_eq!((events[0].deposit_id.as_str(), events[0].status), ("paid-late", DepositStatusDto::DepixSent));
        let status = |id: &str| block_on(app.pix_get_deposit(id.into())).unwrap().unwrap().status;
        assert_eq!(status("paid-late"), DepositStatusDto::DepixSent);
        assert_eq!(status("waiting"), DepositStatusDto::ExpiredLocal);
        assert_eq!(status("too-old"), DepositStatusDto::Pending);
        assert_eq!((status_requests(&plat, "done"), status_requests(&plat, "too-old")), (0, 0));

        // The unconfirmed deposit is still checked, once.
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 1);
        assert_eq!(block_on(app.pix_resume_polls()).unwrap(), 1);
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 1);
    }

    #[test]
    fn a_new_deposit_past_the_local_timeout_waits_for_the_server() {
        let (app, plat) = open_test_app();
        ready_session(&plat);
        plat.http.on_json(
            HttpMethod::Post,
            &format!("{}/v2/transactions", mooze_core::api::DEFAULT_BASE_URL),
            200,
            json!({"data": {"transaction_id": "dep-4", "qr_copy_paste": "qr", "qr_image_url": "https://img"}}),
        );
        let created = plat.clock.now_ms();
        let id = block_on(app.pix_create_deposit(1000, DEPIX_ASSET_ID.into(), None, Some("lq1test".into())))
            .unwrap()
            .deposit_id;
        answer_status(&plat, &id, "pending");

        plat.clock.set(created + 21 * MIN + 1);
        let events = block_on(app.pix_poll_tick()).unwrap();
        assert_eq!(events[0].status, DepositStatusDto::ExpiredLocal);
        assert_eq!(block_on(app.pix_get_deposit(id.clone())).unwrap().unwrap().status, DepositStatusDto::ExpiredLocal);
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 1, "not terminal");

        // The next check backs off; coming back to the foreground checks now.
        plat.clock.set(created + 21 * MIN + 2);
        assert!(block_on(app.pix_poll_tick()).unwrap().is_empty());
        assert_eq!(status_requests(&plat, &id), 1);
        assert_eq!(block_on(app.pix_resume_polls()).unwrap(), 1);
        answer_status(&plat, &id, "paid");
        let events = block_on(app.pix_poll_tick()).unwrap();
        assert_eq!(status_requests(&plat, &id), 2);
        assert_eq!(events[0].status, DepositStatusDto::Paid);
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 0);
    }

    #[test]
    fn the_history_keeps_a_late_pending_as_expired_local() {
        let (app, plat) = open_test_app();
        ready_session(&plat);
        stored(&plat, "late", "pending", 25 * MIN);
        stored(&plat, "fresh", "pending", 5 * MIN);
        answer_status(&plat, "late", "pending");
        plat.http.on_json(
            HttpMethod::Get,
            &format!("{}/transactions/status?ids=fresh&ids=late", mooze_core::api::DEFAULT_BASE_URL),
            200,
            json!({"data": [{"id": "fresh", "status": "pending", "amount_in_cents": 1000},
                            {"id": "late", "status": "pending", "amount_in_cents": 1000}]}),
        );

        let list = block_on(app.pix_update_deposit_details(vec!["late".into()])).unwrap();
        assert_eq!(list[0].status, DepositStatusDto::ExpiredLocal);

        stored(&plat, "late", "pending", 25 * MIN);
        let list = block_on(app.pix_history(None, None)).unwrap();
        let status = |id: &str| list.iter().find(|d| d.deposit_id == id).unwrap().status;
        assert_eq!((status("late"), status("fresh")), (DepositStatusDto::ExpiredLocal, DepositStatusDto::Pending));
    }

    #[test]
    fn a_resume_during_a_tick_leaves_the_deposit_to_the_tick() {
        let (app, plat) = open_test_app();
        stored(&plat, "dep-3", "pending", MIN);
        assert_eq!(block_on(app.pix_resume_polls()).unwrap(), 1);

        let (polls, generation) = app.pix_take_polls();
        assert_eq!(block_on(app.pix_resume_polls()).unwrap(), 1);
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 0, "the tick holds it");
        app.pix_restore_polls(&["dep-3".into()], polls, generation);
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 1);

        // A cancel drops what the tick holds: the next resume polls it anew.
        let (polls, generation) = app.pix_take_polls();
        block_on(app.pix_cancel_polls()).unwrap();
        assert_eq!(block_on(app.pix_resume_polls()).unwrap(), 1);
        app.pix_restore_polls(&["dep-3".into()], polls, generation);
        assert_eq!(block_on(app.pix_active_polls()).unwrap(), 1);
    }

    #[test]
    fn favorite_payers_live_in_the_secure_store_and_old_ones_move_there() {
        let (app, plat) = open_test_app();
        // A payer of a build that kept payers in the key-value store.
        let old = FavoritePayerStore::new(plat.kv());
        let ana = block_on(old.insert("Ana", "52998224725", 10)).unwrap();

        let list = block_on(app.favorite_payers_list()).unwrap();
        assert_eq!(list.len(), 1);
        assert_eq!(list[0].id, Some(ana));
        block_on(app.favorite_payer_save(None, "Bia".into(), "111.444.777-35".into())).unwrap();

        // No document is left in the key-value store; both are secure.
        assert!(block_on(plat.kv().list_keys("pix/favorite_payer")).unwrap().is_empty());
        let secure: Vec<String> = block_on(plat.secure().list_keys("pix/favorite_payer/"))
            .unwrap()
            .into_iter()
            .map(|k| plat.secure_get(&k).unwrap())
            .collect();
        assert_eq!(secure.len(), 2);
        assert!(secure.iter().any(|v| v.contains("11144477735")), "{secure:?}");

        block_on(app.favorite_payers_clear()).unwrap();
        assert!(block_on(app.favorite_payers_list()).unwrap().is_empty());
        assert!(block_on(plat.secure().list_keys("pix/favorite_payer/")).unwrap().is_empty());
    }

    #[test]
    fn favorite_payers_and_flags() {
        let (app, _plat) = open_test_app();
        let refused = block_on(app.favorite_payer_save(None, "Ana".into(), "529.982.247-25".into())).unwrap();
        assert!(refused.is_none());
        let dup = block_on(app.favorite_payer_save(None, "Bia".into(), "52998224725".into())).unwrap();
        assert_eq!(dup, Some(FavoritePayerSaveErrorDto::DuplicateCpf));
        assert_eq!(block_on(app.favorite_payers_list()).unwrap().len(), 1);
        assert!(block_on(app.favorite_payer_cpf_exists("52998224725".into(), None)).unwrap());
        assert!(!block_on(app.pix_flag_is_set(PixFlagDto::TutorialShown)).unwrap());
        block_on(app.pix_flag_set(PixFlagDto::TutorialShown)).unwrap();
        assert!(block_on(app.pix_flag_is_set(PixFlagDto::TutorialShown)).unwrap());
    }
}
