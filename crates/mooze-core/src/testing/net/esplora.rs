//! Fake esplora REST server for one chain.
//!
//! Endpoints:
//! - `POST /tx`: broadcast, answered by the [`Broadcast`] mode;
//! - `GET /tx/:txid/hex`, `/tx/:txid/raw`, `/tx/:txid/status`: lookups of
//!   relayed transactions, `404` for any other txid;
//! - `GET /blocks/tip/height`, `/blocks/tip/hash`, `/fee-estimates`;
//! - `GET /scripthash/...`: an empty history.
//!
//! Rejections use the body format of the esplora server:
//! `sendrawtransaction RPC error: {"code":-26,"message":"<reason>"}`.

use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};

use serde_json::json;

use super::http::{FakeHttpServer, FakeResponse, HttpBehavior, RecordedRequest};
use super::{from_hex, to_hex, txid_of, Broadcast, Modes, ALREADY_IN_CHAIN, ALREADY_IN_MEMPOOL, TX_DECODE_FAILED};
use crate::domain::ChainId;
use crate::wallet::endpoints::{EndpointResolver, DEFAULT_FAILURE_THRESHOLD};

/// Default chain tip height.
const TIP_HEIGHT: u32 = 100;

struct State {
    broadcast: Modes<Broadcast>,
    broadcasts: Vec<Vec<u8>>,
    known: BTreeMap<String, Vec<u8>>,
    tip_height: u32,
    tip_hash: String,
    fee_estimates: BTreeMap<String, f64>,
}

/// Esplora server on 127.0.0.1 for `chain`, with scripted broadcasts.
pub struct FakeEsplora {
    chain: ChainId,
    http: FakeHttpServer,
    state: Arc<Mutex<State>>,
}

impl std::fmt::Debug for FakeEsplora {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("FakeEsplora").field("chain", &self.chain).field("url", &self.url()).finish_non_exhaustive()
    }
}

impl FakeEsplora {
    /// Bitcoin esplora that accepts every broadcast.
    pub fn bitcoin() -> Self {
        Self::start(ChainId::Bitcoin)
    }

    /// Liquid esplora that accepts every broadcast.
    pub fn liquid() -> Self {
        Self::start(ChainId::Liquid)
    }

    fn start(chain: ChainId) -> Self {
        let fee_estimates = [("1", 20.0), ("2", 15.0), ("3", 12.0), ("6", 8.0), ("12", 4.0), ("25", 2.0)]
            .into_iter()
            .map(|(k, v)| (k.to_owned(), v))
            .collect();
        let state = Arc::new(Mutex::new(State {
            broadcast: Modes::new(Broadcast::Accept),
            broadcasts: Vec::new(),
            known: BTreeMap::new(),
            tip_height: TIP_HEIGHT,
            tip_hash: "00".repeat(32),
            fee_estimates,
        }));
        let http = FakeHttpServer::start();
        let s = state.clone();
        http.on_with("POST", "/tx", move |req| post_tx(chain, &s, req));
        let s = state.clone();
        http.on_with("GET", "/tx/", move |req| get_tx(&s, req));
        let s = state.clone();
        http.on_with("GET", "/blocks/tip/", move |req| {
            let state = s.lock().expect("poisoned");
            match req.path.as_str() {
                "/blocks/tip/height" => ok_text(&state.tip_height.to_string()),
                "/blocks/tip/hash" => ok_text(&state.tip_hash),
                _ => not_found(),
            }
        });
        let s = state.clone();
        http.on_with("GET", "/fee-estimates", move |_| {
            let estimates = s.lock().expect("poisoned").fee_estimates.clone();
            HttpBehavior::Respond(FakeResponse::json(200, &json!(estimates)))
        });
        http.on_prefix("GET", "/scripthash/", HttpBehavior::Respond(FakeResponse::json(200, &json!([]))));
        Self { chain, http, state }
    }

    /// Esplora base URL, `http://127.0.0.1:<port>`.
    pub fn url(&self) -> String {
        self.http.url()
    }

    /// Resolver whose only endpoint for this chain is this server.
    pub fn resolver(&self) -> EndpointResolver {
        EndpointResolver::new([(self.chain, vec![self.url()])].into_iter().collect(), DEFAULT_FAILURE_THRESHOLD)
    }

    /// Mode of every later broadcast, after the queued ones.
    pub fn set_broadcast(&self, mode: Broadcast) {
        self.state.lock().expect("poisoned").broadcast.set(mode);
    }

    /// Mode of one later broadcast. Queued modes go first, in order.
    pub fn queue_broadcast(&self, mode: Broadcast) {
        self.state.lock().expect("poisoned").broadcast.queue(mode);
    }

    /// Every transaction posted to `/tx`, in arrival order, relayed or not.
    pub fn broadcasts(&self) -> Vec<Vec<u8>> {
        self.state.lock().expect("poisoned").broadcasts.clone()
    }

    /// True if the transaction went out: lookups of `txid` find it.
    pub fn knows(&self, txid: &str) -> bool {
        self.state.lock().expect("poisoned").known.contains_key(txid)
    }

    /// Puts a transaction on the network without a broadcast, for example one
    /// another wallet sent. Returns its txid.
    pub fn add_known_tx(&self, raw: &[u8]) -> String {
        let txid = txid_of(self.chain, raw).expect("a transaction of this chain");
        self.state.lock().expect("poisoned").known.insert(txid.clone(), raw.to_vec());
        txid
    }

    /// Sets the chain tip.
    pub fn set_tip(&self, height: u32, hash: &str) {
        let mut state = self.state.lock().expect("poisoned");
        state.tip_height = height;
        hash.clone_into(&mut state.tip_hash);
    }

    /// Sets `/fee-estimates`: confirmation target in blocks to sat/vB.
    pub fn set_fee_estimates(&self, estimates: &[(u16, f64)]) {
        self.state.lock().expect("poisoned").fee_estimates =
            estimates.iter().map(|(target, rate)| (target.to_string(), *rate)).collect();
    }

    /// The HTTP server underneath, for extra routes and the request log.
    pub fn http(&self) -> &FakeHttpServer {
        &self.http
    }

    /// Frees every broadcast held by [`Broadcast::Hang`], now and later.
    pub fn release_hangs(&self) {
        self.http.release_stalled();
    }
}

fn post_tx(chain: ChainId, state: &Mutex<State>, req: &RecordedRequest) -> HttpBehavior {
    if req.path != "/tx" {
        return not_found();
    }
    let raw = from_hex(&req.text());
    let txid = raw.as_deref().and_then(|raw| txid_of(chain, raw));
    let (Some(raw), Some(txid)) = (raw, txid) else {
        return rpc_error(-22, TX_DECODE_FAILED);
    };
    let mut state = state.lock().expect("poisoned");
    state.broadcasts.push(raw.clone());
    match state.broadcast.next() {
        Broadcast::Accept => {
            state.known.insert(txid.clone(), raw);
            ok_text(&txid)
        }
        Broadcast::Reject(reason) => rpc_error(-26, &reason),
        Broadcast::AlreadyInMempool => rpc_error(-26, ALREADY_IN_MEMPOOL),
        Broadcast::AlreadyInChain => rpc_error(-27, ALREADY_IN_CHAIN),
        Broadcast::AcceptThenDrop => {
            state.known.insert(txid, raw);
            HttpBehavior::Drop
        }
        Broadcast::Hang => HttpBehavior::Stall,
    }
}

fn get_tx(state: &Mutex<State>, req: &RecordedRequest) -> HttpBehavior {
    let mut parts = req.path.trim_start_matches("/tx/").splitn(2, '/');
    let (txid, what) = (parts.next().unwrap_or_default(), parts.next().unwrap_or_default());
    let state = state.lock().expect("poisoned");
    let Some(raw) = state.known.get(txid) else {
        return HttpBehavior::Respond(FakeResponse::text(404, "Transaction not found"));
    };
    match what {
        "hex" => ok_text(&to_hex(raw)),
        "raw" => HttpBehavior::Respond(
            FakeResponse::new(200, raw.clone()).header("Content-Type", "application/octet-stream"),
        ),
        "status" => HttpBehavior::Respond(FakeResponse::json(200, &json!({ "confirmed": false }))),
        _ => not_found(),
    }
}

fn ok_text(body: &str) -> HttpBehavior {
    HttpBehavior::Respond(FakeResponse::text(200, body))
}

fn not_found() -> HttpBehavior {
    HttpBehavior::Respond(FakeResponse::text(404, "Not Found"))
}

fn rpc_error(code: i32, message: &str) -> HttpBehavior {
    let body = format!("sendrawtransaction RPC error: {}", json!({ "code": code, "message": message }));
    HttpBehavior::Respond(FakeResponse::text(400, &body))
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::super::http::tests::{parse, raw_request};
    use super::super::tests::{bitcoin_tx, liquid_tx};
    use super::*;

    const T: Duration = Duration::from_secs(5);

    fn post(esplora: &FakeEsplora, raw: &[u8]) -> std::io::Result<(u16, String)> {
        raw_request(&esplora.url(), "POST", "/tx", to_hex(raw).as_bytes(), T).map(|answer| {
            let (status, body) = parse(&answer);
            (status, String::from_utf8(body).unwrap())
        })
    }

    fn get(esplora: &FakeEsplora, path: &str) -> (u16, Vec<u8>) {
        parse(&raw_request(&esplora.url(), "GET", path, b"", T).unwrap())
    }

    #[test]
    fn accept_answers_the_txid_and_lookups_find_the_tx() {
        let esplora = FakeEsplora::bitcoin();
        let (raw, txid) = bitcoin_tx(1);
        assert_eq!(get(&esplora, &format!("/tx/{txid}/hex")).0, 404);
        assert_eq!(post(&esplora, &raw).unwrap(), (200, txid.clone()));
        assert!(esplora.knows(&txid));
        assert_eq!(get(&esplora, &format!("/tx/{txid}/hex")), (200, to_hex(&raw).into_bytes()));
        assert_eq!(get(&esplora, &format!("/tx/{txid}/raw")), (200, raw.clone()));
        assert_eq!(get(&esplora, &format!("/tx/{txid}/status")), (200, br#"{"confirmed":false}"#.to_vec()));
        assert_eq!(esplora.broadcasts(), vec![raw]);
    }

    #[test]
    fn liquid_txids_follow_elements_encoding() {
        let esplora = FakeEsplora::liquid();
        let (raw, txid) = liquid_tx(7);
        assert_eq!(post(&esplora, &raw).unwrap(), (200, txid.clone()));
        assert!(esplora.knows(&txid));
        // A bitcoin transaction does not decode as an elements one.
        let (status, body) = post(&esplora, &bitcoin_tx(1).0).unwrap();
        assert_eq!(status, 400);
        assert!(body.contains(TX_DECODE_FAILED), "{body}");
    }

    #[test]
    fn rejections_use_the_esplora_error_body() {
        let esplora = FakeEsplora::bitcoin();
        let (raw, txid) = bitcoin_tx(2);
        esplora.queue_broadcast(Broadcast::Reject("min relay fee not met".into()));
        esplora.queue_broadcast(Broadcast::AlreadyInMempool);
        esplora.queue_broadcast(Broadcast::AlreadyInChain);
        let answers: Vec<_> = (0..3).map(|_| post(&esplora, &raw).unwrap()).collect();
        assert_eq!(
            answers,
            vec![
                (400, r#"sendrawtransaction RPC error: {"code":-26,"message":"min relay fee not met"}"#.to_owned()),
                (400, r#"sendrawtransaction RPC error: {"code":-26,"message":"txn-already-in-mempool"}"#.to_owned()),
                (
                    400,
                    r#"sendrawtransaction RPC error: {"code":-27,"message":"Transaction already in block chain"}"#
                        .to_owned()
                ),
            ]
        );
        assert!(!esplora.knows(&txid));
        // The queue is spent: the default mode answers again.
        assert_eq!(post(&esplora, &raw).unwrap(), (200, txid));
    }

    #[test]
    fn accept_then_drop_relays_without_answering() {
        let esplora = FakeEsplora::bitcoin();
        esplora.set_broadcast(Broadcast::AcceptThenDrop);
        let (raw, txid) = bitcoin_tx(3);
        let answer = raw_request(&esplora.url(), "POST", "/tx", to_hex(&raw).as_bytes(), T).unwrap();
        assert!(answer.is_empty(), "no answer");
        assert!(esplora.knows(&txid), "but the transaction went out");
    }

    #[test]
    fn hang_never_answers_and_does_not_relay() {
        let esplora = FakeEsplora::bitcoin();
        esplora.set_broadcast(Broadcast::Hang);
        let (raw, txid) = bitcoin_tx(4);
        let err = raw_request(&esplora.url(), "POST", "/tx", to_hex(&raw).as_bytes(), Duration::from_millis(300))
            .unwrap_err();
        assert!(matches!(err.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut), "{err:?}");
        assert_eq!(esplora.broadcasts().len(), 1);
        assert!(!esplora.knows(&txid));
    }

    #[test]
    fn chain_endpoints_answer_their_settings() {
        let esplora = FakeEsplora::bitcoin();
        esplora.set_tip(840_000, "ab");
        esplora.set_fee_estimates(&[(1, 30.5)]);
        assert_eq!(get(&esplora, "/blocks/tip/height"), (200, b"840000".to_vec()));
        assert_eq!(get(&esplora, "/blocks/tip/hash"), (200, b"ab".to_vec()));
        assert_eq!(get(&esplora, "/fee-estimates"), (200, br#"{"1":30.5}"#.to_vec()));
        assert_eq!(get(&esplora, "/scripthash/00/txs"), (200, b"[]".to_vec()));
        assert_eq!(esplora.resolver().current(ChainId::Bitcoin).unwrap(), esplora.url());
    }

    #[test]
    fn known_txs_can_be_added_without_a_broadcast() {
        let esplora = FakeEsplora::liquid();
        let (raw, txid) = liquid_tx(9);
        assert_eq!(esplora.add_known_tx(&raw), txid);
        assert_eq!(get(&esplora, &format!("/tx/{txid}/hex")).0, 200);
        assert!(esplora.broadcasts().is_empty());
    }
}
