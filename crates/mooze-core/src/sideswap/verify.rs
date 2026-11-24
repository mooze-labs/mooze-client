//! Checks a SideSwap PSET against the quote the user accepted, before any
//! signature.
//!
//! SideSwap builds the swap transaction: the wallet only signs it. Without
//! these checks a server (or anyone between it and the app) could hand over
//! a PSET that spends more of the wallet, pays it less, or signs inputs the
//! user never offered.
//!
//! # What a quote means
//!
//! From the SideSwap API documentation (<https://sideswap.io/docs/>, section
//! "Swap market", read on 2026-11-22). `base_amount` and `quote_amount` are
//! the totals of the makers, in the base and the quote asset of the pair.
//! The taker always pays `server_fee + fixed_fee` (the fixed fee covers the
//! network fee), in the market's fee asset:
//!
//! | The wallet delivers | Fee asset is the delivered one | Fee asset is the received one |
//! |---------------------|--------------------------------|-------------------------------|
//! | delivers            | its amount + total fee         | its amount                    |
//! | receives            | the other amount               | the other amount − total fee  |
//!
//! The documentation keys the table by `trade_dir` (Sell: deliver base;
//! Buy: deliver quote). The app always sells the asset whose UTXOs it
//! offers (`asset_type` names that side), so the delivered asset is the one
//! the user sends, and its amount is the quote's amount of that side.
//! Confirmed against the documentation; still to confirm against a
//! recorded exchange (`tests/fixtures/sideswap`), the inverse market above
//! all (`asset_type: Quote`).
//!
//! In a swap between two assets other than L-BTC, the server adds its own
//! L-BTC inputs for the network fee, so the wallet loses no L-BTC.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;

/// Most L-BTC a swap may cost the wallet beyond the quote.
///
/// The documentation charges the network fee through `fixed_fee`, so an
/// honest swap costs nothing more. The margin keeps an honest swap from
/// being refused should the server round its fee into the network fee: a
/// swap transaction is 2 to 5 KvB (a few confidential inputs and outputs),
/// 200 to 500 sats at the Liquid rate of 0.1 sat/vB. 1 000 sats covers
/// twice the largest, and is all a dishonest PSET could take.
pub const MAX_SWAP_NETWORK_FEE_SAT: u64 = 1_000;

/// Why a swap PSET was refused. Only this code is logged.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum SwapRejectReason {
    /// The PSET names a quote the user did not accept.
    UnknownQuote,
    /// The accepted quote is past its time to live.
    QuoteExpired,
    /// The PSET spends a wallet UTXO the quote did not offer.
    InputNotOffered,
    /// A wallet input asks for a signature that does not commit to the
    /// whole transaction.
    UnsafeSighash,
    /// The wallet would deliver more than the quote says.
    SendTooHigh,
    /// The wallet would receive less than the quote says.
    ReceiveTooLow,
    /// The wallet would pay more L-BTC than the network fee margin.
    NetworkFeeTooHigh,
    /// The wallet would lose an asset the swap does not involve.
    AssetLost,
    /// The signer did not sign every wallet input exactly once.
    SignatureCount,
    /// The PSET cannot be read or its effect on the wallet cannot be
    /// computed.
    Unreadable,
    /// A wallet input is reserved by another operation that may be on the
    /// network: a send, swap or peg-out since the quote. The signed PSET
    /// never leaves the wallet.
    InputReserved,
}

impl SwapRejectReason {
    /// Stable code, for logs and the host.
    pub fn code(self) -> &'static str {
        match self {
            Self::UnknownQuote => "unknown_quote",
            Self::QuoteExpired => "quote_expired",
            Self::InputNotOffered => "input_not_offered",
            Self::UnsafeSighash => "unsafe_sighash",
            Self::SendTooHigh => "send_too_high",
            Self::ReceiveTooLow => "receive_too_low",
            Self::NetworkFeeTooHigh => "network_fee_too_high",
            Self::AssetLost => "asset_lost",
            Self::SignatureCount => "signature_count",
            Self::Unreadable => "unreadable",
            Self::InputReserved => "input_reserved",
        }
    }
}

impl fmt::Display for SwapRejectReason {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.code())
    }
}

/// A wallet UTXO, by outpoint.
pub type Outpoint = (String, u32);

/// A Success quote the user accepted, with what the app offered for it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AcceptedQuote {
    pub quote_id: u64,
    /// Asset id the wallet delivers.
    pub send_asset: String,
    /// The quote's amount of [`Self::send_asset`], fee excluded.
    pub send_amount: u64,
    /// Asset id the wallet receives.
    pub recv_asset: String,
    /// The quote's amount of [`Self::recv_asset`], fee excluded.
    pub recv_amount: u64,
    pub server_fee: u64,
    pub fixed_fee: u64,
    /// Asset id the fees are charged in.
    pub fee_asset: String,
    /// The quote cannot be accepted from this time on (ms since the epoch).
    pub expires_at_ms: u64,
    /// The wallet UTXOs `start_quotes` offered.
    pub offered_inputs: BTreeSet<Outpoint>,
}

/// One wallet input of a PSET.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OwnedInput {
    pub outpoint: Outpoint,
    /// The sighash type the input asks for, as its raw value. `None` means
    /// the default, SIGHASH_ALL.
    pub sighash: Option<u32>,
}

/// SIGHASH_ALL: the signature commits to every input and output.
const SIGHASH_ALL: u32 = 0x01;

impl AcceptedQuote {
    /// The fee the taker pays.
    pub fn total_fee(&self) -> u64 {
        self.server_fee.saturating_add(self.fixed_fee)
    }

    /// The PSET for `quote_id` may be signed at `now_ms`.
    pub fn check_binding(&self, quote_id: u64, now_ms: u64) -> Result<(), SwapRejectReason> {
        if quote_id != self.quote_id {
            return Err(SwapRejectReason::UnknownQuote);
        }
        if now_ms >= self.expires_at_ms {
            return Err(SwapRejectReason::QuoteExpired);
        }
        Ok(())
    }

    /// Every wallet input was offered, and commits to the whole
    /// transaction.
    pub fn check_inputs(&self, owned: &[OwnedInput]) -> Result<(), SwapRejectReason> {
        for input in owned {
            if !self.offered_inputs.contains(&input.outpoint) {
                return Err(SwapRejectReason::InputNotOffered);
            }
            if !matches!(input.sighash, None | Some(SIGHASH_ALL)) {
                return Err(SwapRejectReason::UnsafeSighash);
            }
        }
        Ok(())
    }

    /// The change of the wallet's balance per asset (`net`, signed sats by
    /// asset id) is what the quote promised; see the module table.
    /// `lbtc` is the asset id of L-BTC on the network of the wallet.
    pub fn check_net(&self, net: &BTreeMap<String, i64>, lbtc: &str) -> Result<(), SwapRejectReason> {
        let of = |asset: &str| i128::from(net.get(asset).copied().unwrap_or(0));
        let fee = i128::from(self.total_fee());
        let margin = i128::from(MAX_SWAP_NETWORK_FEE_SAT);
        let send_is_lbtc = self.send_asset == lbtc;
        let recv_is_lbtc = self.recv_asset == lbtc;

        let mut most_sent = i128::from(self.send_amount);
        if self.fee_asset == self.send_asset {
            most_sent += fee;
        }
        if send_is_lbtc {
            most_sent += margin;
        }
        if of(&self.send_asset) < -most_sent {
            return Err(SwapRejectReason::SendTooHigh);
        }

        let mut least_received = i128::from(self.recv_amount);
        if self.fee_asset == self.recv_asset {
            least_received -= fee;
        }
        if recv_is_lbtc {
            least_received -= margin;
        }
        if of(&self.recv_asset) < least_received {
            return Err(SwapRejectReason::ReceiveTooLow);
        }

        if !send_is_lbtc && !recv_is_lbtc && of(lbtc) < -margin {
            return Err(SwapRejectReason::NetworkFeeTooHigh);
        }

        let swapped = [self.send_asset.as_str(), self.recv_asset.as_str(), lbtc];
        if net.iter().any(|(asset, change)| !swapped.contains(&asset.as_str()) && *change < 0) {
            return Err(SwapRejectReason::AssetLost);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const LBTC: &str = "lbtc";
    const USDT: &str = "usdt";
    const DEPIX: &str = "depix";

    fn outpoint(n: u32) -> Outpoint {
        ("aa".repeat(32), n)
    }

    /// Sell 20 000 sats of L-BTC for 1 200 000 USDt units, fee in USDt.
    fn sell_lbtc() -> AcceptedQuote {
        AcceptedQuote {
            quote_id: 7,
            send_asset: LBTC.into(),
            send_amount: 20_000,
            recv_asset: USDT.into(),
            recv_amount: 1_200_000,
            server_fee: 2_400,
            fixed_fee: 600,
            fee_asset: USDT.into(),
            expires_at_ms: 30_000,
            offered_inputs: [outpoint(0), outpoint(1)].into(),
        }
    }

    fn net(entries: &[(&str, i64)]) -> BTreeMap<String, i64> {
        entries.iter().map(|(a, v)| ((*a).to_owned(), *v)).collect()
    }

    #[test]
    fn the_honest_swap_passes() {
        let q = sell_lbtc();
        assert_eq!(q.check_net(&net(&[(LBTC, -20_000), (USDT, 1_197_000)]), LBTC), Ok(()));
        assert_eq!(q.check_inputs(&[OwnedInput { outpoint: outpoint(0), sighash: None }]), Ok(()));
        assert_eq!(q.check_binding(7, 29_999), Ok(()));
    }

    #[test]
    fn the_fee_follows_the_fee_asset() {
        // Fee in the delivered asset: added to what the wallet delivers.
        let mut q = sell_lbtc();
        q.fee_asset = LBTC.into();
        q.server_fee = 40;
        q.fixed_fee = 60;
        assert_eq!(q.check_net(&net(&[(LBTC, -20_100), (USDT, 1_200_000)]), LBTC), Ok(()));
        assert_eq!(
            q.check_net(&net(&[(LBTC, -20_000), (USDT, 1_199_999)]), LBTC),
            Err(SwapRejectReason::ReceiveTooLow)
        );
    }

    #[test]
    fn a_redirected_receive_output_is_refused() {
        let q = sell_lbtc();
        assert_eq!(q.check_net(&net(&[(LBTC, -20_000)]), LBTC), Err(SwapRejectReason::ReceiveTooLow));
    }

    #[test]
    fn one_unit_short_is_refused() {
        let q = sell_lbtc();
        assert_eq!(
            q.check_net(&net(&[(LBTC, -20_000), (USDT, 1_196_999)]), LBTC),
            Err(SwapRejectReason::ReceiveTooLow)
        );
    }

    #[test]
    fn a_redirected_change_output_is_refused() {
        let q = sell_lbtc();
        // The change of a 50 000 sats UTXO went elsewhere.
        assert_eq!(q.check_net(&net(&[(LBTC, -50_000), (USDT, 1_197_000)]), LBTC), Err(SwapRejectReason::SendTooHigh));
    }

    #[test]
    fn l_btc_delivered_may_cover_a_network_fee_up_to_the_cap() {
        let q = sell_lbtc();
        let cap = MAX_SWAP_NETWORK_FEE_SAT as i64;
        assert_eq!(q.check_net(&net(&[(LBTC, -20_000 - cap), (USDT, 1_197_000)]), LBTC), Ok(()));
        assert_eq!(
            q.check_net(&net(&[(LBTC, -20_001 - cap), (USDT, 1_197_000)]), LBTC),
            Err(SwapRejectReason::SendTooHigh)
        );
    }

    #[test]
    fn a_swap_without_l_btc_may_cost_l_btc_up_to_the_cap_only() {
        let q = AcceptedQuote {
            send_asset: USDT.into(),
            send_amount: 1_000_000,
            recv_asset: DEPIX.into(),
            recv_amount: 5_000_000,
            fee_asset: DEPIX.into(),
            ..sell_lbtc()
        };
        let cap = MAX_SWAP_NETWORK_FEE_SAT as i64;
        let ok = net(&[(USDT, -1_000_000), (DEPIX, 4_997_000), (LBTC, -cap)]);
        assert_eq!(q.check_net(&ok, LBTC), Ok(()));
        let over = net(&[(USDT, -1_000_000), (DEPIX, 4_997_000), (LBTC, -cap - 1)]);
        assert_eq!(q.check_net(&over, LBTC), Err(SwapRejectReason::NetworkFeeTooHigh));
    }

    #[test]
    fn receiving_l_btc_allows_the_network_fee_margin() {
        let q = AcceptedQuote {
            send_asset: USDT.into(),
            send_amount: 1_200_000,
            recv_asset: LBTC.into(),
            recv_amount: 20_000,
            fee_asset: USDT.into(),
            ..sell_lbtc()
        };
        let cap = MAX_SWAP_NETWORK_FEE_SAT as i64;
        assert_eq!(q.check_net(&net(&[(USDT, -1_203_000), (LBTC, 20_000 - cap)]), LBTC), Ok(()));
        assert_eq!(
            q.check_net(&net(&[(USDT, -1_203_000), (LBTC, 19_999 - cap)]), LBTC),
            Err(SwapRejectReason::ReceiveTooLow)
        );
    }

    #[test]
    fn losing_another_asset_is_refused() {
        let q = sell_lbtc();
        assert_eq!(
            q.check_net(&net(&[(LBTC, -20_000), (USDT, 1_197_000), (DEPIX, -1)]), LBTC),
            Err(SwapRejectReason::AssetLost)
        );
        // Gaining one is fine.
        assert_eq!(q.check_net(&net(&[(LBTC, -20_000), (USDT, 1_197_000), (DEPIX, 5)]), LBTC), Ok(()));
    }

    #[test]
    fn an_input_that_was_not_offered_is_refused() {
        let q = sell_lbtc();
        let extra =
            [OwnedInput { outpoint: outpoint(0), sighash: None }, OwnedInput { outpoint: outpoint(9), sighash: None }];
        assert_eq!(q.check_inputs(&extra), Err(SwapRejectReason::InputNotOffered));
    }

    #[test]
    fn only_sighash_all_is_signed() {
        let q = sell_lbtc();
        let all = OwnedInput { outpoint: outpoint(0), sighash: Some(0x01) };
        assert_eq!(q.check_inputs(&[all]), Ok(()));
        for sighash in [0x02, 0x03, 0x81, 0x82, 0x83] {
            let input = OwnedInput { outpoint: outpoint(0), sighash: Some(sighash) };
            assert_eq!(q.check_inputs(&[input]), Err(SwapRejectReason::UnsafeSighash), "{sighash:#x}");
        }
    }

    #[test]
    fn the_quote_binds_by_id_and_time() {
        let q = sell_lbtc();
        assert_eq!(q.check_binding(8, 0), Err(SwapRejectReason::UnknownQuote));
        assert_eq!(q.check_binding(7, 30_000), Err(SwapRejectReason::QuoteExpired));
    }

    #[test]
    fn reason_codes_are_stable() {
        assert_eq!(SwapRejectReason::InputNotOffered.to_string(), "input_not_offered");
        assert_eq!(SwapRejectReason::NetworkFeeTooHigh.code(), "network_fee_too_high");
    }
}
