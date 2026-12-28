//! Fee bumps of the wallet's own unconfirmed Bitcoin sends (BIP125
//! replace-by-fee).
//!
//! A bump pays the same recipients the same amounts from the same coins,
//! at a higher fee rate: the extra fee comes out of the change. It adds no
//! coin, so it cannot pay twice: the bump and the transaction it replaces
//! spend the same coins, and only one of them can confirm.
//!
//! Relay nodes take a replacement that pays a higher rate than the
//! transaction it replaces, and a higher fee by at least the incremental
//! relay fee times its own size. BDK asks the rate to beat the original's
//! by 1 sat/vB, the incremental relay fee of Bitcoin Core before 29.1, so a
//! bump meets the rules of old and new nodes alike.
//!
//! [`crate::wallet::BitcoinWallet::prepare_fee_bump`] builds a bump for
//! review and [`crate::wallet::BitcoinWallet::send_fee_bump`] signs that
//! same transaction, as a send draft is.

use std::fmt;

use crate::{Error, Result};

/// Why the wallet does not bump the fee of a transaction.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum FeeBumpRefusal {
    /// The wallet holds no transaction with that id, or another
    /// transaction already replaced it.
    NotFound,
    /// The transaction is in a block.
    Confirmed,
    /// The transaction does not signal that it may be replaced (BIP125).
    NotReplaceable,
    /// The transaction does not spend only coins of this wallet.
    NotOutgoing,
    /// The transaction funds a peg-in, whose order records its txid.
    PegFunding,
    /// The transaction pays a SideShift shift, which takes one deposit and
    /// records its txid.
    SideshiftDeposit,
    /// Another transaction of the wallet spends one of its outputs, such as
    /// a later send from its change: a bump would cancel that one.
    HasDescendants,
    /// A payment of this wallet has an unknown outcome: no new spend until
    /// it is settled.
    OperationPending,
    /// No output returns change to the wallet: there is nothing to take
    /// the extra fee from.
    NoChange,
    /// The change cannot pay the fee at the rate asked.
    ChangeTooSmall,
    /// The rate does not beat the transaction's own by the incremental
    /// relay fee.
    RateTooLow,
}

impl FeeBumpRefusal {
    /// Stable code, for logs and the hosts.
    pub fn code(self) -> &'static str {
        match self {
            Self::NotFound => "not_found",
            Self::Confirmed => "confirmed",
            Self::NotReplaceable => "not_replaceable",
            Self::NotOutgoing => "not_outgoing",
            Self::PegFunding => "peg_funding",
            Self::SideshiftDeposit => "sideshift_deposit",
            Self::HasDescendants => "has_descendants",
            Self::OperationPending => "operation_pending",
            Self::NoChange => "no_change",
            Self::ChangeTooSmall => "change_too_small",
            Self::RateTooLow => "rate_too_low",
        }
    }
}

impl fmt::Display for FeeBumpRefusal {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.code())
    }
}

impl From<FeeBumpRefusal> for Error {
    fn from(reason: FeeBumpRefusal) -> Self {
        Error::FeeBumpRefused { reason }
    }
}

/// The incremental relay fee a replacement pays over the rate of the
/// transaction it replaces, in sat/kwu: 1 sat/vB.
pub const INCREMENTAL_RELAY_SAT_PER_KWU: u64 = 250;

/// The lowest rate, in sat/kwu, that BDK builds a replacement of a
/// transaction paying `fee_sat` for `weight_wu` at: the transaction's rate,
/// rounded down as BDK reads it, plus the incremental relay fee.
pub fn min_rate_sat_per_kwu(fee_sat: u64, weight_wu: u64) -> u64 {
    fee_sat.saturating_mul(1000) / weight_wu.max(1) + INCREMENTAL_RELAY_SAT_PER_KWU
}

/// A rate in sat/kwu as sat/vB, up to the next tenth: the lowest rate the
/// app's rate editor takes that still meets it.
pub fn sat_per_vb_up(sat_per_kwu: u64) -> f64 {
    sat_per_kwu.div_ceil(25) as f64 / 10.0
}

/// A rate in sat/kwu as sat/vB, down to a tenth.
pub fn sat_per_vb_down(sat_per_kwu: u64) -> f64 {
    (sat_per_kwu / 25) as f64 / 10.0
}

/// Fails with [`FeeBumpRefusal::RateTooLow`] unless a replacement paying
/// `new_fee_sat` for `new_vsize` meets the relay rules over a transaction
/// paying `fee_sat` for `vsize`: a higher rate, and a fee higher by at
/// least the incremental relay fee times its size.
pub fn check_replacement(fee_sat: u64, vsize: u64, new_fee_sat: u64, new_vsize: u64) -> Result<()> {
    let increment = new_vsize.saturating_mul(INCREMENTAL_RELAY_SAT_PER_KWU) / 250;
    let pays_the_increment = new_fee_sat >= fee_sat.saturating_add(increment);
    // new_fee / new_vsize > fee / vsize, without division.
    let higher_rate = u128::from(new_fee_sat) * u128::from(vsize) > u128::from(fee_sat) * u128::from(new_vsize);
    if pays_the_increment && higher_rate {
        Ok(())
    } else {
        Err(FeeBumpRefusal::RateTooLow.into())
    }
}

/// What a fee bump of one unconfirmed send starts from.
#[derive(Debug, Clone, PartialEq)]
pub struct FeeBumpQuote {
    pub txid: String,
    /// The address of the first recipient.
    pub destination: String,
    /// What the recipients receive. A bump keeps it.
    pub amount_sat: u64,
    pub fee_sat: u64,
    pub vsize: u64,
    pub fee_rate_sat_per_vb: f64,
    /// The lowest rate a bump may pay, up to the next tenth of a sat/vB.
    pub min_fee_rate_sat_per_vb: f64,
    /// The change the extra fee comes from; 0 without change.
    pub change_sat: u64,
    /// The highest rate the change can pay, down to a tenth of a sat/vB;
    /// `None` without change.
    pub max_fee_rate_sat_per_vb: Option<f64>,
}

/// A fee bump built for review. The wallet keeps the unsigned transaction;
/// confirming `draft_id` signs that transaction and no other.
#[derive(Debug, Clone, PartialEq)]
pub struct FeeBumpDraft {
    pub draft_id: String,
    /// The transaction the bump replaces.
    pub replaces_txid: String,
    pub destination: String,
    /// What the recipients receive: the same as before the bump.
    pub amount_sat: u64,
    /// The fee of the transaction it replaces.
    pub original_fee_sat: u64,
    /// The fee of the bump, read from the built transaction.
    pub fee_sat: u64,
    /// The rate asked, in sat/vB.
    pub fee_rate_sat_per_vb: f64,
    /// The coins it spends, as `txid:vout`: those of the transaction it
    /// replaces.
    pub inputs: Vec<String>,
    /// After this time the draft can no longer be confirmed.
    pub expires_at_ms: u64,
}

impl FeeBumpDraft {
    /// What the bump pays on top of the fee already offered.
    pub fn extra_fee_sat(&self) -> u64 {
        self.fee_sat.saturating_sub(self.original_fee_sat)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_minimum_rate_beats_the_original_by_one_sat_per_vbyte() {
        // 141 sat for 561 wu (about 1 sat/vB): BDK reads 251 sat/kwu.
        assert_eq!(min_rate_sat_per_kwu(141, 561), 251 + 250);
        // 2 sat/vB exactly.
        assert_eq!(min_rate_sat_per_kwu(282, 564), 500 + 250);
        assert_eq!(sat_per_vb_up(750), 3.0);
        // 501 sat/kwu is 2.004 sat/vB: the editor needs 2.1.
        assert_eq!(sat_per_vb_up(501), 2.1);
        assert_eq!(sat_per_vb_down(501), 2.0);
        assert_eq!(sat_per_vb_down(524), 2.0);
        assert_eq!(sat_per_vb_down(525), 2.1);
    }

    #[test]
    fn a_replacement_pays_a_higher_rate_and_the_increment() {
        // 141 vB at 1 sat/vB, replaced at 2 sat/vB.
        assert!(check_replacement(141, 141, 282, 141).is_ok());
        // One sat short of the increment.
        let short = check_replacement(141, 141, 281, 141).unwrap_err();
        assert_eq!(short, Error::FeeBumpRefused { reason: FeeBumpRefusal::RateTooLow });
        // The same fee, or less.
        assert!(check_replacement(141, 141, 141, 141).is_err());
        assert!(check_replacement(141, 141, 100, 141).is_err());
        // A smaller replacement (the change folded into the fee) still
        // pays the increment over its own size.
        assert!(check_replacement(141, 141, 141 + 110, 110).is_ok());
        assert!(check_replacement(141, 141, 141 + 109, 110).is_err());
        // A higher fee at a lower rate: a bigger transaction.
        assert!(check_replacement(1_000, 100, 1_400, 300).is_err());
    }

    #[test]
    fn refusals_have_stable_codes() {
        let all = [
            FeeBumpRefusal::NotFound,
            FeeBumpRefusal::Confirmed,
            FeeBumpRefusal::NotReplaceable,
            FeeBumpRefusal::NotOutgoing,
            FeeBumpRefusal::PegFunding,
            FeeBumpRefusal::SideshiftDeposit,
            FeeBumpRefusal::HasDescendants,
            FeeBumpRefusal::OperationPending,
            FeeBumpRefusal::NoChange,
            FeeBumpRefusal::ChangeTooSmall,
            FeeBumpRefusal::RateTooLow,
        ];
        let codes: Vec<_> = all.iter().map(|r| r.code()).collect();
        assert_eq!(
            codes,
            [
                "not_found",
                "confirmed",
                "not_replaceable",
                "not_outgoing",
                "peg_funding",
                "sideshift_deposit",
                "has_descendants",
                "operation_pending",
                "no_change",
                "change_too_small",
                "rate_too_low"
            ]
        );
        assert_eq!(Error::from(FeeBumpRefusal::NoChange).to_string(), "fee bump refused: no_change");
    }
}
