//! Pure rules of cross-chain transfers: the phase shown to the user,
//! the polling cadence, decimal amounts, and the checks a shift must pass
//! before the app uses it.
//!
//! The checks are the defence against a swapped address: the app funds a
//! shift, or shows its deposit address, only when the shift the backend
//! returned is exactly the one the user asked for.

use serde::{Deserialize, Serialize};

use crate::domain::{AppNetwork, ChainId};
use crate::payment_request::canonical_address;

use super::entities::{ShiftStatus, ShiftType, SideshiftShift};
use super::networks::{check_external_address, StableAsset, USDT_LIQUID};

/// Decimals of USDT on Liquid.
pub const USDT_LIQUID_DECIMALS: u32 = 8;

/// Least time left before `expires_at` to start funding a shift. A Liquid
/// send needs about one block to be seen.
pub const MIN_FUNDING_WINDOW_MS: u64 = 60_000;

/// Direction of a transfer, seen from the wallet, with the asset on the
/// other side. The wallet side is always [`USDT_LIQUID`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(tag = "direction", content = "asset", rename_all = "snake_case")]
pub enum TransferDirection {
    /// USDT leaves the wallet on Liquid and arrives as `to`.
    Send { to: StableAsset },
    /// `from` leaves another network and arrives in the wallet as USDT on
    /// Liquid.
    Receive { from: StableAsset },
}

impl TransferDirection {
    /// The asset on the other side.
    pub fn external(self) -> StableAsset {
        match self {
            TransferDirection::Send { to } => to,
            TransferDirection::Receive { from } => from,
        }
    }
}

/// The direction of a shift between USDT-Liquid and a stablecoin on another
/// network. `None` for any other pair, USDC on Liquid included.
pub fn transfer_direction(shift: &SideshiftShift) -> Option<TransferDirection> {
    let side = |coin: &Option<String>, network: &Option<String>| {
        StableAsset::from_sideshift(coin.as_deref()?, network.as_deref()?)
    };
    let deposit = side(&shift.deposit_coin, &shift.deposit_network)?;
    let settle = side(&shift.settle_coin, &shift.settle_network)?;
    match (deposit == USDT_LIQUID, settle == USDT_LIQUID) {
        (true, false) if !settle.is_liquid() => Some(TransferDirection::Send { to: settle }),
        (false, true) if !deposit.is_liquid() => Some(TransferDirection::Receive { from: deposit }),
        _ => None,
    }
}

/// What the user sees of a transfer.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TransferPhase {
    /// "Aguardando depósito".
    AwaitingDeposit,
    /// "Depósito detectado".
    DepositDetected,
    /// "Processando conversão".
    Processing,
    /// "Enviando para o destino": sent, not yet confirmed there.
    Sending,
    /// "Concluído": the payment is confirmed on the destination network.
    Completed,
    /// "Reembolso em andamento".
    Refunding,
    /// "Reembolsado".
    Refunded,
    /// "Expirado": ended without a deposit.
    Expired,
    /// "Requer atenção": review, several deposits, a refund without an
    /// address, a late deposit, or a state the app does not know.
    NeedsAttention,
    /// Refused before SideShift created anything. No funds moved.
    Failed,
}

impl TransferPhase {
    /// True when the user has nothing left to wait for.
    pub fn is_terminal(self) -> bool {
        matches!(
            self,
            TransferPhase::Completed | TransferPhase::Refunded | TransferPhase::Expired | TransferPhase::Failed
        )
    }
}

/// The phase of a shift. Completed only once SideShift reports the payment
/// confirmed on the destination network (`settled`), never earlier.
pub fn phase_of(shift: &SideshiftShift) -> TransferPhase {
    match shift.status {
        ShiftStatus::Waiting => TransferPhase::AwaitingDeposit,
        ShiftStatus::Pending => TransferPhase::DepositDetected,
        ShiftStatus::Processing => TransferPhase::Processing,
        ShiftStatus::Settling => TransferPhase::Sending,
        ShiftStatus::Settled => TransferPhase::Completed,
        ShiftStatus::Refund if shift.refund_address.is_some() => TransferPhase::Refunding,
        ShiftStatus::Refunding => TransferPhase::Refunding,
        ShiftStatus::Refunded => TransferPhase::Refunded,
        ShiftStatus::Expired if shift.deposit_hash.is_none() && shift.deposit_received_at.is_none() => {
            TransferPhase::Expired
        }
        ShiftStatus::Rejected => TransferPhase::Failed,
        ShiftStatus::Refund
        | ShiftStatus::Expired
        | ShiftStatus::Creating
        | ShiftStatus::Uncertain
        | ShiftStatus::Review
        | ShiftStatus::Multiple
        | ShiftStatus::Unknown => TransferPhase::NeedsAttention,
    }
}

/// Wait before the next status read, in ms. Zero: the shift is final.
/// Moving states poll at the backend's 15 s refresh; an expired shift keeps
/// a slow poll, because a late deposit is still processed or refunded.
pub fn poll_interval_ms(status: ShiftStatus) -> u64 {
    match status {
        ShiftStatus::Settled | ShiftStatus::Refunded | ShiftStatus::Rejected => 0,
        ShiftStatus::Pending | ShiftStatus::Processing | ShiftStatus::Settling | ShiftStatus::Refunding => 15_000,
        ShiftStatus::Waiting => 30_000,
        ShiftStatus::Expired => 10 * 60_000,
        ShiftStatus::Creating
        | ShiftStatus::Uncertain
        | ShiftStatus::Review
        | ShiftStatus::Refund
        | ShiftStatus::Multiple
        | ShiftStatus::Unknown => 60_000,
    }
}

/// Why a decimal amount was refused.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, thiserror::Error)]
#[serde(rename_all = "snake_case")]
pub enum AmountError {
    #[error("not a plain decimal number")]
    Malformed,
    /// More fraction digits than the asset has: never rounded.
    #[error("more decimals than the asset has")]
    TooPrecise,
    #[error("amount too large")]
    TooLarge,
}

/// Base units of a decimal string (`"100.5"` with 8 decimals is
/// 10_050_000_000). Digits and one dot only; no sign, exponent or spaces.
pub fn parse_units(text: &str, decimals: u32) -> Result<u64, AmountError> {
    let (whole, fraction) = text.split_once('.').unwrap_or((text, ""));
    let digits = |s: &str| s.bytes().all(|b| b.is_ascii_digit());
    if whole.is_empty() || !digits(whole) || !digits(fraction) || (text.contains('.') && fraction.is_empty()) {
        return Err(AmountError::Malformed);
    }
    let fraction = fraction.trim_end_matches('0');
    if fraction.len() > decimals as usize {
        return Err(AmountError::TooPrecise);
    }
    let scale = 10u64.checked_pow(decimals).ok_or(AmountError::TooLarge)?;
    let whole: u64 = whole.parse().map_err(|_| AmountError::TooLarge)?;
    let padded = format!("{fraction:0<width$}", width = decimals as usize);
    let fraction: u64 = if padded.is_empty() { 0 } else { padded.parse().map_err(|_| AmountError::Malformed)? };
    whole.checked_mul(scale).and_then(|w| w.checked_add(fraction)).ok_or(AmountError::TooLarge)
}

/// Decimal string of base units, without trailing zeros.
pub fn format_units(units: u64, decimals: u32) -> String {
    let scale = 10u64.pow(decimals);
    let whole = units / scale;
    let fraction = units % scale;
    if fraction == 0 {
        return whole.to_string();
    }
    let fraction = format!("{fraction:0>width$}", width = decimals as usize);
    format!("{whole}.{}", fraction.trim_end_matches('0'))
}

/// Unix ms of an RFC 3339 time (`2026-12-05T02:15:00.123Z`, `…+00:00`).
/// `None` for anything else or a time before 1970.
pub fn parse_rfc3339_ms(text: &str) -> Option<u64> {
    let bytes = text.as_bytes();
    if bytes.len() < 20 || !matches!(bytes[10], b'T' | b't') {
        return None;
    }
    let num = |range: std::ops::Range<usize>| -> Option<i64> {
        let part = text.get(range)?;
        part.bytes().all(|b| b.is_ascii_digit()).then(|| part.parse().ok())?
    };
    let sep = |i: usize, c: u8| bytes.get(i) == Some(&c);
    if !(sep(4, b'-') && sep(7, b'-') && sep(13, b':') && sep(16, b':')) {
        return None;
    }
    let (year, month, day) = (num(0..4)?, num(5..7)?, num(8..10)?);
    let (hour, minute, second) = (num(11..13)?, num(14..16)?, num(17..19)?);
    if !(1..=12).contains(&month) || day < 1 || day > days_in_month(year, month) || hour > 23 || minute > 59 {
        return None;
    }
    if second > 60 {
        return None;
    }
    let mut rest = &text[19..];
    let mut millis = 0i64;
    if let Some(fraction) = rest.strip_prefix('.') {
        let len = fraction.bytes().take_while(u8::is_ascii_digit).count();
        if len == 0 {
            return None;
        }
        let digits = &fraction[..len.min(3)];
        millis = format!("{digits:0<3}").parse().ok()?;
        rest = &fraction[len..];
    }
    let offset_minutes = match rest {
        "Z" | "z" => 0,
        _ if rest.len() == 6 && matches!(rest.as_bytes()[0], b'+' | b'-') && rest.as_bytes()[3] == b':' => {
            let hours: i64 = rest.get(1..3)?.parse().ok()?;
            let minutes: i64 = rest.get(4..6)?.parse().ok()?;
            if hours > 23 || minutes > 59 {
                return None;
            }
            let total = hours * 60 + minutes;
            if rest.starts_with('-') {
                -total
            } else {
                total
            }
        }
        _ => return None,
    };
    let days = days_from_civil(year, month, day);
    let seconds = days * 86_400 + hour * 3_600 + minute * 60 + second.min(59) - offset_minutes * 60;
    u64::try_from(seconds * 1_000 + millis).ok()
}

fn days_in_month(year: i64, month: i64) -> i64 {
    match month {
        2 if (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    }
}

/// Days since 1970-01-01 (Howard Hinnant's `days_from_civil`).
fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let y = if month <= 2 { year - 1 } else { year };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (month + 9) % 12;
    let doy = (153 * mp + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

/// Why a shift does not match what the user asked for. Nothing may be
/// funded or shown from such a shift.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, thiserror::Error)]
#[serde(tag = "reason", rename_all = "snake_case")]
pub enum ShiftMismatch {
    #[error("the shift no longer waits for a deposit")]
    NotAwaitingDeposit,
    #[error("the shift type changed")]
    TypeChanged,
    #[error("the shift is not the asked pair")]
    PairChanged,
    #[error("the destination address changed")]
    SettleAddressChanged,
    #[error("the destination memo changed")]
    SettleMemoChanged,
    #[error("the refund address changed")]
    RefundAddressChanged,
    #[error("the shift has no deposit address")]
    MissingDepositAddress,
    #[error("the deposit address is not valid on its network")]
    InvalidDepositAddress,
    #[error("a Liquid deposit came with a memo")]
    UnexpectedDepositMemo,
    #[error("the deposit needs a memo and the shift has none")]
    MissingDepositMemo,
    #[error("the deposit amount changed from {expected} to {actual}")]
    AmountChanged { expected: u64, actual: u64 },
    #[error("the deposit amount is outside the shift limits")]
    AmountOutOfRange,
    #[error("the shift amounts are unreadable")]
    UnreadableAmount,
    #[error("the shift expires too soon to be funded")]
    ExpiresTooSoon,
}

/// What the user confirmed for a send (USDT-Liquid -> `to`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SendCheck<'a> {
    /// Coin and network of the destination.
    pub to: StableAsset,
    pub shift_type: ShiftType,
    /// The destination address the user confirmed, as sent.
    pub destination: &'a str,
    pub destination_memo: Option<&'a str>,
    /// The wallet's own Liquid address sent as refund address.
    pub refund_address: &'a str,
    /// USDT base units the user reviewed: the quote's deposit for a fixed
    /// shift, the chosen amount for a variable one.
    pub deposit_units: u64,
    pub network: AppNetwork,
    pub now_ms: u64,
}

/// The Liquid payment that funds a verified send shift.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VerifiedDeposit {
    /// Canonical confidential Liquid address of the app network.
    pub address: String,
    pub amount_units: u64,
    pub expires_at_ms: u64,
}

/// Checks a send shift before the wallet signs anything for it.
pub fn verify_send_shift(check: &SendCheck<'_>, shift: &SideshiftShift) -> Result<VerifiedDeposit, ShiftMismatch> {
    common_checks(shift, check.shift_type)?;
    if transfer_direction(shift) != Some(TransferDirection::Send { to: check.to }) {
        return Err(ShiftMismatch::PairChanged);
    }
    if shift.settle_address != check.destination {
        return Err(ShiftMismatch::SettleAddressChanged);
    }
    if shift.settle_memo.as_deref() != check.destination_memo {
        return Err(ShiftMismatch::SettleMemoChanged);
    }
    if shift.refund_address.as_deref() != Some(check.refund_address) {
        return Err(ShiftMismatch::RefundAddressChanged);
    }
    if shift.deposit_memo.is_some() {
        return Err(ShiftMismatch::UnexpectedDepositMemo);
    }
    let raw = shift.deposit_address.as_deref().ok_or(ShiftMismatch::MissingDepositAddress)?;
    let address = canonical_address(raw, ChainId::Liquid, check.network).ok_or(ShiftMismatch::InvalidDepositAddress)?;
    let units = |value: &Option<String>| -> Result<u64, ShiftMismatch> {
        let value = value.as_deref().ok_or(ShiftMismatch::UnreadableAmount)?;
        parse_units(value, USDT_LIQUID_DECIMALS).map_err(|_| ShiftMismatch::UnreadableAmount)
    };
    match check.shift_type {
        ShiftType::Fixed => {
            let actual = units(&shift.deposit_amount)?;
            if actual != check.deposit_units {
                return Err(ShiftMismatch::AmountChanged { expected: check.deposit_units, actual });
            }
        }
        ShiftType::Variable => {
            let (min, max) = (units(&shift.deposit_min)?, units(&shift.deposit_max)?);
            if !(min..=max).contains(&check.deposit_units) {
                return Err(ShiftMismatch::AmountOutOfRange);
            }
        }
    }
    let expires_at_ms = funding_deadline(shift, check.now_ms)?;
    Ok(VerifiedDeposit { address, amount_units: check.deposit_units, expires_at_ms })
}

/// What the user asked for a receive (`from` -> USDT-Liquid).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReceiveCheck<'a> {
    /// Coin and network of the deposit.
    pub from: StableAsset,
    pub shift_type: ShiftType,
    /// The wallet's own Liquid address the shift settles to.
    pub own_address: &'a str,
    /// The user's address on `from` for refunds, if they gave one.
    pub refund_address: Option<&'a str>,
    /// True if the network of `from` is in `networksWithMemo` (`/coins`).
    pub needs_memo: bool,
    pub now_ms: u64,
}

/// What a verified receive shift asks the sender to do. Amounts are decimal
/// strings of the deposit network, shown as is.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReceiveInstructions {
    pub deposit_address: String,
    pub deposit_memo: Option<String>,
    pub deposit_min: Option<String>,
    pub deposit_max: Option<String>,
    /// Exact amount of a fixed shift.
    pub deposit_amount: Option<String>,
    pub expires_at_ms: u64,
}

/// Checks a receive shift before its deposit address is shown.
pub fn verify_receive_shift(
    check: &ReceiveCheck<'_>,
    shift: &SideshiftShift,
) -> Result<ReceiveInstructions, ShiftMismatch> {
    common_checks(shift, check.shift_type)?;
    if transfer_direction(shift) != Some(TransferDirection::Receive { from: check.from }) {
        return Err(ShiftMismatch::PairChanged);
    }
    if shift.settle_address != check.own_address || shift.settle_memo.is_some() {
        return Err(ShiftMismatch::SettleAddressChanged);
    }
    if shift.refund_address.as_deref() != check.refund_address {
        return Err(ShiftMismatch::RefundAddressChanged);
    }
    let address = shift.deposit_address.as_deref().ok_or(ShiftMismatch::MissingDepositAddress)?;
    check_external_address(check.from.network, address).map_err(|_| ShiftMismatch::InvalidDepositAddress)?;
    if check.needs_memo && shift.deposit_memo.as_deref().is_none_or(str::is_empty) {
        return Err(ShiftMismatch::MissingDepositMemo);
    }
    if check.shift_type == ShiftType::Fixed && shift.deposit_amount.is_none() {
        return Err(ShiftMismatch::UnreadableAmount);
    }
    let expires_at_ms = funding_deadline(shift, check.now_ms)?;
    Ok(ReceiveInstructions {
        deposit_address: address.to_owned(),
        deposit_memo: shift.deposit_memo.clone(),
        deposit_min: shift.deposit_min.clone(),
        deposit_max: shift.deposit_max.clone(),
        deposit_amount: shift.deposit_amount.clone(),
        expires_at_ms,
    })
}

fn common_checks(shift: &SideshiftShift, expected: ShiftType) -> Result<(), ShiftMismatch> {
    if shift.status != ShiftStatus::Waiting {
        return Err(ShiftMismatch::NotAwaitingDeposit);
    }
    if shift.shift_type != expected {
        return Err(ShiftMismatch::TypeChanged);
    }
    Ok(())
}

/// `expires_at` in ms, if at least [`MIN_FUNDING_WINDOW_MS`] away.
fn funding_deadline(shift: &SideshiftShift, now_ms: u64) -> Result<u64, ShiftMismatch> {
    let expires = shift.expires_at.as_deref().and_then(parse_rfc3339_ms).ok_or(ShiftMismatch::ExpiresTooSoon)?;
    if expires < now_ms.saturating_add(MIN_FUNDING_WINDOW_MS) {
        return Err(ShiftMismatch::ExpiresTooSoon);
    }
    Ok(expires)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sideshift::entities::tests::shift_json;
    use crate::sideshift::networks::StableNetwork;
    use serde_json::json;

    // Confidential mainnet Liquid address (LWK test vector).
    const LQ: &str =
        "lq1qqvp9g33gw9y05xava3dvcpq8pnkv82yj3tdnzp547eyp9yrztz2lkyxrhscd55ev4p7lj2n72jtkn5u4xnj4v577c42jhf3ww";
    const TRON: &str = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t";
    const TON: &str = "EQCxE6mUtQJKFnGfaROTKOt1lZbDiiX1kCixRv7Nw2Id_sDs";
    const EVM: &str = "0xdAC17F958D2ee523a2206206994597C13D831ec7";
    const STELLAR: &str = "GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN";
    // 2026-12-05T02:00:00Z
    const NOW: u64 = 1_796_436_000_000;

    fn shift(patch: serde_json::Value) -> SideshiftShift {
        let mut raw = shift_json();
        for (k, v) in patch.as_object().unwrap() {
            raw[k] = v.clone();
        }
        serde_json::from_value(raw).unwrap()
    }

    fn send_shift() -> SideshiftShift {
        shift(json!({"deposit_address": LQ, "refund_address": LQ}))
    }

    fn send_check() -> SendCheck<'static> {
        SendCheck {
            to: StableAsset::usdt(StableNetwork::Tron),
            shift_type: ShiftType::Fixed,
            destination: TRON,
            destination_memo: None,
            refund_address: LQ,
            deposit_units: 10_050_000_000,
            network: AppNetwork::Mainnet,
            now_ms: NOW,
        }
    }

    #[test]
    fn the_test_clock_matches_the_fixture() {
        assert_eq!(parse_rfc3339_ms("2026-12-05T02:00:00Z"), Some(NOW));
        assert!(
            canonical_address(LQ, ChainId::Liquid, AppNetwork::Mainnet).is_some(),
            "fixture must be a real address"
        );
    }

    #[test]
    fn a_matching_send_shift_gives_the_payment_to_sign() {
        let verified = verify_send_shift(&send_check(), &send_shift()).unwrap();
        assert_eq!(verified.amount_units, 10_050_000_000);
        assert_eq!(verified.address, canonical_address(LQ, ChainId::Liquid, AppNetwork::Mainnet).unwrap());
        assert_eq!(verified.expires_at_ms, NOW + 15 * 60_000);
    }

    #[test]
    fn every_send_field_that_moved_is_refused() {
        let other_tron = "TXLAQ63Xg1NAzckPwKHvzw7CSEmLMEqcdj";
        let cases = [
            (json!({"status": "pending"}), ShiftMismatch::NotAwaitingDeposit),
            (json!({"type": "variable"}), ShiftMismatch::TypeChanged),
            (json!({"settle_network": "ethereum"}), ShiftMismatch::PairChanged),
            (json!({"settle_coin": "BTC"}), ShiftMismatch::PairChanged),
            (json!({"deposit_network": "tron"}), ShiftMismatch::PairChanged),
            (json!({"settle_address": other_tron}), ShiftMismatch::SettleAddressChanged),
            (json!({"settle_memo": "1"}), ShiftMismatch::SettleMemoChanged),
            (json!({"refund_address": null}), ShiftMismatch::RefundAddressChanged),
            (json!({"refund_address": "lq1-attacker"}), ShiftMismatch::RefundAddressChanged),
            (json!({"deposit_memo": "x"}), ShiftMismatch::UnexpectedDepositMemo),
            (json!({"deposit_address": null}), ShiftMismatch::MissingDepositAddress),
            (json!({"deposit_address": TRON}), ShiftMismatch::InvalidDepositAddress),
            (
                json!({"deposit_address": "tlq1qq2xvpcvfup5j8zscjq05u2wxxjcyewk7979f3mmz5l7uw5pqmx6xf5xy50hsn6vhkm5euwt72x878eq6zxx2z58hd7zrsg9qn"}),
                ShiftMismatch::InvalidDepositAddress,
            ),
            (
                json!({"deposit_amount": "100.49999999"}),
                ShiftMismatch::AmountChanged { expected: 10_050_000_000, actual: 10_049_999_999 },
            ),
            (json!({"deposit_amount": "100.500000001"}), ShiftMismatch::UnreadableAmount),
            (json!({"deposit_amount": null}), ShiftMismatch::UnreadableAmount),
            (json!({"expires_at": "2026-12-05T02:00:59Z"}), ShiftMismatch::ExpiresTooSoon),
            (json!({"expires_at": null}), ShiftMismatch::ExpiresTooSoon),
            (json!({"expires_at": "soon"}), ShiftMismatch::ExpiresTooSoon),
        ];
        for (patch, expected) in cases {
            let mut s = send_shift();
            let mut raw = serde_json::to_value(&s).unwrap();
            for (k, v) in patch.as_object().unwrap() {
                raw[k] = v.clone();
            }
            s = serde_json::from_value(raw).unwrap();
            assert_eq!(verify_send_shift(&send_check(), &s), Err(expected), "{patch}");
        }
    }

    #[test]
    fn a_variable_send_must_fit_the_limits() {
        let s = shift(json!({"type": "variable", "deposit_address": LQ, "refund_address": LQ,
                             "deposit_min": "20", "deposit_max": "60000", "deposit_amount": null}));
        let mut check = send_check();
        check.shift_type = ShiftType::Variable;
        assert!(verify_send_shift(&check, &s).is_ok());
        check.deposit_units = 1_999_999_999;
        assert_eq!(verify_send_shift(&check, &s), Err(ShiftMismatch::AmountOutOfRange));
        check.deposit_units = 6_000_000_000_001;
        assert_eq!(verify_send_shift(&check, &s), Err(ShiftMismatch::AmountOutOfRange));
    }

    fn receive_shift(patch: serde_json::Value) -> SideshiftShift {
        let base = json!({"type": "variable", "deposit_coin": "USDT", "deposit_network": "ton",
                          "settle_coin": "USDT", "settle_network": "liquid", "settle_address": LQ,
                          "refund_address": null, "deposit_address": TON, "deposit_memo": "12345",
                          "deposit_amount": null, "deposit_min": "3", "deposit_max": "30000"});
        let mut s = serde_json::to_value(shift(base)).unwrap();
        for (k, v) in patch.as_object().unwrap() {
            s[k] = v.clone();
        }
        serde_json::from_value(s).unwrap()
    }

    fn receive_check() -> ReceiveCheck<'static> {
        ReceiveCheck {
            from: StableAsset::usdt(StableNetwork::Ton),
            shift_type: ShiftType::Variable,
            own_address: LQ,
            refund_address: None,
            needs_memo: true,
            now_ms: NOW,
        }
    }

    #[test]
    fn a_matching_receive_shift_gives_the_deposit_instructions() {
        let got = verify_receive_shift(&receive_check(), &receive_shift(json!({}))).unwrap();
        assert_eq!(got.deposit_address, TON);
        assert_eq!(got.deposit_memo.as_deref(), Some("12345"));
        assert_eq!(got.deposit_min.as_deref(), Some("3"));
    }

    #[test]
    fn every_receive_field_that_moved_is_refused() {
        let cases = [
            (json!({"settle_address": "lq1-attacker"}), ShiftMismatch::SettleAddressChanged),
            (json!({"settle_memo": "x"}), ShiftMismatch::SettleAddressChanged),
            (json!({"settle_network": "tron"}), ShiftMismatch::PairChanged),
            (json!({"deposit_network": "solana"}), ShiftMismatch::PairChanged),
            (json!({"refund_address": "EQ-attacker"}), ShiftMismatch::RefundAddressChanged),
            (json!({"deposit_address": TRON}), ShiftMismatch::InvalidDepositAddress),
            (json!({"deposit_address": null}), ShiftMismatch::MissingDepositAddress),
            (json!({"deposit_memo": null}), ShiftMismatch::MissingDepositMemo),
            (json!({"deposit_memo": ""}), ShiftMismatch::MissingDepositMemo),
            (json!({"status": "expired"}), ShiftMismatch::NotAwaitingDeposit),
        ];
        for (patch, expected) in cases {
            assert_eq!(verify_receive_shift(&receive_check(), &receive_shift(patch.clone())), Err(expected), "{patch}");
        }
    }

    #[test]
    fn phases_never_show_completed_before_settlement() {
        let cases = [
            ("waiting", TransferPhase::AwaitingDeposit),
            ("pending", TransferPhase::DepositDetected),
            ("processing", TransferPhase::Processing),
            ("settling", TransferPhase::Sending),
            ("settled", TransferPhase::Completed),
            ("refunding", TransferPhase::Refunding),
            ("refunded", TransferPhase::Refunded),
            ("rejected", TransferPhase::Failed),
            ("review", TransferPhase::NeedsAttention),
            ("multiple", TransferPhase::NeedsAttention),
            ("uncertain", TransferPhase::NeedsAttention),
            ("creating", TransferPhase::NeedsAttention),
            ("something_new", TransferPhase::NeedsAttention),
        ];
        for (status, phase) in cases {
            assert_eq!(phase_of(&shift(json!({"status": status}))), phase, "{status}");
        }
        assert_eq!(phase_of(&shift(json!({"status": "refund"}))), TransferPhase::Refunding);
        assert_eq!(
            phase_of(&shift(json!({"status": "refund", "refund_address": null}))),
            TransferPhase::NeedsAttention
        );
        assert_eq!(phase_of(&shift(json!({"status": "expired"}))), TransferPhase::Expired);
        assert_eq!(phase_of(&shift(json!({"status": "expired", "deposit_hash": "ab"}))), TransferPhase::NeedsAttention);
        for status in ShiftStatus::ALL {
            let phase = phase_of(&shift(json!({"status": status.as_str()})));
            assert_eq!(phase == TransferPhase::Completed, status == ShiftStatus::Settled, "{status:?}");
        }
    }

    #[test]
    fn polling_stops_only_on_final_states() {
        for status in ShiftStatus::ALL {
            assert_eq!(poll_interval_ms(status) == 0, status.is_final(), "{status:?}");
        }
        assert!(poll_interval_ms(ShiftStatus::Settling) >= 15_000, "the backend refreshes after 15 s");
    }

    #[test]
    fn directions_cover_only_usdt_liquid_against_a_route() {
        let tron = StableAsset::usdt(StableNetwork::Tron);
        assert_eq!(transfer_direction(&shift(json!({}))), Some(TransferDirection::Send { to: tron }));
        let receive = shift(json!({"deposit_network": "polygon", "deposit_coin": "USDT0", "settle_network": "liquid"}));
        let polygon = StableAsset::usdt(StableNetwork::Polygon);
        assert_eq!(transfer_direction(&receive), Some(TransferDirection::Receive { from: polygon }));
        let usdc = shift(json!({"settle_coin": "USDC", "settle_network": "base"}));
        let base = StableAsset::usdc(StableNetwork::Base);
        assert_eq!(transfer_direction(&usdc), Some(TransferDirection::Send { to: base }));
        assert_eq!(TransferDirection::Send { to: base }.external(), base);
        let usdc_in = shift(json!({"deposit_coin": "usdc", "deposit_network": "stellar", "settle_network": "liquid"}));
        let stellar = StableAsset::usdc(StableNetwork::Stellar);
        assert_eq!(transfer_direction(&usdc_in), Some(TransferDirection::Receive { from: stellar }));
        for patch in [
            json!({"settle_network": "liquid"}),
            json!({"deposit_coin": "BTC"}),
            json!({"deposit_coin": null}),
            // The Liquid side is USDT, never USDC.
            json!({"deposit_coin": "USDC"}),
            json!({"settle_coin": "USDC", "settle_network": "liquid"}),
            // USDC between two other networks, or a coin on a network it is not offered on.
            json!({"deposit_coin": "USDC", "deposit_network": "ethereum", "settle_coin": "USDC", "settle_network": "base"}),
            json!({"settle_coin": "USDC", "settle_network": "tron"}),
            json!({"settle_coin": "USDT", "settle_network": "base"}),
        ] {
            assert_eq!(transfer_direction(&shift(patch.clone())), None, "{patch}");
        }
    }

    fn usdc_send_check() -> SendCheck<'static> {
        SendCheck { to: StableAsset::usdc(StableNetwork::Base), destination: EVM, ..send_check() }
    }

    fn usdc_send_shift(patch: serde_json::Value) -> SideshiftShift {
        let mut raw = serde_json::to_value(send_shift()).unwrap();
        let base = json!({"settle_coin": "USDC", "settle_network": "base", "settle_address": EVM});
        for (k, v) in base.as_object().unwrap().iter().chain(patch.as_object().unwrap()) {
            raw[k] = v.clone();
        }
        serde_json::from_value(raw).unwrap()
    }

    #[test]
    fn a_usdc_send_checks_the_coin_and_the_network_of_the_destination() {
        let verified = verify_send_shift(&usdc_send_check(), &usdc_send_shift(json!({}))).unwrap();
        assert_eq!(verified.amount_units, 10_050_000_000);
        let cases = [
            // USDT where USDC was asked, on the same or another network.
            json!({"settle_coin": "USDT", "settle_network": "ethereum"}),
            json!({"settle_coin": "USDT"}),
            // USDC on another EVM network: the same address, another chain.
            json!({"settle_network": "ethereum"}),
            json!({"settle_network": "polygon"}),
            // The wallet side must stay USDT-Liquid.
            json!({"deposit_coin": "USDC"}),
        ];
        for patch in cases {
            let got = verify_send_shift(&usdc_send_check(), &usdc_send_shift(patch.clone()));
            assert_eq!(got, Err(ShiftMismatch::PairChanged), "{patch}");
        }
        // A USDT send refuses a shift that settles USDC.
        let check = SendCheck { to: StableAsset::usdt(StableNetwork::Ethereum), ..usdc_send_check() };
        let usdc_eth = usdc_send_shift(json!({"settle_network": "ethereum"}));
        assert_eq!(verify_send_shift(&check, &usdc_eth), Err(ShiftMismatch::PairChanged));
    }

    #[test]
    fn a_stellar_receive_needs_its_memo_and_checks_the_coin() {
        let check = ReceiveCheck { from: StableAsset::usdc(StableNetwork::Stellar), ..receive_check() };
        let patch = json!({"deposit_coin": "USDC", "deposit_network": "stellar", "deposit_address": STELLAR});
        let got = verify_receive_shift(&check, &receive_shift(patch.clone())).unwrap();
        assert_eq!((got.deposit_address.as_str(), got.deposit_memo.as_deref()), (STELLAR, Some("12345")));
        let mut missing = patch.clone();
        missing["deposit_memo"] = json!(null);
        assert_eq!(verify_receive_shift(&check, &receive_shift(missing)), Err(ShiftMismatch::MissingDepositMemo));
        let mut usdt = patch.clone();
        usdt["deposit_coin"] = json!("USDT");
        assert_eq!(verify_receive_shift(&check, &receive_shift(usdt)), Err(ShiftMismatch::PairChanged));
        let mut ton_address = patch;
        ton_address["deposit_address"] = json!(TON);
        assert_eq!(
            verify_receive_shift(&check, &receive_shift(ton_address)),
            Err(ShiftMismatch::InvalidDepositAddress)
        );
    }

    #[test]
    fn amounts_are_exact_integers() {
        assert_eq!(parse_units("100.5", 8), Ok(10_050_000_000));
        assert_eq!(parse_units("0.00000001", 8), Ok(1));
        assert_eq!(parse_units("20", 8), Ok(2_000_000_000));
        assert_eq!(parse_units("1.10000000000", 8), Ok(110_000_000), "trailing zeros are not precision");
        assert_eq!(parse_units("0.000000001", 8), Err(AmountError::TooPrecise));
        for bad in ["", ".5", "5.", "-1", "1e3", " 1", "1,5", "1.2.3", "+1"] {
            assert_eq!(parse_units(bad, 8), Err(AmountError::Malformed), "{bad:?}");
        }
        assert_eq!(parse_units("184467440737.09551616", 8), Err(AmountError::TooLarge));
        assert_eq!(parse_units("99999999999999999999999", 8), Err(AmountError::TooLarge));
        assert_eq!(parse_units("7", 0), Ok(7));
        assert_eq!(format_units(10_050_000_000, 8), "100.5");
        assert_eq!(format_units(1, 8), "0.00000001");
        assert_eq!(format_units(2_000_000_000, 8), "20");
        for units in [0, 1, 99, 123_456_789, u64::MAX] {
            assert_eq!(parse_units(&format_units(units, 8), 8), Ok(units));
        }
    }

    #[test]
    fn rfc3339_times_parse_with_offsets_and_fractions() {
        assert_eq!(parse_rfc3339_ms("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(parse_rfc3339_ms("2026-12-05T02:15:00.123Z"), Some(NOW + 15 * 60_000 + 123));
        assert_eq!(parse_rfc3339_ms("2026-12-05T02:15:00.1234567Z"), Some(NOW + 15 * 60_000 + 123));
        assert_eq!(parse_rfc3339_ms("2026-12-04T23:00:00-03:00"), Some(NOW));
        assert_eq!(parse_rfc3339_ms("2024-02-29T00:00:00Z"), Some(1_709_164_800_000));
        for bad in [
            "2026-12-05",
            "2026-12-05 02:00:00Z",
            "2026-13-05T02:00:00Z",
            "2025-02-29T00:00:00Z",
            "2026-12-05T24:00:00Z",
            "2026-12-05T02:00:00",
            "2026-12-05T02:00:00.Z",
            "2026-12-05T02:00:00+0000",
            "1969-12-31T23:59:59Z",
            "２０２６-12-05T02:00:00Z",
        ] {
            assert_eq!(parse_rfc3339_ms(bad), None, "{bad}");
        }
    }
}
