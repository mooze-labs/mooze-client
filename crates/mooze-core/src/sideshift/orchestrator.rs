//! Quote and send of cross-chain transfers. The app does not receive from
//! other networks.
//!
//! A send pays a fixed shift from the Liquid wallet:
//!
//! 1. own Liquid address as refund address;
//! 2. fixed shift of the confirmed quote;
//! 3. [`verify_send_shift`]: the shift must be exactly the one asked for;
//! 4. record, before anything is signed, and the order reference beside it
//!    in the encrypted store, to follow the shift live;
//! 5. USDT-Liquid send of exactly the verified amount to the verified
//!    address;
//! 6. fee within the accepted maximum;
//! 7. signed and journaled as [`SendPurpose::CrossChain`], then broadcast.
//!
//! Nothing is signed when a step before 7 fails. A shift creation that may
//! have opened a shift is never sent again and never funded: its deposit
//! address is unknown. While a cross-chain deposit has an unknown outcome,
//! the journal blocks a new one: it could pay twice.
//!
//! The wallet side is always USDT-Liquid; the other side is one of the
//! [`ROUTES`], USDT or USDC. Anything else is `not_available`.
//!
//! [`SendPurpose::CrossChain`]: crate::store::operations::SendPurpose::CrossChain

use std::future::Future;

use super::client::{SideshiftClient, SideshiftFailure};
use super::entities::{NewQuoteRequest, NewShiftRequest, QuoteAmount, ShiftType, SideshiftPair};
use super::networks::{check_external_address, StableAsset, ROUTES, USDT_LIQUID};
use super::order_ref::{OrderRef, OrderRefStore};
use super::rules::{
    format_units, parse_rfc3339_ms, parse_units, verify_send_shift, SendCheck, ShiftMismatch, MIN_FUNDING_WINDOW_MS,
    USDT_LIQUID_DECIMALS,
};
use super::store::{SideshiftStore, TransferRecord};
use crate::domain::{AppNetwork, ChainId};
use crate::pix::TokenProvider;
use crate::ports::{Clock, HttpClient, KvStore, MaybeSend, MaybeSync, SecureStore};
use crate::store::operations::{At, OperationJournal, SpendKind};
use crate::Error;

/// A USDT send built for review. The wallet keeps it until it is signed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PreparedFunding {
    pub draft_id: String,
    /// What the draft pays to the destination.
    pub amount_units: u64,
    pub fee_sat: u64,
}

/// What the funding broadcast did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Funding {
    pub txid: Option<String>,
    /// Journal record of the send.
    pub op_id: Option<String>,
    /// The broadcast got no answer that settles it: it may be on the
    /// network. It must never be sent again.
    pub outcome_unknown: bool,
}

/// The Liquid wallet, as cross-chain transfers use it. Errors are core
/// errors; [`CrossChainError::wallet`] reads them.
pub trait CrossChainWallet: MaybeSend + MaybeSync {
    /// A confidential address of the wallet, of the app network.
    fn own_address(&self) -> impl Future<Output = crate::Result<String>> + MaybeSend;

    /// L-BTC fee, in sats, of a send of `units` USDT to `destination`.
    /// Keeps nothing.
    fn estimate_usdt_fee(&self, destination: &str, units: u64) -> impl Future<Output = crate::Result<u64>> + MaybeSend;

    /// Builds a send of exactly `units` USDT to `destination` for review.
    fn prepare_usdt_send(
        &self,
        destination: &str,
        units: u64,
    ) -> impl Future<Output = crate::Result<PreparedFunding>> + MaybeSend;

    /// Signs the reviewed draft as it was built, journals it as a
    /// cross-chain deposit and broadcasts it. `Ok` also when the broadcast
    /// outcome is unknown; `Err` only when nothing went out.
    fn fund(&self, draft_id: &str, destination: &str) -> impl Future<Output = crate::Result<Funding>> + MaybeSend;
}

/// Why a cross-chain call failed. [`Self::code`] is the stable code the
/// hosts read.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum CrossChainError {
    /// The backend refused or failed the call.
    #[error("{detail}")]
    Backend { failure: SideshiftFailure, detail: String },
    /// The shift is not the one asked for. Nothing was paid or shown.
    #[error("{0}")]
    ShiftMismatch(ShiftMismatch),
    /// Less than a minute left to fund it.
    #[error("the quote or the shift expires too soon to be funded")]
    QuoteExpired,
    #[error("fee {fee_sat} above the accepted {max_fee_sat}")]
    FeeLimitExceeded { fee_sat: u64, max_fee_sat: u64 },
    #[error("{0}")]
    InsufficientFunds(String),
    /// A cross-chain deposit has an unknown outcome.
    #[error("an earlier cross-chain deposit has an unknown outcome")]
    OperationPending,
    #[error("{0}")]
    NotAvailable(String),
    #[error("{0}")]
    NotConnected(String),
    #[error("no such transfer")]
    NotFound,
    #[error("{0}")]
    InvalidAddress(String),
    #[error("{0}")]
    InvalidInput(String),
    #[error("{0}")]
    Unexpected(String),
}

impl CrossChainError {
    /// The stable code of the failure.
    pub fn code(&self) -> &'static str {
        match self {
            Self::Backend { failure, .. } => match failure {
                SideshiftFailure::InvalidAddress => "invalid_address",
                SideshiftFailure::PairNotAllowed => "pair_not_allowed",
                SideshiftFailure::InvalidInput => "invalid_input",
                SideshiftFailure::AccountBlocked => "account_blocked",
                SideshiftFailure::RegionBlocked => "region_blocked",
                SideshiftFailure::NotFound => "not_found",
                SideshiftFailure::BelowMinimum { .. } => "below_min",
                SideshiftFailure::AboveMaximum { .. } => "above_max",
                // Unknown, expired or of another user: a new quote solves it.
                SideshiftFailure::QuoteNotFound => "quote_expired",
                SideshiftFailure::QuoteUsed => "quote_used",
                SideshiftFailure::CreationInProgress => "creation_in_progress",
                SideshiftFailure::PairUnavailable => "pair_unavailable",
                SideshiftFailure::TemporarilyUnavailable => "temporarily_unavailable",
                SideshiftFailure::ProviderRejected { .. } => "provider_rejected",
                SideshiftFailure::TooManyOpenShifts { .. } => "too_many_open_shifts",
                SideshiftFailure::RateLimited => "rate_limited",
                SideshiftFailure::NotConfigured => "not_configured",
                SideshiftFailure::Unavailable => "unavailable",
                SideshiftFailure::OutcomeUnknown => "outcome_unknown",
                SideshiftFailure::Session => "session",
                SideshiftFailure::Network => "network",
                SideshiftFailure::Timeout => "timeout",
                SideshiftFailure::Unexpected => "unexpected",
            },
            Self::ShiftMismatch(_) => "shift_mismatch",
            Self::QuoteExpired => "quote_expired",
            Self::FeeLimitExceeded { .. } => "fee_limit_exceeded",
            Self::InsufficientFunds(_) => "insufficient_funds",
            Self::OperationPending => "operation_pending",
            Self::NotAvailable(_) => "not_available",
            Self::NotConnected(_) => "not_connected",
            Self::NotFound => "not_found",
            Self::InvalidAddress(_) => "invalid_address",
            Self::InvalidInput(_) => "invalid_input",
            Self::Unexpected(_) => "unexpected",
        }
    }

    /// A failure of [`SideshiftClient`]. The numbers of a refusal come
    /// first in the detail, as `name=value`: the hosts read them there.
    pub fn backend(e: Error) -> Self {
        let failure = super::client::classify_failure(&e);
        let mut detail = String::new();
        match &failure {
            SideshiftFailure::ProviderRejected { code } => detail.push_str(&format!("{code}: ")),
            SideshiftFailure::BelowMinimum { limit: Some(limit) }
            | SideshiftFailure::AboveMaximum { limit: Some(limit) } => detail.push_str(&format!("limit={limit}; ")),
            SideshiftFailure::TooManyOpenShifts { max_open, retry_after_secs } => {
                if let Some(max) = max_open {
                    detail.push_str(&format!("max_open={max}; "));
                }
                if let Some(secs) = retry_after_secs {
                    detail.push_str(&format!("retry_after_s={secs}; "));
                }
            }
            _ => {}
        }
        detail.push_str(&e.to_string());
        Self::Backend { failure, detail }
    }

    /// A failure of the [`CrossChainWallet`].
    pub fn wallet(e: Error) -> Self {
        match e {
            Error::InsufficientFeeAsset { .. } => Self::InsufficientFunds(e.to_string()),
            Error::Service { ref message, .. } if message.contains("Insufficient funds") => {
                Self::InsufficientFunds(e.to_string())
            }
            Error::FeeLimitExceeded { actual_sat, max_sat } => {
                Self::FeeLimitExceeded { fee_sat: actual_sat, max_fee_sat: max_sat }
            }
            Error::InvalidState(ref message) if message.contains("not connected") => Self::NotConnected(e.to_string()),
            other => Self::Unexpected(other.to_string()),
        }
    }

    /// A shift that failed its check. Too little time left is its own code:
    /// nothing was swapped, the user just quotes again.
    pub fn mismatch(m: ShiftMismatch) -> Self {
        match m {
            ShiftMismatch::ExpiresTooSoon => Self::QuoteExpired,
            other => Self::ShiftMismatch(other),
        }
    }

    fn storage(e: Error) -> Self {
        Self::Unexpected(e.to_string())
    }
}

type Outcome<T> = std::result::Result<T, CrossChainError>;

/// What the user sees before confirming a send.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SendQuote {
    pub quote_id: String,
    /// What arrives on the destination network.
    pub asset: StableAsset,
    pub deposit_units: u64,
    pub settle_amount: String,
    pub rate: String,
    pub expires_at_ms: u64,
    /// L-BTC fee of the Liquid send. When [`Self::missing_fee_sat`] is set,
    /// the wallet could not build the send: this is then the L-BTC that is
    /// missing, a lower bound of the fee.
    pub fee_estimate_sat: u64,
    /// L-BTC the wallet lacks to pay the fee, in sats. The quote still
    /// shows what would arrive; it cannot be sent until the wallet has
    /// the L-BTC and a new quote is asked.
    pub missing_fee_sat: Option<u64>,
}

/// What the user confirmed for a send.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CrossChainSend {
    pub quote_id: String,
    /// What arrives on the destination network.
    pub asset: StableAsset,
    /// As shown to the user.
    pub destination: String,
    pub deposit_units: u64,
    pub max_fee_sat: u64,
}

/// A funded send.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SendExecution {
    pub record: TransferRecord,
    pub txid: Option<String>,
    /// See [`Funding::outcome_unknown`]. The transfer is tracked as funded.
    pub outcome_unknown: bool,
}

/// Quotes, creates and funds transfers.
#[derive(Debug)]
pub struct SideshiftOrchestrator<H: HttpClient, T: TokenProvider, W, K, S, C> {
    client: SideshiftClient<H, T>,
    wallet: W,
    kv: K,
    /// Encrypted store of the order references.
    secure: S,
    clock: C,
    /// Network of the app: the feature runs on mainnet only.
    network: AppNetwork,
}

impl<H, T, W, K, S, C> SideshiftOrchestrator<H, T, W, K, S, C>
where
    H: HttpClient,
    T: TokenProvider,
    W: CrossChainWallet,
    K: KvStore + Clone,
    S: SecureStore + Clone,
    C: Clock,
{
    pub fn new(client: SideshiftClient<H, T>, wallet: W, kv: K, secure: S, clock: C, network: AppNetwork) -> Self {
        Self { client, wallet, kv, secure, clock, network }
    }

    /// The backend client.
    pub fn client(&self) -> &SideshiftClient<H, T> {
        &self.client
    }

    fn store(&self, wallet_id: &str) -> Outcome<SideshiftStore<K>> {
        let store = SideshiftStore::new(self.kv.clone(), wallet_id);
        store.check_wallet_id().map_err(|e| CrossChainError::InvalidInput(e.to_string()))?;
        Ok(store)
    }

    /// Mainnet, and a route the app offers.
    fn ensure_available(&self, asset: StableAsset) -> Outcome<()> {
        if self.network != AppNetwork::Mainnet {
            return Err(CrossChainError::NotAvailable("cross-chain transfers run on mainnet only".into()));
        }
        if !ROUTES.contains(&asset) {
            return Err(CrossChainError::NotAvailable(format!("{} is not offered", asset.pair_id())));
        }
        Ok(())
    }

    /// Whether SideShift lets the user create shifts. False off mainnet,
    /// without asking.
    pub async fn permissions(&self) -> Outcome<bool> {
        if self.network != AppNetwork::Mainnet {
            return Ok(false);
        }
        Ok(self.client.permissions().await.map_err(CrossChainError::backend)?.create_shift)
    }

    /// Limits and rate of a send of USDT-Liquid as `to`. `amount` is a
    /// decimal deposit amount, in USDT.
    pub async fn pair(&self, to: StableAsset, amount: Option<&str>) -> Outcome<SideshiftPair> {
        self.ensure_available(to)?;
        if let Some(text) = amount {
            parse_units(text, USDT_LIQUID_DECIMALS)
                .map_err(|e| CrossChainError::InvalidInput(format!("amount: {e}")))?;
        }
        self.client.asset_pair(USDT_LIQUID, to, amount).await.map_err(CrossChainError::backend)
    }

    /// A fixed-rate quote to send `amount_units` USDT-Liquid as `asset`,
    /// with the L-BTC fee of the Liquid send, sized against an own address.
    ///
    /// A wallet without enough L-BTC for the fee still gets the quote, with
    /// [`SendQuote::missing_fee_sat`]: the user sees what would arrive and
    /// what is missing. Any other wallet failure fails the quote.
    pub async fn quote(&self, asset: StableAsset, amount_units: u64) -> Outcome<SendQuote> {
        self.ensure_available(asset)?;
        if amount_units == 0 {
            return Err(CrossChainError::InvalidInput("nothing to send".into()));
        }
        let amount = format_units(amount_units, USDT_LIQUID_DECIMALS);
        let request = NewQuoteRequest::between(USDT_LIQUID, asset, QuoteAmount::Deposit(amount));
        let quote = self.client.request_quote(&request).await.map_err(CrossChainError::backend)?;
        // What the user will confirm must be what they asked for: the coin
        // and the network of both sides.
        let deposit = StableAsset::from_sideshift(&quote.deposit_coin, &quote.deposit_network);
        let settle = StableAsset::from_sideshift(&quote.settle_coin, &quote.settle_network);
        if deposit != Some(USDT_LIQUID) || settle != Some(asset) {
            return Err(CrossChainError::ShiftMismatch(ShiftMismatch::PairChanged));
        }
        let quoted = parse_units(&quote.deposit_amount, USDT_LIQUID_DECIMALS)
            .map_err(|_| CrossChainError::ShiftMismatch(ShiftMismatch::UnreadableAmount))?;
        if quoted != amount_units {
            let changed = ShiftMismatch::AmountChanged { expected: amount_units, actual: quoted };
            return Err(CrossChainError::ShiftMismatch(changed));
        }
        let expires_at_ms = parse_rfc3339_ms(&quote.expires_at).ok_or(CrossChainError::QuoteExpired)?;
        if expires_at_ms < self.clock.now_ms().saturating_add(MIN_FUNDING_WINDOW_MS) {
            return Err(CrossChainError::QuoteExpired);
        }
        let own = self.wallet.own_address().await.map_err(CrossChainError::wallet)?;
        let (fee, missing_fee_sat) = match self.wallet.estimate_usdt_fee(&own, amount_units).await {
            Ok(fee) => (fee, None),
            Err(Error::InsufficientFeeAsset { missing_sat }) => (missing_sat, Some(missing_sat)),
            Err(e) => return Err(CrossChainError::wallet(e)),
        };
        Ok(SendQuote {
            quote_id: quote.id,
            asset,
            deposit_units: amount_units,
            settle_amount: quote.settle_amount,
            rate: quote.rate,
            expires_at_ms,
            fee_estimate_sat: fee,
            missing_fee_sat,
        })
    }

    /// Creates the fixed shift of a confirmed quote, checks it, records it
    /// and pays it. See the module documentation for the order.
    pub async fn execute(&self, wallet_id: &str, send: &CrossChainSend) -> Outcome<SendExecution> {
        self.ensure_available(send.asset)?;
        let store = self.store(wallet_id)?;
        if send.deposit_units == 0 {
            return Err(CrossChainError::InvalidInput("nothing to send".into()));
        }
        check_external_address(send.asset.network, &send.destination)
            .map_err(|e| CrossChainError::InvalidAddress(e.to_string()))?;
        // A deposit that may be out already could be paid twice.
        let journal = OperationJournal::new(self.kv.clone(), At(self.clock.now_ms()));
        let blocking = journal.blocking(ChainId::Liquid, SpendKind::CrossChain).await;
        if blocking.map_err(CrossChainError::storage)?.is_some() {
            return Err(CrossChainError::OperationPending);
        }

        let refund = self.wallet.own_address().await.map_err(CrossChainError::wallet)?;
        let request = NewShiftRequest::fixed(send.quote_id.clone(), send.destination.clone(), Some(refund.clone()));
        let shift = self.client.create_shift(&request).await.map_err(CrossChainError::backend)?;

        let now = self.clock.now_ms();
        let check = SendCheck {
            to: send.asset,
            shift_type: ShiftType::Fixed,
            destination: &send.destination,
            refund_address: &refund,
            deposit_units: send.deposit_units,
            network: self.network,
            now_ms: now,
        };
        let verified = verify_send_shift(&check, &shift).map_err(CrossChainError::mismatch)?;
        let order = OrderRef::of(&shift);
        let record = TransferRecord::new(
            wallet_id,
            send.asset,
            send.destination.clone(),
            Some(refund),
            Some(verified.amount_units),
            shift,
            now,
        );
        // Recorded before anything is signed: a restart finds the deposit.
        let record = store.create(record).await.map_err(CrossChainError::storage)?;
        if let Some(order) = order {
            // Not kept, the first poll gets it from the backend.
            let _ = OrderRefStore::new(self.secure.clone(), wallet_id).save(&record.id, &order).await;
        }

        let prepared = self
            .wallet
            .prepare_usdt_send(&verified.address, verified.amount_units)
            .await
            .map_err(CrossChainError::wallet)?;
        if prepared.amount_units != verified.amount_units {
            return Err(CrossChainError::Unexpected(format!(
                "the draft pays {} units, not {}",
                prepared.amount_units, verified.amount_units
            )));
        }
        if prepared.fee_sat > send.max_fee_sat {
            return Err(CrossChainError::FeeLimitExceeded { fee_sat: prepared.fee_sat, max_fee_sat: send.max_fee_sat });
        }
        if self.clock.now_ms().saturating_add(MIN_FUNDING_WINDOW_MS) > verified.expires_at_ms {
            return Err(CrossChainError::QuoteExpired);
        }

        let funding = self.wallet.fund(&prepared.draft_id, &verified.address).await.map_err(CrossChainError::wallet)?;
        let mut record = record;
        if let Some(txid) = funding.txid.as_deref() {
            // The money left either way; the record already holds the
            // deposit to follow, so a failed write only loses the txid.
            let noted = store.record_funding(&record.id, funding.op_id.as_deref(), txid, self.clock.now_ms()).await;
            if let Ok(Some(funded)) = noted {
                record = funded;
            }
        }
        Ok(SendExecution { record, txid: funding.txid, outcome_unknown: funding.outcome_unknown })
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use std::sync::{Arc, Mutex};

    use serde_json::{json, Value};

    use super::*;
    use crate::payment_request::canonical_address;
    use crate::pix::client::tests::StaticToken;
    use crate::ports::HttpMethod;
    use crate::sideshift::client::SideshiftRefusal;
    use crate::sideshift::entities::tests::shift_json;
    use crate::sideshift::networks::{StableCoin, StableNetwork};
    use crate::sideshift::rules::TransferPhase;
    use crate::store::operations::{OperationSummary, SendPurpose};
    use crate::testing::{block_on, FixedClock, MemoryKv, MockHttp};

    // Confidential mainnet Liquid address (LWK test vector).
    const LQ: &str =
        "lq1qqvp9g33gw9y05xava3dvcpq8pnkv82yj3tdnzp547eyp9yrztz2lkyxrhscd55ev4p7lj2n72jtkn5u4xnj4v577c42jhf3ww";
    const TRON: &str = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t";
    const OTHER_TRON: &str = "TXLAQ63Xg1NAzckPwKHvzw7CSEmLMEqcdj";
    const EVM: &str = "0x52908400098527886E0F7030069857D2E4169EE7";
    const USDT_TRON: StableAsset = StableAsset::usdt(StableNetwork::Tron);
    const USDC_BASE: StableAsset = StableAsset::usdc(StableNetwork::Base);
    // 2026-12-05T02:00:00Z; the fixture shift expires 15 minutes later.
    const NOW: u64 = 1_796_436_000_000;
    const SHIFTS: &str = "https://api.test/sideshift/shifts";
    const QUOTES: &str = "https://api.test/sideshift/quotes";
    const UNITS: u64 = 10_050_000_000;

    /// Fake Liquid wallet that logs every call.
    #[derive(Clone)]
    struct FakeWallet {
        calls: Arc<Mutex<Vec<String>>>,
        fee_sat: u64,
        /// Amount the draft pays, when it is not the asked one.
        draft_units: Option<u64>,
        funding: std::result::Result<Funding, Error>,
        estimate: std::result::Result<u64, Error>,
    }

    impl FakeWallet {
        fn new() -> Self {
            Self {
                calls: Arc::default(),
                fee_sat: 300,
                draft_units: None,
                funding: Ok(Funding { txid: Some("tx-1".into()), op_id: Some("op-1".into()), outcome_unknown: false }),
                estimate: Ok(250),
            }
        }

        fn calls(&self) -> Vec<String> {
            self.calls.lock().unwrap().clone()
        }

        /// True if anything was built or signed.
        fn spent(&self) -> bool {
            self.calls().iter().any(|c| c.starts_with("prepare") || c.starts_with("fund"))
        }

        fn log(&self, call: String) {
            self.calls.lock().unwrap().push(call);
        }
    }

    impl CrossChainWallet for FakeWallet {
        fn own_address(&self) -> impl Future<Output = crate::Result<String>> + MaybeSend {
            self.log("own_address".into());
            std::future::ready(Ok(LQ.to_owned()))
        }

        fn estimate_usdt_fee(
            &self,
            destination: &str,
            units: u64,
        ) -> impl Future<Output = crate::Result<u64>> + MaybeSend {
            self.log(format!("estimate {} {units}", destination == LQ));
            std::future::ready(self.estimate.clone())
        }

        fn prepare_usdt_send(
            &self,
            destination: &str,
            units: u64,
        ) -> impl Future<Output = crate::Result<PreparedFunding>> + MaybeSend {
            let canonical = canonical_address(LQ, ChainId::Liquid, AppNetwork::Mainnet).unwrap();
            self.log(format!("prepare {} {units}", destination == canonical));
            std::future::ready(Ok(PreparedFunding {
                draft_id: "d-1".into(),
                amount_units: self.draft_units.unwrap_or(units),
                fee_sat: self.fee_sat,
            }))
        }

        fn fund(&self, draft_id: &str, _destination: &str) -> impl Future<Output = crate::Result<Funding>> + MaybeSend {
            self.log(format!("fund {draft_id}"));
            std::future::ready(self.funding.clone())
        }
    }

    type Orchestrator = SideshiftOrchestrator<MockHttp, StaticToken, FakeWallet, MemoryKv, MemoryKv, Arc<FixedClock>>;

    struct Setup {
        http: MockHttp,
        kv: MemoryKv,
        secure: MemoryKv,
        wallet: FakeWallet,
        clock: Arc<FixedClock>,
    }

    impl Setup {
        fn new() -> Self {
            Self {
                http: MockHttp::new(),
                kv: MemoryKv::new(),
                secure: MemoryKv::new(),
                wallet: FakeWallet::new(),
                clock: Arc::new(FixedClock::new(NOW)),
            }
        }

        fn on(&self, network: AppNetwork) -> Orchestrator {
            let client = SideshiftClient::new(self.http.clone(), StaticToken("jwt"), "https://api.test");
            SideshiftOrchestrator::new(
                client,
                self.wallet.clone(),
                self.kv.clone(),
                self.secure.clone(),
                self.clock.clone(),
                network,
            )
        }

        fn orchestrator(&self) -> Orchestrator {
            self.on(AppNetwork::Mainnet)
        }

        fn store(&self) -> SideshiftStore<MemoryKv> {
            SideshiftStore::new(self.kv.clone(), "w1")
        }
    }

    fn ok(data: Value) -> Value {
        json!({"data": data, "error": null})
    }

    fn patched(base: Value, patch: Value) -> Value {
        let mut raw = base;
        for (k, v) in patch.as_object().unwrap() {
            raw[k] = v.clone();
        }
        raw
    }

    /// The shift the backend returns for the send of [`send`].
    fn send_shift(patch: Value) -> Value {
        patched(shift_json(), patched(json!({"deposit_address": LQ, "refund_address": LQ}), patch))
    }

    fn send() -> CrossChainSend {
        CrossChainSend {
            quote_id: "q-1".into(),
            asset: USDT_TRON,
            destination: TRON.into(),
            deposit_units: UNITS,
            max_fee_sat: 400,
        }
    }

    fn quote(patch: Value) -> Value {
        patched(
            json!({"id": "q-1", "createdAt": "2026-12-05T02:00:00.000Z", "expiresAt": "2026-12-05T02:15:00.000Z",
                   "depositCoin": "USDT", "settleCoin": "USDT", "depositNetwork": "liquid", "settleNetwork": "tron",
                   "depositAmount": "100.5", "settleAmount": "96.7", "rate": "0.9622"}),
            patch,
        )
    }

    #[test]
    fn a_quote_prices_the_amount_and_the_liquid_fee() {
        let s = Setup::new();
        s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(quote(json!({}))));
        let q = block_on(s.orchestrator().quote(USDT_TRON, UNITS)).unwrap();
        assert_eq!((q.quote_id.as_str(), q.deposit_units, q.fee_estimate_sat), ("q-1", UNITS, 250));
        assert_eq!(q.missing_fee_sat, None);
        assert_eq!((q.settle_amount.as_str(), q.expires_at_ms), ("96.7", NOW + 15 * 60_000));
        let body: Value = serde_json::from_slice(s.http.last_request().unwrap().body.as_ref().unwrap()).unwrap();
        assert_eq!(body["deposit_amount"], "100.5");
        assert_eq!(body["settle_network"], "tron");
        // The fee is sized against an own address.
        assert_eq!(s.wallet.calls(), ["own_address", "estimate true 10050000000"]);
    }

    #[test]
    fn a_quote_without_lbtc_for_the_fee_shows_what_is_missing() {
        let mut s = Setup::new();
        s.wallet.estimate = Err(Error::InsufficientFeeAsset { missing_sat: 42 });
        s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(quote(json!({}))));
        let q = block_on(s.orchestrator().quote(USDT_TRON, UNITS)).unwrap();
        assert_eq!((q.settle_amount.as_str(), q.fee_estimate_sat, q.missing_fee_sat), ("96.7", 42, Some(42)));
        assert!(!s.wallet.spent());
    }

    #[test]
    fn a_quote_fails_on_any_other_wallet_failure() {
        let cases = [
            (
                Error::service(
                    ChainId::Liquid,
                    "lwk buildAssetTx failed: Insufficient funds: missing 5 units for asset ce09",
                ),
                "insufficient_funds",
            ),
            (Error::InvalidState("liquid wallet not connected".into()), "not_connected"),
            (Error::Storage("x".into()), "unexpected"),
        ];
        for (error, code) in cases {
            let mut s = Setup::new();
            s.wallet.estimate = Err(error);
            s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(quote(json!({}))));
            let e = block_on(s.orchestrator().quote(USDT_TRON, UNITS)).unwrap_err();
            assert_eq!(e.code(), code);
        }
    }

    #[test]
    fn a_quote_that_is_not_the_one_asked_or_about_to_expire_is_refused() {
        let cases = [
            (json!({"settleNetwork": "solana"}), "shift_mismatch"),
            (json!({"depositNetwork": "tron"}), "shift_mismatch"),
            (json!({"depositAmount": "100.49"}), "shift_mismatch"),
            (json!({"expiresAt": "2026-12-05T02:00:59.000Z"}), "quote_expired"),
        ];
        for (patch, code) in cases {
            let s = Setup::new();
            s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(quote(patch.clone())));
            let e = block_on(s.orchestrator().quote(USDT_TRON, UNITS)).unwrap_err();
            assert_eq!(e.code(), code, "{patch}");
            assert!(s.wallet.calls().is_empty(), "{patch}");
        }
    }

    #[test]
    fn a_send_pays_exactly_the_verified_deposit_and_records_it_first() {
        let s = Setup::new();
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(send_shift(json!({}))));
        let ex = block_on(s.orchestrator().execute("w1", &send())).unwrap();

        assert_eq!((ex.txid.as_deref(), ex.outcome_unknown), (Some("tx-1"), false));
        assert_eq!(s.wallet.calls(), ["own_address", "prepare true 10050000000", "fund d-1"]);
        let body: Value = serde_json::from_slice(s.http.last_request().unwrap().body.as_ref().unwrap()).unwrap();
        assert_eq!(
            body,
            json!({"type": "fixed", "quote_id": "q-1", "settle_address": TRON, "refund_address": LQ}),
            "the refund goes to the wallet"
        );
        let stored = block_on(s.store().get(&ex.record.id)).unwrap().unwrap();
        assert_eq!(stored, ex.record);
        assert_eq!(stored.send_to(), Some(USDT_TRON));
        assert_eq!((stored.deposit_units, stored.funding_txid.as_deref()), (Some(UNITS), Some("tx-1")));
        assert_eq!(stored.funding_op_id.as_deref(), Some("op-1"));
        assert_eq!(stored.counterparty_address, TRON);
        assert_eq!(stored.phase, TransferPhase::AwaitingDeposit);
        // The order reference is only in the encrypted store.
        assert_eq!(stored.shift.provider_id, None);
        let orders = OrderRefStore::new(s.secure.clone(), "w1");
        assert_eq!(block_on(orders.get(&ex.record.id)).unwrap(), OrderRef::new("c3a4e1b2c4d5"));
    }

    #[test]
    fn a_broadcast_without_an_answer_is_a_funded_transfer() {
        let mut s = Setup::new();
        s.wallet.funding = Ok(Funding { txid: Some("tx-u".into()), op_id: Some("op-u".into()), outcome_unknown: true });
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(send_shift(json!({}))));
        let ex = block_on(s.orchestrator().execute("w1", &send())).unwrap();
        assert!(ex.outcome_unknown);
        assert_eq!(ex.record.funding_txid.as_deref(), Some("tx-u"));
    }

    #[test]
    fn every_shift_that_fails_its_check_signs_nothing() {
        let cases = [
            (json!({"settle_address": OTHER_TRON}), "shift_mismatch"),
            (json!({"refund_address": "lq1-attacker"}), "shift_mismatch"),
            (json!({"refund_address": null}), "shift_mismatch"),
            (json!({"deposit_address": TRON}), "shift_mismatch"),
            (json!({"deposit_address": null}), "shift_mismatch"),
            (json!({"deposit_amount": "100.49999999"}), "shift_mismatch"),
            (json!({"settle_network": "solana"}), "shift_mismatch"),
            (json!({"type": "variable"}), "shift_mismatch"),
            (json!({"status": "pending"}), "shift_mismatch"),
            (json!({"settle_memo": "1"}), "shift_mismatch"),
            (json!({"deposit_memo": "1"}), "shift_mismatch"),
            (json!({"expires_at": "2026-12-05T02:00:59Z"}), "quote_expired"),
        ];
        for (patch, code) in cases {
            let s = Setup::new();
            s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(send_shift(patch.clone())));
            let e = block_on(s.orchestrator().execute("w1", &send())).unwrap_err();
            assert_eq!(e.code(), code, "{patch}");
            assert!(!s.wallet.spent(), "{patch}: {:?}", s.wallet.calls());
            assert!(block_on(s.store().list()).unwrap().is_empty(), "{patch}: nothing shown later either");
        }
    }

    #[test]
    fn a_shift_creation_without_an_answer_signs_nothing_and_is_sent_once() {
        let s = Setup::new();
        s.http.on_json(
            HttpMethod::Post,
            SHIFTS,
            503,
            json!({"data": null, "error": "Shift outcome is unknown; do not send funds and try again later"}),
        );
        let e = block_on(s.orchestrator().execute("w1", &send())).unwrap_err();
        assert_eq!(e.code(), "outcome_unknown");
        assert_eq!(s.http.requests().len(), 1);
        assert!(!s.wallet.spent());
        assert!(block_on(s.store().list()).unwrap().is_empty());

        let s = Setup::new();
        s.http.on_error(HttpMethod::Post, SHIFTS, Error::Timeout("read".into()));
        assert_eq!(block_on(s.orchestrator().execute("w1", &send())).unwrap_err().code(), "outcome_unknown");
        assert!(!s.wallet.spent());
    }

    #[test]
    fn a_fee_above_the_accepted_one_signs_nothing() {
        let mut s = Setup::new();
        s.wallet.fee_sat = 401;
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(send_shift(json!({}))));
        let e = block_on(s.orchestrator().execute("w1", &send())).unwrap_err();
        assert_eq!(e, CrossChainError::FeeLimitExceeded { fee_sat: 401, max_fee_sat: 400 });
        assert_eq!(e.code(), "fee_limit_exceeded");
        assert!(!s.wallet.calls().iter().any(|c| c.starts_with("fund")));
        // The shift stays recorded, unfunded: it expires on its own.
        let stored = block_on(s.store().list()).unwrap();
        assert_eq!(stored.len(), 1);
        assert_eq!(stored[0].funding_txid, None);
    }

    #[test]
    fn a_draft_that_pays_another_amount_is_not_signed() {
        let mut s = Setup::new();
        s.wallet.draft_units = Some(UNITS - 1);
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(send_shift(json!({}))));
        let e = block_on(s.orchestrator().execute("w1", &send())).unwrap_err();
        assert_eq!(e.code(), "unexpected");
        assert!(!s.wallet.calls().iter().any(|c| c.starts_with("fund")), "{:?}", s.wallet.calls());
    }

    #[test]
    fn a_shift_that_expires_while_the_send_is_built_is_not_paid() {
        let s = Setup::new();
        // 61 s left at creation; the draft takes 2 s to build.
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(send_shift(json!({"expires_at": "2026-12-05T02:01:01Z"}))));
        let client = SideshiftClient::new(s.http.clone(), StaticToken("jwt"), "https://api.test");
        let wallet = SlowWallet { inner: s.wallet.clone(), clock: s.clock.clone() };
        let late = SideshiftOrchestrator::new(
            client,
            wallet,
            s.kv.clone(),
            s.secure.clone(),
            s.clock.clone(),
            AppNetwork::Mainnet,
        );
        let e = block_on(late.execute("w1", &send())).unwrap_err();
        assert_eq!(e.code(), "quote_expired");
        assert!(!s.wallet.calls().iter().any(|c| c.starts_with("fund")));
    }

    /// A wallet whose draft takes two seconds to build.
    struct SlowWallet {
        inner: FakeWallet,
        clock: Arc<FixedClock>,
    }

    impl CrossChainWallet for SlowWallet {
        fn own_address(&self) -> impl Future<Output = crate::Result<String>> + MaybeSend {
            self.inner.own_address()
        }

        fn estimate_usdt_fee(
            &self,
            destination: &str,
            units: u64,
        ) -> impl Future<Output = crate::Result<u64>> + MaybeSend {
            self.inner.estimate_usdt_fee(destination, units)
        }

        fn prepare_usdt_send(
            &self,
            destination: &str,
            units: u64,
        ) -> impl Future<Output = crate::Result<PreparedFunding>> + MaybeSend {
            self.clock.advance(2_000);
            self.inner.prepare_usdt_send(destination, units)
        }

        fn fund(&self, draft_id: &str, destination: &str) -> impl Future<Output = crate::Result<Funding>> + MaybeSend {
            self.inner.fund(draft_id, destination)
        }
    }

    #[test]
    fn an_unknown_cross_chain_deposit_blocks_a_new_send_and_nothing_else_does() {
        let s = Setup::new();
        let journal = OperationJournal::new(s.kv.clone(), s.clock.clone());
        let summary = OperationSummary { destination: LQ.into(), asset_id: None, amount_sat: UNITS, fee_sat: 300 };
        let unknown = |purpose| {
            let op = block_on(journal.begin_liquid_send(purpose, summary.clone())).unwrap();
            block_on(journal.record_signed(&op.local_id, "t", vec!["p:0".into()], "00".into())).unwrap();
            block_on(journal.record_unknown(&op.local_id, "timeout")).unwrap()
        };
        // An unknown payment or Pix withdrawal does not stop a transfer.
        unknown(SendPurpose::Payment);
        unknown(SendPurpose::PixWithdrawal);
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(send_shift(json!({}))));
        block_on(s.orchestrator().execute("w1", &send())).unwrap();

        let s2 = Setup { http: MockHttp::new(), wallet: FakeWallet::new(), ..s };
        let journal = OperationJournal::new(s2.kv.clone(), s2.clock.clone());
        let op = block_on(journal.begin_liquid_send(SendPurpose::CrossChain, summary)).unwrap();
        block_on(journal.record_signed(&op.local_id, "t", vec!["p:1".into()], "00".into())).unwrap();
        let e = block_on(s2.orchestrator().execute("w1", &send())).unwrap_err();
        assert_eq!(e.code(), "operation_pending");
        assert!(s2.http.requests().is_empty(), "no shift is opened");
        assert!(s2.wallet.calls().is_empty());
    }

    #[test]
    fn a_send_is_refused_before_any_call_when_it_cannot_go() {
        let cases: Vec<(AppNetwork, CrossChainSend, &str)> = vec![
            (AppNetwork::Testnet, send(), "not_available"),
            (AppNetwork::Regtest, send(), "not_available"),
            (
                AppNetwork::Mainnet,
                CrossChainSend { asset: StableAsset::usdc(StableNetwork::Tron), ..send() },
                "not_available",
            ),
            (AppNetwork::Mainnet, CrossChainSend { asset: USDT_LIQUID, ..send() }, "not_available"),
            (AppNetwork::Mainnet, CrossChainSend { destination: OTHER_TRON[1..].into(), ..send() }, "invalid_address"),
            (
                AppNetwork::Mainnet,
                CrossChainSend { asset: StableAsset::usdt(StableNetwork::Solana), ..send() },
                "invalid_address",
            ),
            (AppNetwork::Mainnet, CrossChainSend { asset: USDC_BASE, ..send() }, "invalid_address"),
            (AppNetwork::Mainnet, CrossChainSend { deposit_units: 0, ..send() }, "invalid_input"),
        ];
        for (network, request, code) in cases {
            let s = Setup::new();
            let e = block_on(s.on(network).execute("w1", &request)).unwrap_err();
            assert_eq!(e.code(), code, "{network:?} {request:?}");
            assert!(s.http.requests().is_empty() && s.wallet.calls().is_empty());
        }
        let s = Setup::new();
        assert_eq!(block_on(s.orchestrator().execute("w/1", &send())).unwrap_err().code(), "invalid_input");
        assert!(!block_on(s.on(AppNetwork::Testnet).permissions()).unwrap());
        assert!(s.http.requests().is_empty());
    }

    #[test]
    fn wallet_failures_keep_their_codes() {
        let fee = CrossChainError::wallet(Error::InsufficientFeeAsset { missing_sat: 10 });
        assert_eq!(fee.code(), "insufficient_funds");
        let usdt = CrossChainError::wallet(Error::service(
            ChainId::Liquid,
            "lwk buildAssetTx failed: Insufficient funds: missing 5 units for asset ce09",
        ));
        assert_eq!(usdt.code(), "insufficient_funds");
        let off = CrossChainError::wallet(Error::InvalidState("liquid wallet not connected".into()));
        assert_eq!(off.code(), "not_connected");
        assert_eq!(CrossChainError::wallet(Error::Storage("x".into())).code(), "unexpected");
        let rejected = CrossChainError::backend(Error::Http {
            status: 422,
            body: "Shift rejected by SideShift (QUOTE_EXPIRED): expired".into(),
        });
        assert_eq!(rejected.code(), "provider_rejected");
        assert!(rejected.to_string().starts_with("QUOTE_EXPIRED: "), "{rejected}");
    }

    /// The codes the hosts map to their copy, and the numbers they read
    /// from the message.
    #[test]
    fn refusals_with_a_code_have_a_host_code_and_their_numbers() {
        let refused = |code: &str| {
            CrossChainError::backend(Error::SideshiftRefused(Box::new(SideshiftRefusal {
                status: 400,
                code: code.into(),
                message: "text".into(),
                limit: Some("24.12".into()),
                max_open: Some(5),
                retry_after_secs: Some(540),
            })))
        };
        let cases = [
            ("below_min", "below_min", "limit=24.12; http 400 below_min: text"),
            ("above_max", "above_max", "limit=24.12; http 400 above_max: text"),
            (
                "too_many_open_orders",
                "too_many_open_shifts",
                "max_open=5; retry_after_s=540; http 400 too_many_open_orders: text",
            ),
            ("quote_not_found", "quote_expired", "http 400 quote_not_found: text"),
            ("quote_used", "quote_used", "http 400 quote_used: text"),
            ("creation_in_progress", "creation_in_progress", "http 400 creation_in_progress: text"),
            ("pair_unavailable", "pair_unavailable", "http 400 pair_unavailable: text"),
            ("provider_unavailable_02", "temporarily_unavailable", "http 400 provider_unavailable_02: text"),
            ("provider_unavailable", "unavailable", "http 400 provider_unavailable: text"),
        ];
        for (code, host, detail) in cases {
            let e = refused(code);
            assert_eq!((e.code(), e.to_string().as_str()), (host, detail));
        }
    }

    #[test]
    fn pair_limits_ask_for_a_send_from_usdt_liquid() {
        let s = Setup::new();
        let pair = json!({"min": "20", "max": "60000", "rate": "0.96", "depositCoin": "USDT", "settleCoin": "USDT",
                          "depositNetwork": "liquid", "settleNetwork": "tron"});
        s.http.on_json(
            HttpMethod::Get,
            "https://api.test/sideshift/pair/usdt-liquid/usdt-tron?amount=50",
            200,
            ok(pair),
        );
        let got = block_on(s.orchestrator().pair(USDT_TRON, Some("50")));
        assert_eq!(got.unwrap().min, "20");
        let bad = block_on(s.orchestrator().pair(USDT_TRON, Some("1e3")));
        assert_eq!(bad.unwrap_err().code(), "invalid_input");
        let usdc_tron = StableAsset::usdc(StableNetwork::Tron);
        let off = block_on(s.orchestrator().pair(usdc_tron, None));
        assert_eq!(off.unwrap_err().code(), "not_available");
        assert_eq!(s.http.requests().len(), 1);

        let usdc = json!({"min": "20", "max": "60000", "rate": "0.99", "depositCoin": "USDT", "settleCoin": "USDC",
                          "depositNetwork": "liquid", "settleNetwork": "base"});
        s.http.on_json(HttpMethod::Get, "https://api.test/sideshift/pair/usdt-liquid/usdc-base", 200, ok(usdc));
        let got = block_on(s.orchestrator().pair(USDC_BASE, None));
        assert_eq!(got.unwrap().settle_coin, "USDC");
    }

    #[test]
    fn a_route_outside_the_list_is_not_available_and_asks_nothing() {
        let off = [
            StableAsset::usdc(StableNetwork::Tron),
            StableAsset::usdt(StableNetwork::Polygon),
            StableAsset::usdt(StableNetwork::Arbitrum),
            StableAsset::usdt(StableNetwork::Base),
            StableAsset::usdc(StableNetwork::Liquid),
            USDT_LIQUID,
        ];
        for asset in off {
            assert!(!ROUTES.contains(&asset));
            let s = Setup::new();
            let o = s.orchestrator();
            assert_eq!(block_on(o.quote(asset, UNITS)).unwrap_err().code(), "not_available", "{asset:?}");
            let send = CrossChainSend { asset, ..send() };
            assert_eq!(block_on(o.execute("w1", &send)).unwrap_err().code(), "not_available", "{asset:?}");
            assert_eq!(block_on(o.pair(asset, None)).unwrap_err().code(), "not_available", "{asset:?}");
            assert!(s.http.requests().is_empty() && s.wallet.calls().is_empty(), "{asset:?}");
        }
        // Every route is offered on mainnet, and none off it.
        for asset in ROUTES {
            let s = Setup::new();
            assert!(s.orchestrator().ensure_available(asset).is_ok(), "{asset:?}");
            assert_eq!(s.on(AppNetwork::Testnet).ensure_available(asset).unwrap_err().code(), "not_available");
        }
    }

    /// The USDC-on-Base send of [`usdc_send`], as the backend returns it.
    fn usdc_send_shift(patch: Value) -> Value {
        send_shift(patched(json!({"settle_coin": "USDC", "settle_network": "base", "settle_address": EVM}), patch))
    }

    fn usdc_send() -> CrossChainSend {
        CrossChainSend { asset: USDC_BASE, destination: EVM.into(), ..send() }
    }

    #[test]
    fn a_usdc_quote_and_send_pay_usdt_liquid_for_usdc_on_base() {
        let s = Setup::new();
        s.http.on_json(
            HttpMethod::Post,
            QUOTES,
            200,
            ok(quote(json!({"settleCoin": "USDC", "settleNetwork": "base"}))),
        );
        let q = block_on(s.orchestrator().quote(USDC_BASE, UNITS)).unwrap();
        assert_eq!((q.asset, q.deposit_units, q.settle_amount.as_str()), (USDC_BASE, UNITS, "96.7"));
        let body: Value = serde_json::from_slice(s.http.last_request().unwrap().body.as_ref().unwrap()).unwrap();
        assert_eq!(
            body,
            json!({"deposit_coin": "USDT", "deposit_network": "liquid", "settle_coin": "USDC",
                   "settle_network": "base", "deposit_amount": "100.5"})
        );

        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(usdc_send_shift(json!({}))));
        let ex = block_on(s.orchestrator().execute("w1", &usdc_send())).unwrap();
        assert_eq!(ex.txid.as_deref(), Some("tx-1"));
        assert!(s.wallet.calls().contains(&"prepare true 10050000000".to_owned()), "{:?}", s.wallet.calls());
        let stored = block_on(s.store().get(&ex.record.id)).unwrap().unwrap();
        assert_eq!(stored.send_to(), Some(USDC_BASE));
        assert_eq!(
            (stored.send_to().map(|a| a.coin), stored.counterparty_address.as_str()),
            (Some(StableCoin::Usdc), EVM)
        );
    }

    #[test]
    fn a_quote_or_shift_that_swaps_the_coin_or_the_network_signs_nothing() {
        let quotes = [
            json!({"settleCoin": "USDT", "settleNetwork": "base"}),
            json!({"settleCoin": "USDT", "settleNetwork": "ethereum"}),
            json!({"settleCoin": "USDC", "settleNetwork": "ethereum"}),
            json!({"depositCoin": "USDC", "settleCoin": "USDC", "settleNetwork": "base"}),
        ];
        for patch in quotes {
            let s = Setup::new();
            s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(quote(patch.clone())));
            let e = block_on(s.orchestrator().quote(USDC_BASE, UNITS)).unwrap_err();
            assert_eq!(e.code(), "shift_mismatch", "{patch}");
            assert!(s.wallet.calls().is_empty(), "{patch}");
        }

        let shifts = [
            // USDT where USDC was confirmed, on the same or another network.
            json!({"settle_coin": "USDT"}),
            json!({"settle_coin": "USDT", "settle_network": "ethereum"}),
            // USDC on another EVM network: the same address, another chain.
            json!({"settle_network": "ethereum"}),
            json!({"settle_network": "arbitrum"}),
            // The wallet side is USDT-Liquid, never anything else.
            json!({"deposit_coin": "USDC"}),
        ];
        for patch in shifts {
            let s = Setup::new();
            s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(usdc_send_shift(patch.clone())));
            let e = block_on(s.orchestrator().execute("w1", &usdc_send())).unwrap_err();
            assert_eq!(e.code(), "shift_mismatch", "{patch}");
            assert!(!s.wallet.spent(), "{patch}: {:?}", s.wallet.calls());
            assert!(block_on(s.store().list()).unwrap().is_empty(), "{patch}");
        }

        // A USDT send refuses a shift that settles USDC on the same network.
        let s = Setup::new();
        let usdt_eth = CrossChainSend { asset: StableAsset::usdt(StableNetwork::Ethereum), ..usdc_send() };
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(usdc_send_shift(json!({"settle_network": "ethereum"}))));
        assert_eq!(block_on(s.orchestrator().execute("w1", &usdt_eth)).unwrap_err().code(), "shift_mismatch");
        assert!(!s.wallet.spent());
    }
}
