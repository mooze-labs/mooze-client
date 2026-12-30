//! Quote and run swaps between the wallet's Bitcoin and Liquid wallets
//! through SideShift ([`SwapPair`]).
//!
//! A swap pays a fixed shift from the wallet of departure:
//!
//! 1. a fresh own address on the chain of arrival (settle), an own address
//!    on the chain of departure (refund);
//! 2. fixed shift of the confirmed quote;
//! 3. [`verify_swap_shift`]: the shift must be exactly the one quoted, both
//!    amounts included;
//! 4. record, before anything is signed, and the order reference beside it
//!    in the encrypted store, to follow the shift live;
//! 5. deposit of exactly the verified amount to the verified address: a
//!    Bitcoin send at the reviewed fee rate, or a Liquid send of USDT or
//!    DePix whose fee is L-BTC, or the asset through a SideSwap PayJoin;
//! 6. fees within the accepted maximums;
//! 7. signed and journaled as a SideShift deposit, then broadcast.
//!
//! Nothing is signed when a step before 7 fails. A shift creation that may
//! have opened a shift is never sent again and never funded. While a
//! SideShift deposit of the wallet of departure has an unknown outcome, the
//! journal blocks a new one: it could pay twice.

use std::future::Future;

use super::client::SideshiftClient;
use super::entities::{NewQuoteRequest, NewShiftRequest, SideshiftPair};
use super::orchestrator::{CrossChainError, Funding};
use super::order_ref::{OrderRef, OrderRefStore};
use super::rules::{format_units, parse_rfc3339_ms, parse_units, ShiftMismatch, MIN_FUNDING_WINDOW_MS};
use super::store::{SideshiftStore, TransferRecord};
use super::swap::{verify_swap_shift, SwapAsset, SwapCheck, SwapPair, SWAP_DECIMALS};
use crate::domain::AppNetwork;
use crate::pix::TokenProvider;
use crate::ports::{Clock, HttpClient, KvStore, MaybeSend, MaybeSync, SecureStore};
use crate::store::operations::{At, OperationJournal, SpendKind};

/// What a deposit costs the wallet, besides the amount.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DepositFee {
    /// Network fee the wallet pays: sats of BTC for a Bitcoin deposit, of
    /// L-BTC for a Liquid one. 0 when SideSwap pays it (PayJoin).
    pub network_fee_sat: u64,
    /// Fee in the deposited asset, in its base units, when SideSwap pays
    /// the network fee for it (a PayJoin of a wallet without L-BTC).
    pub asset_fee_units: Option<u64>,
    /// Rate of a Bitcoin deposit, sat/vB. `None` for a Liquid one.
    pub fee_rate_sat_per_vbyte: Option<u64>,
}

/// A deposit built for review. The wallet keeps a Liquid draft until it is
/// signed; a Bitcoin deposit is built again at signing, at the same rate,
/// and refused with a higher fee.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PreparedDeposit {
    pub asset: SwapAsset,
    /// The Liquid draft. `None` for a Bitcoin deposit.
    pub draft_id: Option<String>,
    pub destination: String,
    /// What the deposit pays to the destination.
    pub amount_units: u64,
    pub fee: DepositFee,
}

/// The wallets, as swaps use them. Errors are core errors;
/// [`CrossChainError::wallet`] reads them.
pub trait SwapWallet: MaybeSend + MaybeSync {
    /// A fresh address of the wallet that holds `asset`, of the app
    /// network: where the shift settles.
    fn settle_address(&self, asset: SwapAsset) -> impl Future<Output = crate::Result<String>> + MaybeSend;

    /// An address of the wallet that holds `asset`: where SideShift returns
    /// a deposit it does not swap.
    fn refund_address(&self, asset: SwapAsset) -> impl Future<Output = crate::Result<String>> + MaybeSend;

    /// The Bitcoin rate a deposit of BTC pays, sat/vB: the fast one, since a
    /// fixed shift must see the deposit before its quote expires.
    fn deposit_fee_rate(&self) -> impl Future<Output = crate::Result<u64>> + MaybeSend;

    /// The largest amount of `asset` a deposit can pay, its fees aside.
    fn max_deposit(
        &self,
        asset: SwapAsset,
        fee_rate_sat_per_vbyte: Option<u64>,
    ) -> impl Future<Output = crate::Result<u64>> + MaybeSend;

    /// What a deposit of `units` of `asset` costs, sized against an own
    /// address. Keeps nothing.
    fn estimate_deposit(
        &self,
        asset: SwapAsset,
        units: u64,
        fee_rate_sat_per_vbyte: Option<u64>,
    ) -> impl Future<Output = crate::Result<DepositFee>> + MaybeSend;

    /// Builds a deposit of exactly `units` of `asset` to `destination` for
    /// review.
    fn prepare_deposit(
        &self,
        asset: SwapAsset,
        destination: &str,
        units: u64,
        fee_rate_sat_per_vbyte: Option<u64>,
    ) -> impl Future<Output = crate::Result<PreparedDeposit>> + MaybeSend;

    /// Signs the reviewed deposit as it was built, journals it as a
    /// SideShift deposit and broadcasts it. `Ok` also when the broadcast
    /// outcome is unknown; `Err` only when nothing went out.
    fn fund_deposit(&self, deposit: PreparedDeposit) -> impl Future<Output = crate::Result<Funding>> + MaybeSend;
}

type Outcome<T> = std::result::Result<T, CrossChainError>;

/// Limits and rate of a pair, in base units of the deposited asset.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SwapLimits {
    pub pair: SwapPair,
    pub min_units: u64,
    pub max_units: u64,
    /// Units of the asset received per unit given, as SideShift prints it.
    pub rate: String,
}

/// What the user sees before confirming a swap.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SwapQuote {
    pub quote_id: String,
    pub pair: SwapPair,
    /// What the wallet pays to the shift.
    pub deposit_units: u64,
    /// What arrives in the wallet of arrival, every SideShift fee taken.
    pub settle_units: u64,
    pub rate: String,
    pub expires_at_ms: u64,
    /// What the deposit costs besides the amount.
    pub fee: DepositFee,
}

/// What the user confirmed for a swap.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SwapOrder {
    pub quote_id: String,
    pub pair: SwapPair,
    pub deposit_units: u64,
    pub settle_units: u64,
    /// The rate of a Bitcoin deposit, as quoted.
    pub fee_rate_sat_per_vbyte: Option<u64>,
    /// Highest network fee the user accepts, in sats of the chain's coin.
    pub max_network_fee_sat: u64,
    /// Highest fee in the deposited asset the user accepts. 0 when the
    /// quote had none: a PayJoin is then refused.
    pub max_asset_fee_units: u64,
}

/// A funded swap.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SwapExecution {
    pub record: TransferRecord,
    pub txid: Option<String>,
    /// See [`Funding::outcome_unknown`]. The swap is tracked as funded.
    pub outcome_unknown: bool,
    /// What the deposit cost besides the amount.
    pub fee: DepositFee,
}

/// Quotes, creates and funds swaps.
#[derive(Debug)]
pub struct SideshiftSwapper<H: HttpClient, T: TokenProvider, W, K, S, C> {
    client: SideshiftClient<H, T>,
    wallet: W,
    kv: K,
    /// Encrypted store of the order references.
    secure: S,
    clock: C,
    /// Network of the app: swaps run on mainnet only.
    network: AppNetwork,
}

/// Base units of a SideShift limit, which may carry more decimals than the
/// asset: a minimum rounds up, a maximum down.
fn limit_units(text: &str, round_up: bool) -> Option<u64> {
    let (whole, fraction) = text.split_once('.').unwrap_or((text, ""));
    let digits = SWAP_DECIMALS as usize;
    if fraction.len() <= digits {
        return parse_units(text, SWAP_DECIMALS).ok();
    }
    let (kept, dropped) = fraction.split_at(digits);
    if !dropped.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let units = parse_units(&format!("{whole}.{kept}"), SWAP_DECIMALS).ok()?;
    let inexact = dropped.bytes().any(|b| b != b'0');
    Some(if round_up && inexact { units.checked_add(1)? } else { units })
}

impl<H, T, W, K, S, C> SideshiftSwapper<H, T, W, K, S, C>
where
    H: HttpClient,
    T: TokenProvider,
    W: SwapWallet,
    K: KvStore + Clone,
    S: SecureStore + Clone,
    C: Clock,
{
    pub fn new(client: SideshiftClient<H, T>, wallet: W, kv: K, secure: S, clock: C, network: AppNetwork) -> Self {
        Self { client, wallet, kv, secure, clock, network }
    }

    fn ensure_available(&self) -> Outcome<()> {
        if self.network != AppNetwork::Mainnet {
            return Err(CrossChainError::NotAvailable("swaps through SideShift run on mainnet only".into()));
        }
        Ok(())
    }

    fn store(&self, wallet_id: &str) -> Outcome<SideshiftStore<K>> {
        let store = SideshiftStore::new(self.kv.clone(), wallet_id);
        store.check_wallet_id().map_err(|e| CrossChainError::InvalidInput(e.to_string()))?;
        Ok(store)
    }

    /// The rate a deposit of `asset` is built at: the wallet's for BTC.
    async fn fee_rate(&self, asset: SwapAsset) -> Outcome<Option<u64>> {
        match asset {
            SwapAsset::Btc => Ok(Some(self.wallet.deposit_fee_rate().await.map_err(CrossChainError::wallet)?)),
            SwapAsset::Usdt | SwapAsset::Depix => Ok(None),
        }
    }

    /// Limits and rate of `pair`.
    pub async fn limits(&self, pair: SwapPair) -> Outcome<SwapLimits> {
        self.ensure_available()?;
        let reply: SideshiftPair =
            self.client.pair(&pair.from.pair_id(), &pair.to.pair_id(), None).await.map_err(CrossChainError::backend)?;
        let replied =
            SwapPair::of_sides(&reply.deposit_coin, &reply.deposit_network, &reply.settle_coin, &reply.settle_network);
        if replied != Some(pair) {
            return Err(CrossChainError::ShiftMismatch(ShiftMismatch::PairChanged));
        }
        let unreadable = || CrossChainError::ShiftMismatch(ShiftMismatch::UnreadableAmount);
        let min_units = limit_units(&reply.min, true).ok_or_else(unreadable)?;
        let max_units = limit_units(&reply.max, false).ok_or_else(unreadable)?;
        Ok(SwapLimits { pair, min_units, max_units, rate: reply.rate })
    }

    /// The largest amount the wallet can give in `pair`, its fees aside.
    pub async fn max_deposit(&self, pair: SwapPair) -> Outcome<u64> {
        self.ensure_available()?;
        let rate = self.fee_rate(pair.from).await?;
        self.wallet.max_deposit(pair.from, rate).await.map_err(CrossChainError::wallet)
    }

    /// A fixed-rate quote to give `deposit_units` in `pair`, with what the
    /// deposit costs, sized against an own address.
    ///
    /// SideShift's quote and the wallet's estimate need nothing from each
    /// other: both are asked at once, and the quote is checked first, so a
    /// quote that moved is reported before any error of the wallet. The
    /// estimate spends nothing.
    pub async fn quote(&self, pair: SwapPair, deposit_units: u64) -> Outcome<SwapQuote> {
        self.ensure_available()?;
        if deposit_units == 0 {
            return Err(CrossChainError::InvalidInput("nothing to swap".into()));
        }
        let request = NewQuoteRequest {
            deposit_coin: pair.from.sideshift_coin().to_owned(),
            deposit_network: Some(pair.from.sideshift_network().to_owned()),
            settle_coin: pair.to.sideshift_coin().to_owned(),
            settle_network: Some(pair.to.sideshift_network().to_owned()),
            deposit_amount: Some(format_units(deposit_units, SWAP_DECIMALS)),
            settle_amount: None,
        };
        let asked = async { self.client.request_quote(&request).await.map_err(CrossChainError::backend) };
        let estimated = async {
            let rate = self.fee_rate(pair.from).await?;
            self.wallet.estimate_deposit(pair.from, deposit_units, rate).await.map_err(CrossChainError::wallet)
        };
        let (quote, fee) = futures::join!(asked, estimated);
        let quote = quote?;
        let quoted_pair =
            SwapPair::of_sides(&quote.deposit_coin, &quote.deposit_network, &quote.settle_coin, &quote.settle_network);
        if quoted_pair != Some(pair) {
            return Err(CrossChainError::ShiftMismatch(ShiftMismatch::PairChanged));
        }
        let unreadable = |_| CrossChainError::ShiftMismatch(ShiftMismatch::UnreadableAmount);
        let quoted = parse_units(&quote.deposit_amount, SWAP_DECIMALS).map_err(unreadable)?;
        if quoted != deposit_units {
            let changed = ShiftMismatch::AmountChanged { expected: deposit_units, actual: quoted };
            return Err(CrossChainError::ShiftMismatch(changed));
        }
        let settle_units = parse_units(&quote.settle_amount, SWAP_DECIMALS).map_err(unreadable)?;
        if settle_units == 0 {
            return Err(CrossChainError::ShiftMismatch(ShiftMismatch::UnreadableAmount));
        }
        let expires_at_ms = parse_rfc3339_ms(&quote.expires_at).ok_or(CrossChainError::QuoteExpired)?;
        if expires_at_ms < self.clock.now_ms().saturating_add(MIN_FUNDING_WINDOW_MS) {
            return Err(CrossChainError::QuoteExpired);
        }
        let fee = fee?;
        Ok(SwapQuote { quote_id: quote.id, pair, deposit_units, settle_units, rate: quote.rate, expires_at_ms, fee })
    }

    /// Creates the fixed shift of a confirmed quote, checks it, records it
    /// and pays it. See the module documentation for the order.
    pub async fn execute(&self, wallet_id: &str, order: &SwapOrder) -> Outcome<SwapExecution> {
        self.ensure_available()?;
        let store = self.store(wallet_id)?;
        if order.deposit_units == 0 || order.settle_units == 0 {
            return Err(CrossChainError::InvalidInput("nothing to swap".into()));
        }
        let (from, to) = (order.pair.from, order.pair.to);
        if (from == SwapAsset::Btc) != order.fee_rate_sat_per_vbyte.is_some() {
            return Err(CrossChainError::InvalidInput("a fee rate goes with a Bitcoin deposit only".into()));
        }
        // A deposit that may be out already could be paid twice.
        let journal = OperationJournal::new(self.kv.clone(), At(self.clock.now_ms()));
        let blocking = journal.blocking(from.chain(), SpendKind::CrossChain).await;
        if blocking.map_err(|e| CrossChainError::Unexpected(e.to_string()))?.is_some() {
            return Err(CrossChainError::OperationPending);
        }

        let settle = self.wallet.settle_address(to).await.map_err(CrossChainError::wallet)?;
        let refund = self.wallet.refund_address(from).await.map_err(CrossChainError::wallet)?;
        let request = NewShiftRequest::fixed(order.quote_id.clone(), settle.clone(), Some(refund.clone()));
        let shift = self.client.create_shift(&request).await.map_err(CrossChainError::backend)?;

        let now = self.clock.now_ms();
        let check = SwapCheck {
            pair: order.pair,
            settle_address: &settle,
            refund_address: &refund,
            deposit_units: order.deposit_units,
            settle_units: order.settle_units,
            network: self.network,
            now_ms: now,
        };
        let verified = verify_swap_shift(&check, &shift).map_err(CrossChainError::mismatch)?;
        let order_ref = OrderRef::of(&shift);
        let record =
            TransferRecord::new(wallet_id, order.pair, settle, Some(refund), Some(verified.amount_units), shift, now);
        // Recorded before anything is signed: a restart finds the deposit.
        let record = store.create(record).await.map_err(|e| CrossChainError::Unexpected(e.to_string()))?;
        if let Some(order_ref) = order_ref {
            // Not kept, the first poll gets it from the backend.
            let _ = OrderRefStore::new(self.secure.clone(), wallet_id).save(&record.id, &order_ref).await;
        }

        let prepared = self
            .wallet
            .prepare_deposit(from, &verified.address, verified.amount_units, order.fee_rate_sat_per_vbyte)
            .await
            .map_err(CrossChainError::wallet)?;
        if prepared.asset != from || prepared.destination != verified.address {
            return Err(CrossChainError::Unexpected("the deposit is not the one asked for".into()));
        }
        if prepared.amount_units != verified.amount_units {
            return Err(CrossChainError::Unexpected(format!(
                "the deposit pays {} units, not {}",
                prepared.amount_units, verified.amount_units
            )));
        }
        let fee = prepared.fee;
        if fee.network_fee_sat > order.max_network_fee_sat {
            let (fee_sat, max_fee_sat) = (fee.network_fee_sat, order.max_network_fee_sat);
            return Err(CrossChainError::FeeLimitExceeded { fee_sat, max_fee_sat });
        }
        let asset_fee = fee.asset_fee_units.unwrap_or(0);
        if asset_fee > order.max_asset_fee_units {
            let max_fee_sat = order.max_asset_fee_units;
            return Err(CrossChainError::FeeLimitExceeded { fee_sat: asset_fee, max_fee_sat });
        }
        if self.clock.now_ms().saturating_add(MIN_FUNDING_WINDOW_MS) > verified.expires_at_ms {
            return Err(CrossChainError::QuoteExpired);
        }

        let funding = self.wallet.fund_deposit(prepared).await.map_err(CrossChainError::wallet)?;
        let mut record = record;
        if let Some(txid) = funding.txid.as_deref() {
            // The money left either way; the record already holds the
            // deposit to follow, so a failed write only loses the txid.
            let noted = store.record_funding(&record.id, funding.op_id.as_deref(), txid, self.clock.now_ms()).await;
            if let Ok(Some(funded)) = noted {
                record = funded;
            }
        }
        Ok(SwapExecution { record, txid: funding.txid, outcome_unknown: funding.outcome_unknown, fee })
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use std::sync::{Arc, Mutex};

    use serde_json::{json, Value};

    use super::*;
    use crate::pix::client::tests::StaticToken;
    use crate::ports::HttpMethod;
    use crate::sideshift::store::TransferKind;
    use crate::sideshift::swap::tests::{btc_to_usdt_shift, BC1, BC1_OTHER, LQ, NOW};
    use crate::store::operations::{OperationSummary, SendPurpose};
    use crate::testing::{block_on, FixedClock, MemoryKv, MockHttp};
    use crate::Error;

    const QUOTES: &str = "https://api.test/sideshift/quotes";
    const SHIFTS: &str = "https://api.test/sideshift/shifts";
    const BTC_USDT: SwapPair = SwapPair { from: SwapAsset::Btc, to: SwapAsset::Usdt };
    const DEPIX_BTC: SwapPair = SwapPair { from: SwapAsset::Depix, to: SwapAsset::Btc };

    /// Fake wallets that log every call: the Bitcoin wallet answers
    /// [`BC1`], the Liquid one [`LQ`].
    #[derive(Clone)]
    struct FakeWallet {
        calls: Arc<Mutex<Vec<String>>>,
        fee: DepositFee,
        /// Amount the deposit pays, when it is not the asked one.
        deposit_units: Option<u64>,
        /// What the estimate fails with, if it does.
        estimate_error: Option<Error>,
        funding: std::result::Result<Funding, Error>,
    }

    impl FakeWallet {
        fn new() -> Self {
            Self {
                calls: Arc::default(),
                fee: DepositFee { network_fee_sat: 1_410, asset_fee_units: None, fee_rate_sat_per_vbyte: Some(10) },
                deposit_units: None,
                estimate_error: None,
                funding: Ok(Funding { txid: Some("tx-1".into()), op_id: Some("op-1".into()), outcome_unknown: false }),
            }
        }

        fn calls(&self) -> Vec<String> {
            self.calls.lock().unwrap().clone()
        }

        fn spent(&self) -> bool {
            self.calls().iter().any(|c| c.starts_with("prepare") || c.starts_with("fund"))
        }

        fn log(&self, call: String) {
            self.calls.lock().unwrap().push(call);
        }

        fn address(asset: SwapAsset) -> String {
            match asset {
                SwapAsset::Btc => BC1.to_owned(),
                SwapAsset::Usdt | SwapAsset::Depix => LQ.to_owned(),
            }
        }
    }

    impl SwapWallet for FakeWallet {
        fn settle_address(&self, asset: SwapAsset) -> impl Future<Output = crate::Result<String>> + MaybeSend {
            self.log(format!("settle {asset:?}"));
            std::future::ready(Ok(Self::address(asset)))
        }

        fn refund_address(&self, asset: SwapAsset) -> impl Future<Output = crate::Result<String>> + MaybeSend {
            self.log(format!("refund {asset:?}"));
            std::future::ready(Ok(Self::address(asset)))
        }

        fn deposit_fee_rate(&self) -> impl Future<Output = crate::Result<u64>> + MaybeSend {
            self.log("rate".into());
            std::future::ready(Ok(10))
        }

        fn max_deposit(
            &self,
            asset: SwapAsset,
            rate: Option<u64>,
        ) -> impl Future<Output = crate::Result<u64>> + MaybeSend {
            self.log(format!("max {asset:?} {rate:?}"));
            std::future::ready(Ok(98_590))
        }

        fn estimate_deposit(
            &self,
            asset: SwapAsset,
            units: u64,
            rate: Option<u64>,
        ) -> impl Future<Output = crate::Result<DepositFee>> + MaybeSend {
            self.log(format!("estimate {asset:?} {units} {rate:?}"));
            std::future::ready(self.estimate_error.clone().map_or(Ok(self.fee), Err))
        }

        fn prepare_deposit(
            &self,
            asset: SwapAsset,
            destination: &str,
            units: u64,
            rate: Option<u64>,
        ) -> impl Future<Output = crate::Result<PreparedDeposit>> + MaybeSend {
            self.log(format!("prepare {asset:?} {destination} {units} {rate:?}"));
            std::future::ready(Ok(PreparedDeposit {
                asset,
                draft_id: (asset != SwapAsset::Btc).then(|| "d-1".to_owned()),
                destination: destination.to_owned(),
                amount_units: self.deposit_units.unwrap_or(units),
                fee: self.fee,
            }))
        }

        fn fund_deposit(&self, deposit: PreparedDeposit) -> impl Future<Output = crate::Result<Funding>> + MaybeSend {
            self.log(format!("fund {:?} {:?}", deposit.asset, deposit.draft_id));
            std::future::ready(self.funding.clone())
        }
    }

    type Swapper = SideshiftSwapper<MockHttp, StaticToken, FakeWallet, MemoryKv, MemoryKv, Arc<FixedClock>>;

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

        fn on(&self, network: AppNetwork) -> Swapper {
            let client = SideshiftClient::new(self.http.clone(), StaticToken("jwt"), "https://api.test");
            SideshiftSwapper::new(
                client,
                self.wallet.clone(),
                self.kv.clone(),
                self.secure.clone(),
                self.clock.clone(),
                network,
            )
        }

        fn swapper(&self) -> Swapper {
            self.on(AppNetwork::Mainnet)
        }

        fn store(&self) -> SideshiftStore<MemoryKv> {
            SideshiftStore::new(self.kv.clone(), "w1")
        }

        fn body(&self) -> Value {
            serde_json::from_slice(self.http.last_request().unwrap().body.as_ref().unwrap()).unwrap()
        }
    }

    fn ok(data: Value) -> Value {
        json!({"data": data, "error": null})
    }

    fn patched(mut raw: Value, patch: Value) -> Value {
        for (k, v) in patch.as_object().unwrap() {
            raw[k] = v.clone();
        }
        raw
    }

    fn quote(patch: Value) -> Value {
        patched(
            json!({"id": "q-1", "createdAt": "2026-12-05T02:00:00.000Z", "expiresAt": "2026-12-05T02:15:00.000Z",
                   "depositCoin": "BTC", "settleCoin": "USDT", "depositNetwork": "bitcoin", "settleNetwork": "liquid",
                   "depositAmount": "0.001", "settleAmount": "95.12", "rate": "95120"}),
            patch,
        )
    }

    fn order() -> SwapOrder {
        SwapOrder {
            quote_id: "q-1".into(),
            pair: BTC_USDT,
            deposit_units: 100_000,
            settle_units: 9_512_000_000,
            fee_rate_sat_per_vbyte: Some(10),
            max_network_fee_sat: 1_500,
            max_asset_fee_units: 0,
        }
    }

    #[test]
    fn limits_round_inward_and_must_be_the_asked_pair() {
        let s = Setup::new();
        let url = "https://api.test/sideshift/pair/btc-bitcoin/usdt-liquid";
        let pair = json!({"min": "0.000062061", "max": "1.241190429", "rate": "47410.1",
                          "depositCoin": "BTC", "settleCoin": "USDT", "depositNetwork": "bitcoin", "settleNetwork": "liquid"});
        s.http.on_json(HttpMethod::Get, url, 200, ok(pair.clone()));
        let limits = block_on(s.swapper().limits(BTC_USDT)).unwrap();
        assert_eq!((limits.min_units, limits.max_units), (6_207, 124_119_042));

        let s = Setup::new();
        s.http.on_json(HttpMethod::Get, url, 200, ok(patched(pair, json!({"settleCoin": "DEPIX"}))));
        let e = block_on(s.swapper().limits(BTC_USDT)).unwrap_err();
        assert_eq!(e, CrossChainError::ShiftMismatch(ShiftMismatch::PairChanged));
    }

    #[test]
    fn a_quote_prices_the_amount_and_the_bitcoin_deposit_at_the_fast_rate() {
        let s = Setup::new();
        s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(quote(json!({}))));
        let q = block_on(s.swapper().quote(BTC_USDT, 100_000)).unwrap();
        assert_eq!((q.quote_id.as_str(), q.deposit_units, q.settle_units), ("q-1", 100_000, 9_512_000_000));
        assert_eq!((q.expires_at_ms, q.fee), (NOW + 15 * 60_000, s.wallet.fee));
        let body = s.body();
        assert_eq!(
            (&body["deposit_coin"], &body["deposit_network"], &body["settle_coin"], &body["settle_network"]),
            (&json!("BTC"), &json!("bitcoin"), &json!("USDT"), &json!("liquid"))
        );
        assert_eq!((&body["deposit_amount"], body.get("settle_amount")), (&json!("0.001"), None));
        assert_eq!(s.wallet.calls(), ["rate", "estimate Btc 100000 Some(10)"]);
    }

    #[test]
    fn a_liquid_deposit_is_quoted_without_a_bitcoin_rate() {
        let s = Setup::new();
        let depix = quote(json!({"depositCoin": "DEPIX", "depositNetwork": "liquid", "settleCoin": "BTC",
                                 "settleNetwork": "bitcoin", "depositAmount": "100", "settleAmount": "0.000351"}));
        s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(depix));
        let q = block_on(s.swapper().quote(DEPIX_BTC, 10_000_000_000)).unwrap();
        assert_eq!(q.settle_units, 35_100);
        assert_eq!(s.wallet.calls(), ["estimate Depix 10000000000 None"]);
    }

    #[test]
    fn a_quote_that_moved_is_refused() {
        let cases = [
            (json!({"settleCoin": "DEPIX"}), CrossChainError::ShiftMismatch(ShiftMismatch::PairChanged)),
            (json!({"depositNetwork": "liquid"}), CrossChainError::ShiftMismatch(ShiftMismatch::PairChanged)),
            (
                json!({"depositAmount": "0.002"}),
                CrossChainError::ShiftMismatch(ShiftMismatch::AmountChanged { expected: 100_000, actual: 200_000 }),
            ),
            (json!({"settleAmount": "0"}), CrossChainError::ShiftMismatch(ShiftMismatch::UnreadableAmount)),
            (json!({"settleAmount": "9.5e1"}), CrossChainError::ShiftMismatch(ShiftMismatch::UnreadableAmount)),
            (json!({"expiresAt": "2026-12-05T02:00:30.000Z"}), CrossChainError::QuoteExpired),
        ];
        for (patch, expected) in cases {
            let s = Setup::new();
            s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(quote(patch.clone())));
            assert_eq!(block_on(s.swapper().quote(BTC_USDT, 100_000)).unwrap_err(), expected, "{patch}");
            assert!(!s.wallet.spent(), "{patch}");
        }
    }

    #[test]
    fn the_estimate_is_asked_with_the_quote_and_a_moved_quote_is_reported_first() {
        let mut s = Setup::new();
        s.wallet.estimate_error = Some(Error::InvalidState("liquid wallet not connected".into()));
        s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(quote(json!({"settleCoin": "DEPIX"}))));
        let e = block_on(s.swapper().quote(BTC_USDT, 100_000)).unwrap_err();
        assert_eq!(e, CrossChainError::ShiftMismatch(ShiftMismatch::PairChanged));
        // Asked all the same, while SideShift answered.
        assert_eq!(s.wallet.calls(), ["rate", "estimate Btc 100000 Some(10)"]);

        s.http.on_json(HttpMethod::Post, QUOTES, 200, ok(quote(json!({}))));
        assert_eq!(block_on(s.swapper().quote(BTC_USDT, 100_000)).unwrap_err().code(), "not_connected");
    }

    #[test]
    fn the_deposit_is_estimated_while_sideshift_quotes() {
        let s = Setup::new();
        s.http.on_stall(HttpMethod::Post, QUOTES);
        let swapper = s.swapper();
        assert!(futures::FutureExt::now_or_never(swapper.quote(DEPIX_BTC, 10_000_000_000)).is_none());
        assert_eq!(s.wallet.calls(), ["estimate Depix 10000000000 None"]);
    }

    #[test]
    fn swaps_run_on_mainnet_only_and_ask_nothing_elsewhere() {
        let s = Setup::new();
        let testnet = s.on(AppNetwork::Testnet);
        assert_eq!(block_on(testnet.quote(BTC_USDT, 100_000)).unwrap_err().code(), "not_available");
        assert_eq!(block_on(testnet.limits(BTC_USDT)).unwrap_err().code(), "not_available");
        assert_eq!(block_on(testnet.execute("w1", &order())).unwrap_err().code(), "not_available");
        assert!(s.http.requests().is_empty());
        assert!(s.wallet.calls().is_empty());
    }

    #[test]
    fn a_swap_records_the_checked_shift_then_pays_it() {
        let s = Setup::new();
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(btc_to_usdt_shift()));
        let ex = block_on(s.swapper().execute("w1", &order())).unwrap();
        assert_eq!((ex.txid.as_deref(), ex.outcome_unknown), (Some("tx-1"), false));
        assert_eq!(ex.record.kind, TransferKind::Swap { pair: BTC_USDT });
        assert_eq!((ex.record.counterparty_address.as_str(), ex.record.refund_address.as_deref()), (LQ, Some(BC1)));
        assert_eq!(ex.record.funding_txid.as_deref(), Some("tx-1"));
        // The shift settles to the Liquid wallet and refunds to the Bitcoin
        // one; the deposit goes to the checked address, at the quoted rate.
        let body = s.body();
        assert_eq!((&body["type"], &body["quote_id"]), (&json!("fixed"), &json!("q-1")));
        assert_eq!((&body["settle_address"], &body["refund_address"]), (&json!(LQ), &json!(BC1)));
        assert_eq!(
            s.wallet.calls(),
            ["settle Usdt", "refund Btc", &format!("prepare Btc {BC1_OTHER} 100000 Some(10)"), "fund Btc None"]
        );
        let stored = block_on(s.store().get(&ex.record.id)).unwrap().unwrap();
        assert_eq!(stored.swap_pair(), Some(BTC_USDT));
        assert_eq!(stored.deposit_units, Some(100_000));
        // The order reference is only in the encrypted store.
        assert_eq!(stored.shift.provider_id, None);
        let orders = OrderRefStore::new(s.secure.clone(), "w1");
        assert!(block_on(orders.get(&ex.record.id)).unwrap().is_some());
    }

    #[test]
    fn a_shift_that_moved_is_never_recorded_nor_paid() {
        for (patch, reason) in [
            (json!({"settle_address": BC1_OTHER}), ShiftMismatch::SettleAddressChanged),
            (json!({"refund_address": BC1_OTHER}), ShiftMismatch::RefundAddressChanged),
            (
                json!({"settle_amount": "95"}),
                ShiftMismatch::SettleAmountChanged { expected: 9_512_000_000, actual: 9_500_000_000 },
            ),
            (json!({"deposit_address": LQ}), ShiftMismatch::InvalidDepositAddress),
        ] {
            let s = Setup::new();
            s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(patched(btc_to_usdt_shift(), patch.clone())));
            let e = block_on(s.swapper().execute("w1", &order())).unwrap_err();
            assert_eq!(e, CrossChainError::ShiftMismatch(reason), "{patch}");
            assert!(!s.wallet.spent(), "{patch}");
            assert!(block_on(s.store().list()).unwrap().is_empty(), "{patch}");
        }
    }

    #[test]
    fn fees_above_the_reviewed_ones_stop_the_payment() {
        // A higher Bitcoin fee than the reviewed one.
        let mut s = Setup::new();
        s.wallet.fee.network_fee_sat = 1_501;
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(btc_to_usdt_shift()));
        let e = block_on(s.swapper().execute("w1", &order())).unwrap_err();
        assert_eq!(e, CrossChainError::FeeLimitExceeded { fee_sat: 1_501, max_fee_sat: 1_500 });
        assert!(!s.wallet.calls().iter().any(|c| c.starts_with("fund")));

        // A PayJoin fee that the review did not show.
        let mut s = Setup::new();
        s.wallet.fee =
            DepositFee { network_fee_sat: 0, asset_fee_units: Some(6_222_283), fee_rate_sat_per_vbyte: None };
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(btc_to_usdt_shift()));
        let e = block_on(s.swapper().execute("w1", &order())).unwrap_err();
        assert_eq!(e, CrossChainError::FeeLimitExceeded { fee_sat: 6_222_283, max_fee_sat: 0 });
        assert!(!s.wallet.calls().iter().any(|c| c.starts_with("fund")));

        // A deposit of another amount.
        let mut s = Setup::new();
        s.wallet.deposit_units = Some(99_999);
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(btc_to_usdt_shift()));
        assert_eq!(block_on(s.swapper().execute("w1", &order())).unwrap_err().code(), "unexpected");
        assert!(!s.wallet.calls().iter().any(|c| c.starts_with("fund")));
    }

    #[test]
    fn a_depix_swap_pays_through_a_payjoin_within_the_reviewed_fee() {
        let mut s = Setup::new();
        s.wallet.fee =
            DepositFee { network_fee_sat: 0, asset_fee_units: Some(6_222_283), fee_rate_sat_per_vbyte: None };
        let shift = patched(
            btc_to_usdt_shift(),
            json!({"deposit_coin": "DEPIX", "deposit_network": "liquid", "settle_coin": "BTC", "settle_network": "bitcoin",
                   "settle_address": BC1, "refund_address": LQ, "deposit_address": LQ,
                   "deposit_amount": "100", "settle_amount": "0.000351"}),
        );
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(shift));
        let order = SwapOrder {
            pair: DEPIX_BTC,
            deposit_units: 10_000_000_000,
            settle_units: 35_100,
            fee_rate_sat_per_vbyte: None,
            max_network_fee_sat: 0,
            max_asset_fee_units: 6_300_000,
            ..order()
        };
        let ex = block_on(s.swapper().execute("w1", &order)).unwrap();
        assert_eq!(ex.fee.asset_fee_units, Some(6_222_283));
        assert_eq!(s.wallet.calls().last().map(String::as_str), Some("fund Depix Some(\"d-1\")"));
        assert_eq!(ex.record.refund_address.as_deref(), Some(LQ));
    }

    #[test]
    fn a_pending_deposit_of_the_same_wallet_blocks_a_new_swap() {
        let s = Setup::new();
        let journal = OperationJournal::new(s.kv.clone(), At(NOW));
        let summary = OperationSummary { destination: BC1_OTHER.into(), asset_id: None, amount_sat: 1, fee_sat: 1 };
        let op = block_on(journal.begin_btc_send(SendPurpose::CrossChain, summary)).unwrap();
        block_on(journal.record_signed(&op.local_id, "tx-0", vec![], String::new())).unwrap();

        assert_eq!(block_on(s.swapper().execute("w1", &order())).unwrap_err(), CrossChainError::OperationPending);
        assert!(s.http.requests().is_empty(), "no shift opened");

        // A Liquid deposit is not blocked by a Bitcoin one.
        s.http.on_json(
            HttpMethod::Post,
            SHIFTS,
            200,
            ok(patched(
                btc_to_usdt_shift(),
                json!({"deposit_coin": "DEPIX", "deposit_network": "liquid", "settle_coin": "BTC",
                       "settle_network": "bitcoin", "settle_address": BC1, "refund_address": LQ, "deposit_address": LQ,
                       "deposit_amount": "100", "settle_amount": "0.000351"}),
            )),
        );
        let depix = SwapOrder {
            pair: DEPIX_BTC,
            deposit_units: 10_000_000_000,
            settle_units: 35_100,
            fee_rate_sat_per_vbyte: None,
            ..order()
        };
        assert!(block_on(s.swapper().execute("w1", &depix)).is_ok());
    }

    #[test]
    fn a_rate_goes_with_a_bitcoin_deposit_only() {
        let s = Setup::new();
        let liquid_with_rate = SwapOrder { pair: DEPIX_BTC, ..order() };
        assert_eq!(block_on(s.swapper().execute("w1", &liquid_with_rate)).unwrap_err().code(), "invalid_input");
        let btc_without_rate = SwapOrder { fee_rate_sat_per_vbyte: None, ..order() };
        assert_eq!(block_on(s.swapper().execute("w1", &btc_without_rate)).unwrap_err().code(), "invalid_input");
        assert!(s.http.requests().is_empty());
    }

    #[test]
    fn an_unknown_broadcast_is_tracked_as_funded() {
        let mut s = Setup::new();
        s.wallet.funding = Ok(Funding { txid: Some("tx-9".into()), op_id: Some("op-9".into()), outcome_unknown: true });
        s.http.on_json(HttpMethod::Post, SHIFTS, 200, ok(btc_to_usdt_shift()));
        let ex = block_on(s.swapper().execute("w1", &order())).unwrap();
        assert!(ex.outcome_unknown);
        assert_eq!(ex.record.funding_txid.as_deref(), Some("tx-9"));
    }

    #[test]
    fn the_max_asks_the_wallet_at_the_deposit_rate() {
        let s = Setup::new();
        assert_eq!(block_on(s.swapper().max_deposit(BTC_USDT)).unwrap(), 98_590);
        assert_eq!(block_on(s.swapper().max_deposit(DEPIX_BTC)).unwrap(), 98_590);
        assert_eq!(s.wallet.calls(), ["rate", "max Btc Some(10)", "max Depix None"]);
    }
}
