//! Pure PIX business rules: fees, amount validation, polling policy,
//! status notifications, history refresh, filters and paging.
//!
//! Deposit amounts are integer cents, as typed and as stored. Fees and the
//! level limits are still `f64` reais.

use std::collections::BTreeSet;

use super::entities::{DepositStatus, PixDeposit, PixStatusEvent, PixTransactionDetails, WithdrawStatus};

// ---------------------------------------------------------------- fees

/// Deposits up to this BRL amount pay the fixed fees.
pub const FIXED_FEE_RATE_THRESHOLD: f64 = 55.00;
/// Fixed Mooze fee in BRL.
pub const FIXED_FEE_MOOZE: f64 = 1.00;
/// Fixed payment processor fee in BRL.
pub const FIXED_FEE_PROCESSOR: f64 = 1.00;
/// Fee multiplier for users with a referral (15% off).
pub const REFERRAL_FEE_FACTOR: f64 = 0.85;
/// Deposits below this BRL amount pay [`FEE_RATE_LOW_PERCENT`].
pub const FEE_RATE_TIER_LIMIT: f64 = 500.0;
/// Percent fee below [`FEE_RATE_TIER_LIMIT`].
pub const FEE_RATE_LOW_PERCENT: f64 = 3.5;
/// Percent fee at or above [`FEE_RATE_TIER_LIMIT`].
pub const FEE_RATE_HIGH_PERCENT: f64 = 3.0;
/// Fee tier bounds `(min, max)` in BRL, as shown in the fee card.
pub const FEE_TIER_BOUNDS: [(f64, f64); 3] = [(20.0, 55.0), (55.0, 500.0), (500.0, 3000.0)];

/// Percent fee rate for a deposit amount in BRL.
pub fn fee_rate_percent(deposit_amount: f64, has_referral: bool) -> f64 {
    let mut rate = if deposit_amount < FEE_RATE_TIER_LIMIT { FEE_RATE_LOW_PERCENT } else { FEE_RATE_HIGH_PERCENT };
    if has_referral {
        rate *= REFERRAL_FEE_FACTOR;
    }
    rate
}

/// Fee in BRL for a deposit amount in BRL.
pub fn fee_amount(deposit_amount: f64, has_referral: bool) -> f64 {
    if deposit_amount <= FIXED_FEE_RATE_THRESHOLD {
        return FIXED_FEE_MOOZE + FIXED_FEE_PROCESSOR;
    }
    deposit_amount / 100.0 * fee_rate_percent(deposit_amount, has_referral)
}

/// BRL amount left after fees. The asset amount is computed from this.
pub fn discounted_deposit_amount(deposit_amount: f64, has_referral: bool) -> f64 {
    if deposit_amount <= FIXED_FEE_RATE_THRESHOLD {
        return deposit_amount - (FIXED_FEE_MOOZE + FIXED_FEE_PROCESSOR);
    }
    deposit_amount - fee_amount(deposit_amount, has_referral) - FIXED_FEE_PROCESSOR
}

/// Fee before the referral discount, from a discounted fee (UI "saved" math).
pub fn fee_before_referral(discounted_fee: f64) -> f64 {
    discounted_fee / REFERRAL_FEE_FACTOR
}

/// Estimated asset amount in whole units: discounted BRL / BRL price.
pub fn estimated_asset_units(deposit_amount: f64, has_referral: bool, quote_brl: f64) -> f64 {
    discounted_deposit_amount(deposit_amount, has_referral) / quote_brl
}

/// Index into [`FEE_TIER_BOUNDS`] for the fee card, or `None` for no amount.
pub fn active_fee_tier(amount: f64) -> Option<usize> {
    if amount <= 0.0 {
        return None;
    }
    if amount <= FIXED_FEE_RATE_THRESHOLD {
        return Some(0);
    }
    let last = FEE_TIER_BOUNDS.len() - 1;
    (1..FEE_TIER_BOUNDS.len()).find(|&i| i == last || amount < FEE_TIER_BOUNDS[i].1)
}

/// The fees of a deposit in whole cents, one per receipt line.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DepositFeesCents {
    /// True up to [`FIXED_FEE_RATE_THRESHOLD`]: both fees are fixed.
    pub fixed: bool,
    /// The Mooze fee: [`FIXED_FEE_MOOZE`], or the percent fee.
    pub mooze_cents: u64,
    /// The payment processor fee, [`FIXED_FEE_PROCESSOR`].
    pub processor_cents: u64,
    /// The Mooze fee without the referral discount minus the fee with it.
    /// 0 without a referral and on the fixed fees.
    pub referral_savings_cents: u64,
}

/// The fees of a deposit of `amount_cents`, in whole cents.
///
/// Same tiers and rates as [`fee_amount`]. The percent fee is rounded from
/// the exact product, not from the `f64` fee, so half a cent always goes
/// up: 3,5% of R$ 57,00 is R$ 1,995, which shows as R$ 2,00.
pub fn deposit_fees_cents(amount_cents: u64, has_referral: bool) -> DepositFeesCents {
    let amount = amount_cents as f64 / 100.0;
    let processor_cents = amount_in_cents(FIXED_FEE_PROCESSOR);
    if amount <= FIXED_FEE_RATE_THRESHOLD {
        return DepositFeesCents {
            fixed: true,
            mooze_cents: amount_in_cents(FIXED_FEE_MOOZE),
            processor_cents,
            referral_savings_cents: 0,
        };
    }
    let percent_fee = |referral| percent_of_cents(amount_cents, fee_rate_percent(amount, referral));
    let mooze_cents = percent_fee(has_referral);
    let referral_savings_cents = if has_referral { percent_fee(false).saturating_sub(mooze_cents) } else { 0 };
    DepositFeesCents { fixed: false, mooze_cents, processor_cents, referral_savings_cents }
}

/// `rate_percent`% of `amount_cents`, to the nearest cent, half a cent up.
///
/// The rate is taken in thousandths of a percent, which holds every rate of
/// the fee rules exactly (3,5% × 0,85 is 2975).
fn percent_of_cents(amount_cents: u64, rate_percent: f64) -> u64 {
    let rate = (rate_percent * 1000.0).round() as u128;
    let cents = (u128::from(amount_cents) * rate + 50_000) / 100_000;
    u64::try_from(cents).unwrap_or(u64::MAX)
}

/// BRL amount to cents, rounded to the nearest cent.
///
/// For reais that stand for whole cents, such as the level limits:
/// `0.29 * 100.0` is 28.999…, so truncation would lose a cent. Negative or
/// NaN input returns 0, and values past `u64::MAX` saturate.
pub fn amount_in_cents(amount_brl: f64) -> u64 {
    let c = (amount_brl * 100.0).round();
    if c > 0.0 {
        c as u64
    } else {
        0
    }
}

// ---------------------------------------------------------------- validation

/// User level limits in BRL, from the user module (`levelsProvider`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct DepositLimits {
    /// Lowest deposit allowed.
    pub absolute_min_limit: f64,
    /// Highest deposit allowed now.
    pub allowed_spending: f64,
}

/// Why a deposit amount is not valid.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DepositValidationError {
    /// Zero or negative amount.
    InvalidAmount,
    /// Below the minimum.
    BelowMinimum,
    /// Above the per-transaction limit.
    AboveTransaction,
    /// Above the remaining limit. [`validate_deposit_amount`] never returns it.
    AboveRemaining,
}

/// Result of [`validate_deposit_amount`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct DepositValidation {
    /// `None` when valid.
    pub error: Option<DepositValidationError>,
    /// The limit that the amount broke, in BRL.
    pub limit_amount: Option<f64>,
}

impl DepositValidation {
    /// True if no error.
    pub fn is_valid(&self) -> bool {
        self.error.is_none()
    }

    fn valid() -> Self {
        Self { error: None, limit_amount: None }
    }

    fn err(error: DepositValidationError, limit: Option<f64>) -> Self {
        Self { error: Some(error), limit_amount: limit }
    }
}

/// Validates a deposit amount in cents.
///
/// The limits are compared in whole cents too, so an amount equal to a
/// limit is always within it.
///
/// Pass `None` for `limits` while levels load or after they fail. Every
/// positive amount is then valid.
pub fn validate_deposit_amount(amount_cents: u64, limits: Option<&DepositLimits>) -> DepositValidation {
    if amount_cents == 0 {
        return DepositValidation::err(DepositValidationError::InvalidAmount, None);
    }
    let Some(l) = limits else { return DepositValidation::valid() };
    if amount_cents < amount_in_cents(l.absolute_min_limit) {
        return DepositValidation::err(DepositValidationError::BelowMinimum, Some(l.absolute_min_limit));
    }
    if amount_cents > amount_in_cents(l.allowed_spending) {
        return DepositValidation::err(DepositValidationError::AboveTransaction, Some(l.allowed_spending));
    }
    DepositValidation::valid()
}

// ---------------------------------------------------------------- deposit polling

/// Time between deposit status polls.
pub const DEPOSIT_POLL_INTERVAL_MS: u64 = 30_000;
/// Local timeout: the Pix charge is valid for 20 minutes, plus a margin.
/// Past it, a deposit that the server still reports `pending` is
/// `expired_local`.
pub const DEPOSIT_LOCAL_TIMEOUT_MS: u64 = 21 * 60_000;
/// First wait between two checks after the local timeout. Each check
/// doubles it, up to [`DEPOSIT_RECHECK_MAX_DELAY_MS`].
pub const DEPOSIT_RECHECK_FIRST_DELAY_MS: u64 = 60_000;
/// Longest wait between two checks after the local timeout.
pub const DEPOSIT_RECHECK_MAX_DELAY_MS: u64 = 60 * 60_000;
/// Polling of a deposit ends this long after its creation, without a
/// status change. The history refresh still updates it.
pub const DEPOSIT_RECHECK_WINDOW_MS: u64 = 7 * 24 * 60 * 60_000;

/// True while the server has not moved the deposit past `pending`. The app
/// polls these deposits, also after a restart.
pub fn awaits_server(status: DepositStatus) -> bool {
    matches!(status, DepositStatus::Pending | DepositStatus::ExpiredLocal)
}

/// Status to store for a server `status` of a deposit created at
/// `created_at_ms`.
///
/// Only the server sets terminal statuses. Its `pending` after the local
/// timeout means "no payment seen yet", not "expired": it becomes
/// `expired_local`.
pub fn status_from_server(status: DepositStatus, created_at_ms: u64, now_ms: u64) -> DepositStatus {
    if status == DepositStatus::Pending && past_local_timeout(created_at_ms, now_ms) {
        DepositStatus::ExpiredLocal
    } else {
        status
    }
}

fn past_local_timeout(created_at_ms: u64, now_ms: u64) -> bool {
    now_ms.saturating_sub(created_at_ms) > DEPOSIT_LOCAL_TIMEOUT_MS
}

/// What the platform must do on a poll tick.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PollTick {
    /// Fetch the status and pass the result to [`DepositPoll::on_fetch`].
    Fetch,
    /// The next check is not due yet. Do nothing.
    Wait,
    /// Polling is over. Do nothing.
    Done,
}

/// Result of one status fetch.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PollStep {
    /// Nothing new, or the fetch failed. Poll again later.
    Continue,
    /// The backend returned no item. Polling stops without an event.
    Stop,
    /// The server moved the deposit past `pending`. Emit and persist this
    /// event. Polling is over.
    Changed(PixStatusEvent),
    /// The local timeout passed with no server status past `pending`. Emit
    /// and persist this `expired_local` event. Polling goes on.
    ExpiredLocal(PixStatusEvent),
}

/// Polling state of one deposit.
///
/// The platform calls [`DepositPoll::tick`] every
/// [`DEPOSIT_POLL_INTERVAL_MS`], starting one interval after creation.
/// Until the local timeout every tick fetches. After it, the checks space
/// out, until [`DEPOSIT_RECHECK_WINDOW_MS`] after creation. Only a server
/// answer ends a deposit: the clock alone never makes it `expired`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DepositPoll {
    /// Deposit being polled.
    pub deposit_id: String,
    /// Deposit creation time. The local timeout counts from it.
    pub started_ms: u64,
    /// No fetch before this time.
    next_fetch_ms: u64,
    /// Wait between two checks after the local timeout. Zero before it.
    recheck_delay_ms: u64,
    /// The `expired_local` event was emitted. It comes once.
    expired_local: bool,
    finished: bool,
}

impl DepositPoll {
    /// Starts polling a new deposit at `now_ms`.
    pub fn new(deposit_id: impl Into<String>, now_ms: u64) -> Self {
        Self {
            deposit_id: deposit_id.into(),
            started_ms: now_ms,
            next_fetch_ms: 0,
            recheck_delay_ms: 0,
            expired_local: false,
            finished: false,
        }
    }

    /// Polls a stored deposit again, after a restart. `None` when the
    /// server already moved it past `pending`, or its window is over. The
    /// first tick fetches.
    pub fn resume(deposit: &PixDeposit, now_ms: u64) -> Option<Self> {
        if !awaits_server(deposit.status) || now_ms.saturating_sub(deposit.created_at_ms) > DEPOSIT_RECHECK_WINDOW_MS {
            return None;
        }
        let mut poll = Self::new(deposit.deposit_id.clone(), deposit.created_at_ms);
        poll.expired_local = deposit.status == DepositStatus::ExpiredLocal;
        Some(poll)
    }

    /// True after a server status change, an empty answer or the end of the
    /// window.
    pub fn is_finished(&self) -> bool {
        self.finished
    }

    /// Time of the first tick.
    pub fn first_tick_at_ms(&self) -> u64 {
        self.started_ms + DEPOSIT_POLL_INTERVAL_MS
    }

    /// Makes the next tick fetch, for an app back in the foreground.
    pub fn fetch_now(&mut self) {
        self.next_fetch_ms = 0;
    }

    /// Stops polling.
    pub fn cancel(&mut self) {
        self.finished = true;
    }

    /// Decides what one tick does.
    pub fn tick(&mut self, now_ms: u64) -> PollTick {
        if self.finished {
            return PollTick::Done;
        }
        if now_ms.saturating_sub(self.started_ms) > DEPOSIT_RECHECK_WINDOW_MS {
            // The deposit keeps its status. The history refresh still updates it.
            self.finished = true;
            return PollTick::Done;
        }
        if now_ms < self.next_fetch_ms {
            return PollTick::Wait;
        }
        PollTick::Fetch
    }

    /// Applies a fetch result, taken at `now_ms`. Pass `None` when the fetch
    /// failed.
    ///
    // NOTE: this reads the first item of the result, not the item with this id.
    pub fn on_fetch(&mut self, result: Option<&[PixTransactionDetails]>, now_ms: u64) -> PollStep {
        if self.finished {
            return PollStep::Stop;
        }
        if let Some(list) = result {
            let Some(first) = list.first() else {
                self.finished = true;
                return PollStep::Stop;
            };
            let status = DepositStatus::from_api_str(&first.status);
            if !awaits_server(status) {
                self.finished = true;
                return PollStep::Changed(PixStatusEvent {
                    deposit_id: self.deposit_id.clone(),
                    status,
                    blockchain_txid: first.blockchain_txid.clone(),
                    asset_amount: first.asset_amount,
                    error_message: None,
                });
            }
        }
        // Still pending, or no answer: the payment may have been made, so
        // the deposit is never expired here.
        if !past_local_timeout(self.started_ms, now_ms) {
            return PollStep::Continue;
        }
        self.recheck_delay_ms = match self.recheck_delay_ms {
            0 => DEPOSIT_RECHECK_FIRST_DELAY_MS,
            d => (d * 2).min(DEPOSIT_RECHECK_MAX_DELAY_MS),
        };
        self.next_fetch_ms = now_ms + self.recheck_delay_ms;
        if self.expired_local {
            return PollStep::Continue;
        }
        self.expired_local = true;
        PollStep::ExpiredLocal(PixStatusEvent::new(self.deposit_id.clone(), DepositStatus::ExpiredLocal))
    }
}

// ---------------------------------------------------------------- notifications

/// Screen the app shows for a status event.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PixNotification {
    /// Show the success screen and refresh user data.
    Success { deposit_id: String },
    /// Show the error screen and refresh user data.
    Failure { deposit_id: String, error_message: Option<String> },
}

/// Statuses that trigger the success screen.
pub const SUCCESS_NOTIFY_STATUSES: [DepositStatus; 3] =
    [DepositStatus::UnderReview, DepositStatus::DepixSent, DepositStatus::Paid];

/// Deduplicating status listener.
#[derive(Debug, Clone, Default)]
pub struct PixNotificationFilter {
    processed: BTreeSet<String>,
}

impl PixNotificationFilter {
    /// Empty filter.
    pub fn new() -> Self {
        Self::default()
    }

    /// Returns the notification for `event`, at most once per deposit.
    pub fn on_event(&mut self, event: &PixStatusEvent) -> Option<PixNotification> {
        if self.processed.contains(&event.deposit_id) {
            return None;
        }
        if SUCCESS_NOTIFY_STATUSES.contains(&event.status) {
            self.processed.insert(event.deposit_id.clone());
            Some(PixNotification::Success { deposit_id: event.deposit_id.clone() })
        } else if event.status == DepositStatus::Failed {
            self.processed.insert(event.deposit_id.clone());
            Some(PixNotification::Failure {
                deposit_id: event.deposit_id.clone(),
                error_message: event.error_message.clone(),
            })
        } else {
            None
        }
    }
}

// ---------------------------------------------------------------- history

/// Statuses the history screen does not refresh from the backend.
pub const HISTORY_TERMINAL_STATUSES: [DepositStatus; 2] = [DepositStatus::Expired, DepositStatus::Refunded];

/// History page size.
pub const HISTORY_PAGE_SIZE: u64 = 50;

/// Most ids one `GET /transactions/status` accepts. It refuses the whole
/// call with more.
pub const MAX_DEPOSIT_STATUS_IDS: usize = 50;

/// Ids of deposits the history screen refreshes, in one status call: past
/// [`MAX_DEPOSIT_STATUS_IDS`], the ones still on their way come first, then
/// the first of the list.
///
// NOTE: this refreshes every non-expired, non-refunded deposit,
// including finished ones.
pub fn deposits_to_refresh(deposits: &[PixDeposit]) -> Vec<String> {
    let mut refreshed: Vec<&PixDeposit> =
        deposits.iter().filter(|d| !HISTORY_TERMINAL_STATUSES.contains(&d.status)).collect();
    if refreshed.len() > MAX_DEPOSIT_STATUS_IDS {
        let ended = |s: DepositStatus| {
            matches!(
                s,
                DepositStatus::Finished
                    | DepositStatus::Completed
                    | DepositStatus::Failed
                    | DepositStatus::Timeout
                    | DepositStatus::FinishedRefund
            )
        };
        refreshed.sort_by_key(|d| ended(d.status));
        refreshed.truncate(MAX_DEPOSIT_STATUS_IDS);
    }
    refreshed.into_iter().map(|d| d.deposit_id.clone()).collect()
}

/// True if a page of `count` items can have a next page.
pub fn history_has_more(count: usize) -> bool {
    count as u64 == HISTORY_PAGE_SIZE
}

/// Offset of the page after `offset`.
pub fn history_next_offset(offset: u64) -> u64 {
    offset + HISTORY_PAGE_SIZE
}

/// History filters.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PixFilters {
    /// CamelCase status name (`underReview`) or `all`. `None` keeps every status.
    pub status: Option<String>,
    /// Asset ids to keep. Empty keeps every asset.
    pub asset_ids: Vec<String>,
    /// Keep deposits created at or after this time.
    pub start_ms: Option<u64>,
    /// Keep deposits created at or before this time. Pass the end of the
    /// selected day (23:59:59.999 local time); the platform knows the zone.
    pub end_of_day_ms: Option<u64>,
    /// Newest first when `None` or `true`.
    pub order_by_most_recent: Option<bool>,
}

/// Filters and sorts deposits.
pub fn apply_filters(deposits: &[PixDeposit], f: &PixFilters) -> Vec<PixDeposit> {
    let mut out: Vec<PixDeposit> = deposits
        .iter()
        .filter(|d| match f.status.as_deref() {
            Some(s) if s != "all" => d.status.camel_name() == s,
            _ => true,
        })
        .filter(|d| f.asset_ids.is_empty() || f.asset_ids.iter().any(|a| a == d.asset.id()))
        .filter(|d| f.start_ms.is_none_or(|s| d.created_at_ms >= s))
        .filter(|d| f.end_of_day_ms.is_none_or(|e| d.created_at_ms <= e))
        .cloned()
        .collect();
    if f.order_by_most_recent.unwrap_or(true) {
        out.sort_by_key(|d| std::cmp::Reverse(d.created_at_ms));
    } else {
        out.sort_by_key(|d| d.created_at_ms);
    }
    out
}

// ---------------------------------------------------------------- withdraw polling

/// Time between withdraw status polls.
pub const WITHDRAW_POLL_INTERVAL_MS: u64 = 3_000;
/// Maximum withdraw status polls.
pub const WITHDRAW_POLL_MAX_ATTEMPTS: u32 = 60;

/// True for `completed` and `failed`.
pub fn is_withdraw_terminal(status: &str) -> bool {
    status == "completed" || status == "failed"
}

/// Withdraw polling state.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct WithdrawPoll {
    attempts: u32,
    done: bool,
}

impl WithdrawPoll {
    /// Fresh state.
    pub fn new() -> Self {
        Self::default()
    }

    /// True if the platform must fetch the status now.
    pub fn should_poll(&self) -> bool {
        !self.done && self.attempts < WITHDRAW_POLL_MAX_ATTEMPTS
    }

    /// Records a result (`None` on error). Returns true to poll again after
    /// [`WITHDRAW_POLL_INTERVAL_MS`].
    pub fn on_result(&mut self, status: Option<&WithdrawStatus>) -> bool {
        if status.is_some_and(|s| is_withdraw_terminal(&s.status)) {
            self.done = true;
            return false;
        }
        self.attempts += 1;
        self.should_poll()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::domain::Asset;

    fn close(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-9
    }

    #[test]
    fn fee_math() {
        assert!(close(fee_amount(55.0, false), 2.0));
        assert!(close(discounted_deposit_amount(50.0, true), 48.0));
        assert!(close(fee_rate_percent(100.0, false), 3.5));
        assert!(close(fee_rate_percent(500.0, false), 3.0));
        assert!(close(fee_rate_percent(100.0, true), 2.975));
        assert!(close(fee_amount(100.0, false), 3.5));
        assert!(close(discounted_deposit_amount(100.0, false), 95.5));
        assert!(close(discounted_deposit_amount(1000.0, false), 969.0));
        assert!(close(fee_before_referral(2.975), 3.5));
        assert!(close(estimated_asset_units(100.0, false, 5.0), 19.1));
    }

    #[test]
    fn fee_tiers() {
        assert_eq!(active_fee_tier(0.0), None);
        assert_eq!(active_fee_tier(55.0), Some(0));
        assert_eq!(active_fee_tier(55.01), Some(1));
        assert_eq!(active_fee_tier(499.99), Some(1));
        assert_eq!(active_fee_tier(500.0), Some(2));
        assert_eq!(active_fee_tier(9000.0), Some(2));
    }

    fn fees(fixed: bool, mooze_cents: u64, referral_savings_cents: u64) -> DepositFeesCents {
        DepositFeesCents { fixed, mooze_cents, processor_cents: 100, referral_savings_cents }
    }

    #[test]
    fn fees_in_cents_at_the_boundaries() {
        for has_referral in [false, true] {
            assert_eq!(deposit_fees_cents(5499, has_referral), fees(true, 100, 0));
            assert_eq!(deposit_fees_cents(5500, has_referral), fees(true, 100, 0));
        }
        // 3,5% of R$ 55,01 is R$ 1,92535; 2,975% is R$ 1,63655.
        assert_eq!(deposit_fees_cents(5501, false), fees(false, 193, 0));
        assert_eq!(deposit_fees_cents(5501, true), fees(false, 164, 29));
        // R$ 499,99 at 3,5% is R$ 17,49965; R$ 500,00 at 3% is R$ 15,00.
        assert_eq!(deposit_fees_cents(49_999, false), fees(false, 1750, 0));
        assert_eq!(deposit_fees_cents(50_000, false), fees(false, 1500, 0));
        assert_eq!(deposit_fees_cents(50_000, true), fees(false, 1275, 225));
    }

    /// Half a cent goes up, also where the `f64` fee rounds down: 3,5% of
    /// R$ 61,00 is R$ 2,135, which the `f64` fee rounds to R$ 2,13.
    #[test]
    fn half_a_cent_of_fee_goes_up() {
        assert_eq!(amount_in_cents(fee_amount(61.0, false)), 213);
        assert_eq!(deposit_fees_cents(6100, false).mooze_cents, 214);
        assert_eq!(deposit_fees_cents(5700, false).mooze_cents, 200);
        // R$ 300,00 with a referral: 2,975% is R$ 8,925, R$ 1,57 less than
        // the R$ 10,50 without it.
        assert_eq!(deposit_fees_cents(30_000, true), fees(false, 893, 157));
        assert_eq!(deposit_fees_cents(30_000, false).mooze_cents, 1050);
    }

    /// Every rate of the rules is a whole number of thousandths of a
    /// percent, so the percent fee in cents is exact.
    #[test]
    fn every_fee_rate_is_exact_in_thousandths_of_a_percent() {
        for (amount, has_referral, thousandths) in
            [(100.0, false, 3500), (100.0, true, 2975), (500.0, false, 3000), (500.0, true, 2550)]
        {
            let rate = fee_rate_percent(amount, has_referral);
            assert_eq!((rate * 1000.0).round(), thousandths as f64);
            assert!((rate * 1000.0 - thousandths as f64).abs() < 1e-9, "{rate}");
        }
    }

    /// A rate a hair off a thousandth, as `f64` math can give, still counts
    /// as that thousandth.
    #[test]
    fn percent_fee_reads_the_rate_to_the_nearest_thousandth() {
        assert_eq!(percent_of_cents(30_000, 2.975), 893);
        assert_eq!(percent_of_cents(30_000, 2.975 - 1e-12), 893);
        assert_eq!(percent_of_cents(30_000, 2.975 + 1e-12), 893);
    }

    /// The fees in cents of every deposit from R$ 0,01 to R$ 5.000,00 follow
    /// the fee rules in reais: same fixed tier, same fee to the nearest cent.
    #[test]
    fn fees_in_cents_follow_the_fee_rules() {
        for cents in 1..=500_000u64 {
            let reais = cents as f64 / 100.0;
            let without = deposit_fees_cents(cents, false);
            for has_referral in [false, true] {
                let f = deposit_fees_cents(cents, has_referral);
                assert_eq!(f.fixed, active_fee_tier(reais) == Some(0), "{cents}");
                assert_eq!(f.processor_cents, 100);
                // What the fees leave is the discounted amount of the rules.
                let left = reais - (f.mooze_cents + f.processor_cents) as f64 / 100.0;
                assert!((left - discounted_deposit_amount(reais, has_referral)).abs() <= 0.005 + 1e-9, "{cents}");
                if f.fixed {
                    assert_eq!((f.mooze_cents, f.referral_savings_cents), (100, 0), "{cents}");
                    continue;
                }
                let fee = fee_amount(reais, has_referral) * 100.0;
                assert!((f.mooze_cents as f64 - fee).abs() <= 0.5 + 1e-6, "{cents}");
                let saved = if has_referral { without.mooze_cents - f.mooze_cents } else { 0 };
                assert_eq!(f.referral_savings_cents, saved, "{cents}");
            }
        }
    }

    #[test]
    fn cents() {
        assert_eq!(amount_in_cents(10.0), 1000);
        assert_eq!(amount_in_cents(0.29), 29);
        assert_eq!(amount_in_cents(64.35), 6435);
        assert_eq!(amount_in_cents(20.06), 2006);
        assert_eq!(amount_in_cents(-1.0), 0);
        assert_eq!(amount_in_cents(f64::NAN), 0);
        assert_eq!(amount_in_cents(f64::INFINITY), u64::MAX);
    }

    /// Every amount from R$ 0,01 to R$ 5.000,00, as reais read from its
    /// decimal text, comes back to its cents.
    #[test]
    fn every_cent_round_trips() {
        for cents in 1..=500_000u64 {
            let reais: f64 = format!("{}.{:02}", cents / 100, cents % 100).parse().unwrap();
            assert_eq!(amount_in_cents(reais), cents, "{reais}");
            assert_eq!(amount_in_cents(cents as f64 / 100.0), cents);
        }
    }

    #[test]
    fn validation() {
        let l = DepositLimits { absolute_min_limit: 20.0, allowed_spending: 3000.0 };
        assert_eq!(validate_deposit_amount(0, Some(&l)).error, Some(DepositValidationError::InvalidAmount));
        assert_eq!(validate_deposit_amount(0, None).error, Some(DepositValidationError::InvalidAmount));
        assert!(validate_deposit_amount(1, None).is_valid());
        let v = validate_deposit_amount(1999, Some(&l));
        assert_eq!(v.error, Some(DepositValidationError::BelowMinimum));
        assert_eq!(v.limit_amount, Some(20.0));
        assert!(validate_deposit_amount(2000, Some(&l)).is_valid());
        assert!(validate_deposit_amount(300_000, Some(&l)).is_valid());
        let v = validate_deposit_amount(300_001, Some(&l));
        assert_eq!(v.error, Some(DepositValidationError::AboveTransaction));
        assert_eq!(v.limit_amount, Some(3000.0));
    }

    /// Limits whose reais are not exact in `f64` hold at their exact cents:
    /// the amount equal to a limit is in, one cent past it is out.
    #[test]
    fn validation_limits_at_exact_cents() {
        for (min, min_cents, max, max_cents) in
            [(0.29, 29, 0.57, 57), (1.13, 113, 64.35, 6435), (19.99, 1999, 20.06, 2006), (20.0, 2000, 4999.99, 499_999)]
        {
            let l = DepositLimits { absolute_min_limit: min, allowed_spending: max };
            let v = validate_deposit_amount(min_cents - 1, Some(&l));
            assert_eq!((v.error, v.limit_amount), (Some(DepositValidationError::BelowMinimum), Some(min)), "{min}");
            assert!(validate_deposit_amount(min_cents, Some(&l)).is_valid(), "{min}");
            assert!(validate_deposit_amount(max_cents, Some(&l)).is_valid(), "{max}");
            let v = validate_deposit_amount(max_cents + 1, Some(&l));
            assert_eq!((v.error, v.limit_amount), (Some(DepositValidationError::AboveTransaction), Some(max)), "{max}");
        }
    }

    fn details(status: &str) -> PixTransactionDetails {
        PixTransactionDetails {
            id: "dep-1".into(),
            status: status.into(),
            amount_in_cents: 1000,
            blockchain_txid: Some("tx".into()),
            asset_amount: Some(42),
        }
    }

    #[test]
    fn poll_transitions() {
        let mut p = DepositPoll::new("dep-1", 0);
        assert_eq!(p.first_tick_at_ms(), 30_000);
        assert_eq!(p.tick(30_000), PollTick::Fetch);
        assert_eq!(p.on_fetch(None, 30_000), PollStep::Continue);
        assert_eq!(p.on_fetch(Some(&[details("pending")]), 60_000), PollStep::Continue);
        match p.on_fetch(Some(&[details("depix_sent")]), 90_000) {
            PollStep::Changed(e) => {
                assert_eq!(e.status, DepositStatus::DepixSent);
                assert_eq!(e.asset_amount, Some(42));
            }
            other => panic!("{other:?}"),
        }
        assert!(p.is_finished());
        assert_eq!(p.tick(120_000), PollTick::Done);

        let mut p = DepositPoll::new("dep-2", 1_000);
        assert_eq!(p.on_fetch(Some(&[]), 31_000), PollStep::Stop);
    }

    const MIN: u64 = 60_000;
    const PAST_TIMEOUT: u64 = DEPOSIT_LOCAL_TIMEOUT_MS + 1;

    #[test]
    fn local_timeout_fetches_and_keeps_a_late_payment() {
        let mut p = DepositPoll::new("dep-1", 0);
        // At 22 minutes the tick asks the server; the clock alone ends nothing.
        assert_eq!(p.tick(22 * MIN), PollTick::Fetch);
        match p.on_fetch(Some(&[details("depix_sent")]), 22 * MIN) {
            PollStep::Changed(e) => assert_eq!(e.status, DepositStatus::DepixSent),
            other => panic!("{other:?}"),
        }
        assert!(p.is_finished());
    }

    #[test]
    fn local_timeout_with_server_pending_is_not_terminal() {
        let mut p = DepositPoll::new("dep-1", 0);
        assert_eq!(p.on_fetch(Some(&[details("pending")]), DEPOSIT_LOCAL_TIMEOUT_MS), PollStep::Continue);
        assert_eq!(p.tick(PAST_TIMEOUT), PollTick::Fetch);
        assert_eq!(
            p.on_fetch(Some(&[details("pending")]), PAST_TIMEOUT),
            PollStep::ExpiredLocal(PixStatusEvent::new("dep-1", DepositStatus::ExpiredLocal))
        );
        assert!(!p.is_finished());

        // The checks back off from one minute to one hour, with one event only.
        let mut now = PAST_TIMEOUT;
        for delay in [1, 2, 4, 8, 16, 32, 60, 60].map(|m| m * MIN) {
            assert_eq!(p.tick(now + delay - 1), PollTick::Wait, "{delay}");
            now += delay;
            assert_eq!(p.tick(now), PollTick::Fetch, "{delay}");
            assert_eq!(p.on_fetch(Some(&[details("pending")]), now), PollStep::Continue);
        }

        // The server alone makes it terminal.
        match p.on_fetch(Some(&[details("expired")]), now) {
            PollStep::Changed(e) => assert_eq!(e.status, DepositStatus::Expired),
            other => panic!("{other:?}"),
        }
        assert!(p.is_finished());
    }

    #[test]
    fn a_failed_fetch_past_the_timeout_is_expired_local() {
        let mut p = DepositPoll::new("dep-1", 0);
        assert_eq!(p.on_fetch(None, 20 * MIN), PollStep::Continue);
        assert_eq!(
            p.on_fetch(None, PAST_TIMEOUT),
            PollStep::ExpiredLocal(PixStatusEvent::new("dep-1", DepositStatus::ExpiredLocal))
        );
        assert_eq!(p.on_fetch(None, PAST_TIMEOUT + MIN), PollStep::Continue);
        assert!(!p.is_finished());
    }

    #[test]
    fn polling_ends_after_the_window_without_an_event() {
        let mut p = DepositPoll::new("dep-1", 0);
        assert_eq!(
            p.on_fetch(None, PAST_TIMEOUT),
            PollStep::ExpiredLocal(PixStatusEvent::new("dep-1", DepositStatus::ExpiredLocal))
        );
        p.fetch_now();
        assert_eq!(p.tick(DEPOSIT_RECHECK_WINDOW_MS), PollTick::Fetch);
        assert_eq!(p.tick(DEPOSIT_RECHECK_WINDOW_MS + 1), PollTick::Done);
        assert!(p.is_finished());
    }

    #[test]
    fn fetch_now_skips_the_wait() {
        let mut p = DepositPoll::new("dep-1", 0);
        p.on_fetch(None, PAST_TIMEOUT);
        assert_eq!(p.tick(PAST_TIMEOUT + 1), PollTick::Wait);
        p.fetch_now();
        assert_eq!(p.tick(PAST_TIMEOUT + 1), PollTick::Fetch);
    }

    #[test]
    fn resume_polls_only_deposits_that_await_the_server() {
        let now = 3 * 24 * 60 * MIN;
        let pending = dep("a", DepositStatus::Pending, Asset::Depix, now - 5 * MIN);
        let mut p = DepositPoll::resume(&pending, now).unwrap();
        assert_eq!((p.deposit_id.as_str(), p.started_ms), ("a", now - 5 * MIN));
        assert_eq!(p.tick(now), PollTick::Fetch);

        // An `expired_local` deposit is checked at once, and not reported again.
        let local = dep("b", DepositStatus::ExpiredLocal, Asset::Depix, 0);
        let mut p = DepositPoll::resume(&local, now).unwrap();
        assert_eq!(p.tick(now), PollTick::Fetch);
        assert_eq!(p.on_fetch(Some(&[details("pending")]), now), PollStep::Continue);
        match p.on_fetch(Some(&[details("paid")]), now) {
            PollStep::Changed(e) => assert_eq!(e.status, DepositStatus::Paid),
            other => panic!("{other:?}"),
        }

        // A stored `pending` past the timeout gets its event on the first check.
        let mut p = DepositPoll::resume(&dep("c", DepositStatus::Pending, Asset::Depix, 0), now).unwrap();
        assert_eq!(
            p.on_fetch(Some(&[details("pending")]), now),
            PollStep::ExpiredLocal(PixStatusEvent::new("c", DepositStatus::ExpiredLocal))
        );

        for status in
            [DepositStatus::DepixSent, DepositStatus::Expired, DepositStatus::Finished, DepositStatus::Unknown]
        {
            assert_eq!(DepositPoll::resume(&dep("d", status, Asset::Depix, now), now), None, "{status:?}");
        }
        let old = dep("e", DepositStatus::ExpiredLocal, Asset::Depix, 0);
        assert!(DepositPoll::resume(&old, DEPOSIT_RECHECK_WINDOW_MS).is_some());
        assert_eq!(DepositPoll::resume(&old, DEPOSIT_RECHECK_WINDOW_MS + 1), None);
    }

    #[test]
    fn server_pending_after_the_timeout_is_stored_as_expired_local() {
        use DepositStatus as S;
        assert_eq!(status_from_server(S::Pending, 0, DEPOSIT_LOCAL_TIMEOUT_MS), S::Pending);
        assert_eq!(status_from_server(S::Pending, 0, PAST_TIMEOUT), S::ExpiredLocal);
        assert_eq!(status_from_server(S::Pending, MIN, PAST_TIMEOUT), S::Pending);
        for s in [S::Expired, S::DepixSent, S::Finished, S::Refunded] {
            assert_eq!(status_from_server(s, 0, PAST_TIMEOUT), s);
        }
    }

    #[test]
    fn notifications_dedupe() {
        let mut f = PixNotificationFilter::new();
        assert_eq!(f.on_event(&PixStatusEvent::new("a", DepositStatus::Pending)), None);
        assert_eq!(
            f.on_event(&PixStatusEvent::new("a", DepositStatus::Paid)),
            Some(PixNotification::Success { deposit_id: "a".into() })
        );
        assert_eq!(f.on_event(&PixStatusEvent::new("a", DepositStatus::Failed)), None);
        let mut e = PixStatusEvent::new("b", DepositStatus::Failed);
        e.error_message = Some("boom".into());
        assert_eq!(
            f.on_event(&e),
            Some(PixNotification::Failure { deposit_id: "b".into(), error_message: Some("boom".into()) })
        );
    }

    fn dep(id: &str, status: DepositStatus, asset: Asset, at: u64) -> PixDeposit {
        PixDeposit {
            deposit_id: id.into(),
            pix_key: "k".into(),
            asset,
            amount_in_cents: 100,
            network: "liquid".into(),
            status,
            created_at_ms: at,
            blockchain_txid: None,
            asset_amount: None,
        }
    }

    #[test]
    fn history_and_filters() {
        let list = vec![
            dep("a", DepositStatus::Expired, Asset::Depix, 10),
            dep("b", DepositStatus::UnderReview, Asset::Lbtc, 30),
            dep("c", DepositStatus::Finished, Asset::Depix, 20),
        ];
        assert_eq!(deposits_to_refresh(&list), vec!["b", "c"]);
        // More than one status call takes: what still moves goes first.
        let mut many: Vec<PixDeposit> =
            (0..60).map(|i| PixDeposit { deposit_id: format!("f{i}"), ..list[0].clone() }).collect();
        for (i, d) in many.iter_mut().enumerate() {
            d.status = if i == 59 { DepositStatus::Processing } else { DepositStatus::Finished };
        }
        let ids = deposits_to_refresh(&many);
        assert_eq!(ids.len(), MAX_DEPOSIT_STATUS_IDS);
        assert_eq!((ids[0].as_str(), ids[1].as_str(), ids[49].as_str()), ("f59", "f0", "f48"));
        assert!(history_has_more(50));
        assert!(!history_has_more(49));
        assert_eq!(history_next_offset(50), 100);

        let ids = |v: Vec<PixDeposit>| v.into_iter().map(|d| d.deposit_id).collect::<Vec<_>>();
        assert_eq!(ids(apply_filters(&list, &PixFilters::default())), vec!["b", "c", "a"]);
        let f = PixFilters { status: Some("underReview".into()), ..Default::default() };
        assert_eq!(ids(apply_filters(&list, &f)), vec!["b"]);
        let f = PixFilters {
            asset_ids: vec![Asset::Depix.id().into()],
            start_ms: Some(10),
            end_of_day_ms: Some(20),
            order_by_most_recent: Some(false),
            ..Default::default()
        };
        assert_eq!(ids(apply_filters(&list, &f)), vec!["a", "c"]);
    }

    #[test]
    fn withdraw_poll() {
        let mut p = WithdrawPoll::new();
        let processing = WithdrawStatus {
            status: "processing".into(),
            withdraw_id: "w".into(),
            txid: None,
            error_message: None,
            completed_at: None,
        };
        assert!(p.should_poll());
        assert!(p.on_result(Some(&processing)));
        assert!(p.on_result(None));
        let done = WithdrawStatus { status: "completed".into(), ..processing.clone() };
        assert!(!p.on_result(Some(&done)));
        assert!(!p.should_poll());

        let mut p = WithdrawPoll::new();
        for _ in 0..59 {
            assert!(p.on_result(None));
        }
        assert!(!p.on_result(None));
    }
}
