//! Tests over the SideSwap sessions recorded on the Liquid testnet
//! (`tests/fixtures/sideswap`): real quotes, PSETs and txids, from swaps
//! that went through the app's own path, with its PSET check, on
//! 2026-11-23. One swap in each direction of the L-BTC/USDt market, whose
//! fee SideSwap takes in L-BTC (`fee_asset: Base`).

use std::collections::BTreeMap;
use std::future::{ready, Future};
use std::str::FromStr;
use std::sync::{Arc, Mutex};

use lwk_wollet::elements::pset::PartiallySignedTransaction;

use super::swap::StartQuoteOutcome;
use super::verify::MAX_SWAP_NETWORK_FEE_SAT;
use super::{AcceptedQuote, SideSwapClient, SwapRejectReason, SwapService, SwapSigner};
use crate::domain::LiquidUtxo;
use crate::ports::MaybeSend;
use crate::testing::sideswap::{FakeSideSwap, SwapFixture, TakerSign, Transcript};
use crate::testing::{block_on, FixedClock};
use crate::Result;

/// L-BTC of the Liquid testnet.
const TESTNET_LBTC: &str = "144c654344aa716d6f3abcc1ca90e5641e4e2a7f633bc09fe3baf64585819a49";
/// USDt of the Liquid testnet (PEGx USDt Testnet).
const TESTNET_USDT: &str = "b612eb46313a2cd6ebabd8b7a8eed5696e29898b87a43bff41c94f51acef9d73";

/// One recorded swap, with the change of the wallet's balance per asset
/// that the chain showed after it: the balances synced before and after
/// the swap, not read from the PSET.
struct Session {
    name: &'static str,
    send: &'static str,
    receive: &'static str,
    amount: u64,
    net: [(&'static str, i64); 2],
}

const SESSIONS: [Session; 2] = [
    // Sells 20 000 sats of L-BTC (the base asset): 19 880 plus the fee of
    // 40 + 80 leave, and the quoted 11.99948966 USDt arrive.
    Session {
        name: "lbtc_usdt_testnet",
        send: TESTNET_LBTC,
        receive: TESTNET_USDT,
        amount: 20_000,
        net: [(TESTNET_LBTC, -20_000), (TESTNET_USDT, 1_199_948_966)],
    },
    // Sells 5 USDt, the quote asset of the market (`asset_type: Quote`):
    // the 7 974 sats of L-BTC arrive less the fee of 16 + 80.
    Session {
        name: "usdt_lbtc_testnet",
        send: TESTNET_USDT,
        receive: TESTNET_LBTC,
        amount: 500_000_000,
        net: [(TESTNET_USDT, -500_000_000), (TESTNET_LBTC, 7_878)],
    },
];

fn fixture(session: &Session) -> SwapFixture {
    Transcript::load_fixture(session.name).expect("readable transcript").swap_fixture().expect("a swap")
}

/// The wallet of a recorded session: it offers the recorded coins, and
/// "signs" by handing over the PSET the app signed then.
struct RecordedWallet {
    fixture: SwapFixture,
    asked: Arc<Mutex<Vec<String>>>,
}

impl SwapSigner for RecordedWallet {
    fn liquid_utxos(&self) -> impl Future<Output = Result<Vec<LiquidUtxo>>> + MaybeSend {
        let utxos = self.fixture.start_quotes["utxos"]
            .as_array()
            .expect("recorded utxos")
            .iter()
            .map(|u| LiquidUtxo {
                txid: u["txid"].as_str().unwrap().to_owned(),
                vout: u["vout"].as_u64().unwrap() as u32,
                asset_id: u["asset"].as_str().unwrap().to_owned(),
                asset_blinding_factor: u["asset_bf"].as_str().unwrap().to_owned(),
                value_sat: u["value"].as_u64().unwrap(),
                value_blinding_factor: u["value_bf"].as_str().unwrap().to_owned(),
            })
            .collect();
        ready(Ok(utxos))
    }

    fn swap_address(&self) -> impl Future<Output = Result<String>> + MaybeSend {
        ready(Ok(self.fixture.start_quotes["receive_address"].as_str().unwrap().to_owned()))
    }

    fn sign_swap_pset(
        &self,
        pset_b64: &str,
        _quote: &AcceptedQuote,
    ) -> impl Future<Output = Result<String>> + MaybeSend {
        self.asked.lock().unwrap().push(pset_b64.to_owned());
        ready(Ok(self.fixture.signed_pset.clone().expect("the app signed")))
    }
}

/// A replay of one session: the service with the recorded quote accepted,
/// the server, the quote id, and the PSETs the wallet was asked to sign.
struct Replay {
    svc: SwapService<FakeSideSwap, RecordedWallet>,
    server: FakeSideSwap,
    quote_id: u64,
    asked: Arc<Mutex<Vec<String>>>,
}

/// The swap service over the replay of `session`, with its recorded quote
/// accepted.
fn replay(session: &Session) -> Replay {
    let fixture = fixture(session);
    let server = FakeSideSwap::replaying(&fixture);
    server.set_taker_sign(TakerSign::Accept { txid: fixture.txid.clone().expect("a txid") });
    let asked = Arc::default();
    let wallet = RecordedWallet { fixture, asked: Arc::clone(&asked) };
    let mut svc = SwapService::new(SideSwapClient::new(server.clone(), "k"), wallet, Arc::new(FixedClock::new(1_000)));
    let started = block_on(svc.start_quote(session.send, session.receive, session.amount, 1_000)).unwrap();
    assert!(matches!(started, StartQuoteOutcome::Started(_)), "{}", session.name);
    let quote = block_on(svc.next_quote()).unwrap();
    let quote_id = quote.quote().expect("the recorded quote").quote_id;
    Replay { svc, server, quote_id, asked }
}

#[test]
fn the_txid_of_a_recorded_swap_is_the_one_of_its_signed_pset() {
    for session in &SESSIONS {
        let fixture = fixture(session);
        let signed = PartiallySignedTransaction::from_str(fixture.signed_pset.as_deref().unwrap()).unwrap();
        let txid = signed.extract_tx().unwrap().txid().to_string();
        assert_eq!(Some(txid), fixture.txid, "{}", session.name);
    }
}

// The app asks for what it asked for on testnet: the same pair, side,
// direction and amount, over the coins it offered then.
#[test]
fn a_recorded_session_replays_through_the_swap_service() {
    for session in &SESSIONS {
        let recorded = fixture(session);
        let Replay { mut svc, server, quote_id, asked } = replay(session);

        let sent = server.received();
        let start = sent.iter().find_map(|f| f["params"].get("start_quotes")).expect("start_quotes");
        for field in ["asset_pair", "asset_type", "trade_dir", "amount", "utxos", "receive_address"] {
            assert_eq!(start[field], recorded.start_quotes[field], "{} {field}", session.name);
        }
        let txid = block_on(svc.execute_swap(quote_id)).unwrap();

        assert_eq!(asked.lock().unwrap().as_slice(), std::slice::from_ref(&recorded.pset), "{}", session.name);
        assert_eq!(server.taker_sign_psets(), [recorded.signed_pset.clone().unwrap()], "{}", session.name);
        assert_eq!(Some(txid), recorded.txid, "{}", session.name);
    }
}

// The table the app checks every swap PSET against (`sideswap::verify`)
// holds for the real swaps: the change of the wallet's balance the chain
// showed is what the recorded quote promised, to the sat. SideSwap charged
// the wallet no network fee beyond its `fixed_fee`, in either direction,
// so the L-BTC margin of the check only absorbs rounding. Less received
// than that is refused.
#[test]
fn the_quote_table_holds_for_a_recorded_swap_in_each_direction() {
    for session in &SESSIONS {
        let Replay { svc, quote_id, .. } = replay(session);
        let accepted = svc.accepted_quote(quote_id).expect("the recorded quote is accepted").clone();
        let net: BTreeMap<String, i64> = session.net.iter().map(|(a, v)| ((*a).to_owned(), *v)).collect();

        assert_eq!(accepted.check_net(&net, TESTNET_LBTC), Ok(()), "{}", session.name);

        let fee = (accepted.server_fee + accepted.fixed_fee) as i64;
        let on_send = if accepted.fee_asset == accepted.send_asset { fee } else { 0 };
        let on_receive = if accepted.fee_asset == accepted.recv_asset { fee } else { 0 };
        assert_eq!(net[session.send], -(accepted.send_amount as i64 + on_send), "{}", session.name);
        assert_eq!(net[session.receive], accepted.recv_amount as i64 - on_receive, "{}", session.name);

        let margin = if session.receive == TESTNET_LBTC { MAX_SWAP_NETWORK_FEE_SAT as i64 } else { 0 };
        let mut short = net.clone();
        *short.get_mut(session.receive).unwrap() -= margin + 1;
        assert_eq!(accepted.check_net(&short, TESTNET_LBTC), Err(SwapRejectReason::ReceiveTooLow), "{}", session.name);
    }
}
