//! Swaps between the wallet's two chains through SideShift: BTC on Bitcoin
//! against USDT or DePix on Liquid, both ways.
//!
//! Both sides are the user's own wallets. The shift settles to a fresh
//! address of the wallet on the chain of arrival, and refunds to an address
//! of the wallet on the chain of departure: the user types no address.
//!
//! Coin and network ids come from SideShift `GET /v2/coins` (checked on
//! 2026-12-28): `BTC` on `bitcoin`, `USDT` and `DEPIX` on `liquid`, with the
//! Liquid asset ids of the core. The Mooze backend allows exactly these
//! pairs (`BITCOIN_SIDE` against `LIQUID_SIDE`).
//!
//! [`verify_swap_shift`] is the defence against a swapped address or
//! amount: the wallet pays a shift only when it is exactly the one quoted.

use serde::{Deserialize, Serialize};

use crate::domain::{AppNetwork, ChainId, BTC_ASSET_ID, DEPIX_ASSET_ID, USDT_ASSET_ID};
use crate::payment_request::canonical_address;

use super::entities::{ShiftType, SideshiftShift};
use super::rules::{common_checks, funding_deadline, parse_units, ShiftMismatch, VerifiedDeposit};

/// Decimals of every swap asset: BTC, USDT-Liquid and DePix.
pub const SWAP_DECIMALS: u32 = 8;

/// One side of a swap.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SwapAsset {
    /// BTC on Bitcoin, in the wallet's Bitcoin wallet.
    Btc,
    /// USDT on Liquid.
    Usdt,
    /// DePix on Liquid.
    Depix,
}

impl SwapAsset {
    /// Every swap asset.
    pub const ALL: [SwapAsset; 3] = [SwapAsset::Btc, SwapAsset::Usdt, SwapAsset::Depix];

    /// SideShift coin ticker.
    pub fn sideshift_coin(self) -> &'static str {
        match self {
            SwapAsset::Btc => "BTC",
            SwapAsset::Usdt => "USDT",
            SwapAsset::Depix => "DEPIX",
        }
    }

    /// SideShift network id.
    pub fn sideshift_network(self) -> &'static str {
        match self {
            SwapAsset::Btc => "bitcoin",
            SwapAsset::Usdt | SwapAsset::Depix => "liquid",
        }
    }

    /// The wallet that holds the asset.
    pub fn chain(self) -> ChainId {
        match self {
            SwapAsset::Btc => ChainId::Bitcoin,
            SwapAsset::Usdt | SwapAsset::Depix => ChainId::Liquid,
        }
    }

    /// Asset id of the app (mainnet): `btc-native-blockchain` for BTC.
    pub fn asset_id(self) -> &'static str {
        match self {
            SwapAsset::Btc => BTC_ASSET_ID,
            SwapAsset::Usdt => USDT_ASSET_ID,
            SwapAsset::Depix => DEPIX_ASSET_ID,
        }
    }

    /// `coin-network` id of the backend pair route, for example
    /// `btc-bitcoin`.
    pub fn pair_id(self) -> String {
        format!("{}-{}", self.sideshift_coin().to_ascii_lowercase(), self.sideshift_network())
    }

    /// The asset of a SideShift coin and network. Ids compare without case.
    pub fn from_sideshift(coin: &str, network: &str) -> Option<Self> {
        let (coin, network) = (coin.trim(), network.trim());
        Self::ALL.into_iter().find(|a| {
            a.sideshift_coin().eq_ignore_ascii_case(coin) && a.sideshift_network().eq_ignore_ascii_case(network)
        })
    }
}

/// What a swap gives and what it gets: BTC against USDT or DePix.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct SwapPair {
    pub from: SwapAsset,
    pub to: SwapAsset,
}

impl SwapPair {
    /// The pairs the app offers.
    pub const ALL: [SwapPair; 4] = [
        SwapPair { from: SwapAsset::Btc, to: SwapAsset::Usdt },
        SwapPair { from: SwapAsset::Btc, to: SwapAsset::Depix },
        SwapPair { from: SwapAsset::Usdt, to: SwapAsset::Btc },
        SwapPair { from: SwapAsset::Depix, to: SwapAsset::Btc },
    ];

    /// The pair, if the app offers it: one side BTC, the other USDT or
    /// DePix.
    pub fn new(from: SwapAsset, to: SwapAsset) -> Option<Self> {
        let pair = Self { from, to };
        Self::ALL.contains(&pair).then_some(pair)
    }

    /// The pair of a shift, if the app offers it.
    pub fn of_shift(shift: &SideshiftShift) -> Option<Self> {
        let side = |coin: &Option<String>, network: &Option<String>| {
            SwapAsset::from_sideshift(coin.as_deref()?, network.as_deref()?)
        };
        Self::new(side(&shift.deposit_coin, &shift.deposit_network)?, side(&shift.settle_coin, &shift.settle_network)?)
    }

    /// The pair of a quote or a pair reply, if the app offers it.
    pub fn of_sides(
        deposit_coin: &str,
        deposit_network: &str,
        settle_coin: &str,
        settle_network: &str,
    ) -> Option<Self> {
        Self::new(
            SwapAsset::from_sideshift(deposit_coin, deposit_network)?,
            SwapAsset::from_sideshift(settle_coin, settle_network)?,
        )
    }
}

/// What the user confirmed for a swap.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SwapCheck<'a> {
    pub pair: SwapPair,
    /// The wallet's own fresh address on the chain of arrival.
    pub settle_address: &'a str,
    /// The wallet's own address on the chain of departure.
    pub refund_address: &'a str,
    /// Base units the wallet pays: the quote's deposit.
    pub deposit_units: u64,
    /// Base units the user saw arrive: the quote's settle amount.
    pub settle_units: u64,
    pub network: AppNetwork,
    pub now_ms: u64,
}

/// Checks a swap shift before the wallet signs anything for it: a fixed
/// shift waiting for its deposit, of the quoted pair and amounts, settling
/// to the wallet's address and refunding to the wallet's address, with a
/// deposit address of the chain of departure and no memo.
pub fn verify_swap_shift(check: &SwapCheck<'_>, shift: &SideshiftShift) -> Result<VerifiedDeposit, ShiftMismatch> {
    common_checks(shift, ShiftType::Fixed)?;
    if SwapPair::of_shift(shift) != Some(check.pair) {
        return Err(ShiftMismatch::PairChanged);
    }
    if shift.settle_address != check.settle_address {
        return Err(ShiftMismatch::SettleAddressChanged);
    }
    if shift.settle_memo.is_some() {
        return Err(ShiftMismatch::UnexpectedSettleMemo);
    }
    if shift.refund_address.as_deref() != Some(check.refund_address) {
        return Err(ShiftMismatch::RefundAddressChanged);
    }
    if shift.deposit_memo.is_some() {
        return Err(ShiftMismatch::UnexpectedDepositMemo);
    }
    let raw = shift.deposit_address.as_deref().ok_or(ShiftMismatch::MissingDepositAddress)?;
    let address =
        canonical_address(raw, check.pair.from.chain(), check.network).ok_or(ShiftMismatch::InvalidDepositAddress)?;
    let units = |value: &Option<String>| -> Result<u64, ShiftMismatch> {
        let value = value.as_deref().ok_or(ShiftMismatch::UnreadableAmount)?;
        parse_units(value, SWAP_DECIMALS).map_err(|_| ShiftMismatch::UnreadableAmount)
    };
    let deposit = units(&shift.deposit_amount)?;
    if deposit != check.deposit_units {
        return Err(ShiftMismatch::AmountChanged { expected: check.deposit_units, actual: deposit });
    }
    let settle = units(&shift.settle_amount)?;
    if settle != check.settle_units {
        return Err(ShiftMismatch::SettleAmountChanged { expected: check.settle_units, actual: settle });
    }
    let expires_at_ms = funding_deadline(shift, check.now_ms)?;
    Ok(VerifiedDeposit { address, amount_units: check.deposit_units, expires_at_ms })
}

#[cfg(test)]
pub(crate) mod tests {
    use serde_json::json;

    use super::*;
    use crate::sideshift::entities::tests::shift_json;

    /// Mainnet addresses: a Bitcoin P2WPKH and P2WSH (BIP 173), and a
    /// confidential Liquid one.
    pub(crate) const BC1: &str = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4";
    pub(crate) const BC1_OTHER: &str = "bc1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3qccfmv3";
    pub(crate) const LQ: &str =
        "lq1qqvp9g33gw9y05xava3dvcpq8pnkv82yj3tdnzp547eyp9yrztz2lkyxrhscd55ev4p7lj2n72jtkn5u4xnj4v577c42jhf3ww";
    /// 2026-12-05T02:00:00Z, 15 minutes before the fixture expires.
    pub(crate) const NOW: u64 = 1_796_436_000_000;

    fn shift(patch: serde_json::Value) -> SideshiftShift {
        let mut raw = shift_json();
        for (k, v) in patch.as_object().unwrap() {
            raw[k] = v.clone();
        }
        serde_json::from_value(raw).unwrap()
    }

    /// A BTC -> USDT shift: 0.001 BTC for 95.12 USDT, settling to the
    /// wallet's Liquid address and refunding to its Bitcoin address, paid
    /// at a Bitcoin deposit address.
    pub(crate) fn btc_to_usdt_shift() -> serde_json::Value {
        let mut raw = shift_json();
        let patch = json!({
            "deposit_coin": "BTC", "deposit_network": "bitcoin",
            "settle_coin": "USDT", "settle_network": "liquid",
            "settle_address": LQ, "refund_address": BC1, "deposit_address": BC1_OTHER,
            "deposit_min": "0.00006206", "deposit_max": "1.24",
            "deposit_amount": "0.001", "settle_amount": "95.12",
        });
        for (k, v) in patch.as_object().unwrap() {
            raw[k] = v.clone();
        }
        raw
    }

    fn btc_check() -> SwapCheck<'static> {
        SwapCheck {
            pair: SwapPair { from: SwapAsset::Btc, to: SwapAsset::Usdt },
            settle_address: LQ,
            refund_address: BC1,
            deposit_units: 100_000,
            settle_units: 9_512_000_000,
            network: AppNetwork::Mainnet,
            now_ms: NOW,
        }
    }

    #[test]
    fn the_four_pairs_and_nothing_else() {
        use SwapAsset::*;
        for from in SwapAsset::ALL {
            for to in SwapAsset::ALL {
                let offered = matches!((from, to), (Btc, Usdt) | (Btc, Depix) | (Usdt, Btc) | (Depix, Btc));
                assert_eq!(SwapPair::new(from, to).is_some(), offered, "{from:?} -> {to:?}");
            }
        }
        assert_eq!(Usdt.chain(), ChainId::Liquid);
        assert_eq!(Btc.chain(), ChainId::Bitcoin);
        assert_eq!(
            (Btc.pair_id(), Usdt.pair_id(), Depix.pair_id()),
            ("btc-bitcoin".into(), "usdt-liquid".into(), "depix-liquid".into())
        );
    }

    #[test]
    fn sideshift_ids_read_without_case_and_only_on_their_network() {
        assert_eq!(SwapAsset::from_sideshift("btc", "BITCOIN"), Some(SwapAsset::Btc));
        assert_eq!(SwapAsset::from_sideshift("DePix", "liquid"), Some(SwapAsset::Depix));
        // L-BTC, BTC on Lightning, USDT elsewhere: none is a swap asset.
        assert_eq!(SwapAsset::from_sideshift("BTC", "liquid"), None);
        assert_eq!(SwapAsset::from_sideshift("BTC", "lightning"), None);
        assert_eq!(SwapAsset::from_sideshift("USDT", "tron"), None);
        assert_eq!(SwapAsset::from_sideshift("USDT0", "liquid"), None);
    }

    #[test]
    fn a_matching_swap_shift_gives_the_payment_to_sign() {
        let shift: SideshiftShift = serde_json::from_value(btc_to_usdt_shift()).unwrap();
        let verified = verify_swap_shift(&btc_check(), &shift).unwrap();
        assert_eq!(verified.address, BC1_OTHER);
        assert_eq!(verified.amount_units, 100_000);
        assert_eq!(verified.expires_at_ms, NOW + 15 * 60_000);
    }

    #[test]
    fn a_liquid_deposit_must_be_confidential_on_the_app_network() {
        let check = SwapCheck {
            pair: SwapPair { from: SwapAsset::Depix, to: SwapAsset::Btc },
            settle_address: BC1,
            refund_address: LQ,
            deposit_units: 10_000_000_000,
            settle_units: 35_100,
            ..btc_check()
        };
        let depix = |deposit_address: &str| {
            let mut raw = btc_to_usdt_shift();
            let patch = json!({
                "deposit_coin": "DEPIX", "deposit_network": "liquid",
                "settle_coin": "BTC", "settle_network": "bitcoin",
                "settle_address": BC1, "refund_address": LQ, "deposit_address": deposit_address,
                "deposit_amount": "100", "settle_amount": "0.000351",
            });
            for (k, v) in patch.as_object().unwrap() {
                raw[k] = v.clone();
            }
            serde_json::from_value::<SideshiftShift>(raw).unwrap()
        };
        assert!(verify_swap_shift(&check, &depix(LQ)).is_ok());
        // The unconfidential form of a Liquid address, and a Bitcoin address
        // for a Liquid deposit, are refused.
        let unconfidential = LQ.parse::<lwk_wollet::elements::Address>().unwrap().to_unconfidential().to_string();
        assert_eq!(verify_swap_shift(&check, &depix(&unconfidential)), Err(ShiftMismatch::InvalidDepositAddress));
        assert_eq!(verify_swap_shift(&check, &depix(BC1_OTHER)), Err(ShiftMismatch::InvalidDepositAddress));
        // A testnet app refuses the mainnet address.
        let testnet = SwapCheck { network: AppNetwork::Testnet, ..check.clone() };
        assert_eq!(verify_swap_shift(&testnet, &depix(LQ)), Err(ShiftMismatch::InvalidDepositAddress));
    }

    #[test]
    fn every_swap_field_that_moved_is_refused() {
        let cases = [
            (json!({"status": "pending"}), ShiftMismatch::NotAwaitingDeposit),
            (json!({"type": "variable"}), ShiftMismatch::TypeChanged),
            (json!({"settle_coin": "DEPIX"}), ShiftMismatch::PairChanged),
            (json!({"settle_network": "tron"}), ShiftMismatch::PairChanged),
            (json!({"deposit_network": "liquid"}), ShiftMismatch::PairChanged),
            (json!({"deposit_coin": null}), ShiftMismatch::PairChanged),
            (json!({"settle_address": BC1}), ShiftMismatch::SettleAddressChanged),
            (json!({"settle_memo": "x"}), ShiftMismatch::UnexpectedSettleMemo),
            (json!({"refund_address": BC1_OTHER}), ShiftMismatch::RefundAddressChanged),
            (json!({"refund_address": null}), ShiftMismatch::RefundAddressChanged),
            (json!({"deposit_memo": "1"}), ShiftMismatch::UnexpectedDepositMemo),
            (json!({"deposit_address": null}), ShiftMismatch::MissingDepositAddress),
            (json!({"deposit_address": LQ}), ShiftMismatch::InvalidDepositAddress),
            (
                json!({"deposit_address": "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"}),
                ShiftMismatch::InvalidDepositAddress,
            ),
            (json!({"deposit_amount": "0.0011"}), ShiftMismatch::AmountChanged { expected: 100_000, actual: 110_000 }),
            (json!({"deposit_amount": "1e-3"}), ShiftMismatch::UnreadableAmount),
            (
                json!({"settle_amount": "95.11"}),
                ShiftMismatch::SettleAmountChanged { expected: 9_512_000_000, actual: 9_511_000_000 },
            ),
            (json!({"settle_amount": null}), ShiftMismatch::UnreadableAmount),
            (json!({"expires_at": "2026-12-05T02:00:59Z"}), ShiftMismatch::ExpiresTooSoon),
            (json!({"expires_at": null}), ShiftMismatch::ExpiresTooSoon),
        ];
        for (patch, expected) in cases {
            let mut raw = btc_to_usdt_shift();
            for (k, v) in patch.as_object().unwrap() {
                raw[k] = v.clone();
            }
            let shift: SideshiftShift = serde_json::from_value(raw).unwrap();
            assert_eq!(verify_swap_shift(&btc_check(), &shift), Err(expected), "{patch}");
        }
    }

    #[test]
    fn a_send_shift_is_no_swap() {
        // The USDT-Liquid -> USDT-TRON send of the fixture.
        assert_eq!(SwapPair::of_shift(&shift(json!({}))), None);
        let shift = shift(json!({"deposit_address": LQ, "refund_address": BC1, "settle_address": LQ}));
        assert_eq!(verify_swap_shift(&btc_check(), &shift), Err(ShiftMismatch::PairChanged));
    }
}
