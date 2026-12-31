//! Fake Electrum server for one chain: JSON-RPC, one message per line, over
//! plain TCP (`tcp://127.0.0.1:<port>`).
//!
//! Built-in methods:
//! - `server.version` (the handshake `electrum-client` sends on connect),
//!   `server.ping`, `server.features` (with the genesis hash);
//! - `blockchain.headers.subscribe`: a header at the configured tip height,
//!   which LWK reads when it opens a client;
//! - `blockchain.transaction.broadcast`, answered by the [`Broadcast`] mode;
//! - `blockchain.transaction.get`: relayed transactions, an error otherwise;
//! - `blockchain.estimatefee`, `blockchain.relayfee`;
//! - `blockchain.scripthash.*`: an empty history.
//!
//! [`FakeElectrum::on`] adds or replaces a method. Unknown methods get the
//! JSON-RPC "method not found" error.
//!
//! Rejections use the ElectrumX and Fulcrum wording: error code 1 and
//! `the transaction was rejected by network rules.\n\n<reason>\n[<raw tx>]`.

use std::collections::BTreeMap;
use std::io::{BufRead, BufReader, Write};
use std::net::{Shutdown, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde_json::{json, Value};

use super::{
    from_hex, to_hex, txid_of, Broadcast, Gate, Modes, Server, ALREADY_IN_CHAIN, ALREADY_IN_MEMPOOL, TX_DECODE_FAILED,
};
use crate::domain::{AppNetwork, ChainId};
use crate::testing::InlineSpawner;
use crate::wallet::backend::ElectrumConfig;
use crate::wallet::endpoints::{EndpointResolver, DEFAULT_FAILURE_THRESHOLD};

/// Default chain tip height.
const TIP_HEIGHT: u32 = 100;
/// Name the fake gives in `server.version`.
const SOFTWARE: &str = "FakeElectrum 0.1";
/// Error of `blockchain.transaction.get` for an unknown txid, as ElectrumX
/// relays it from the node.
const TX_NOT_FOUND: &str = "daemon error: DaemonError({'code': -5, 'message': 'No such mempool or blockchain \
                            transaction. Use gettransaction for wallet transactions.'})";

/// Custom method: params to a result, or to an error code and message.
type ElectrumHandler = Arc<dyn Fn(&Value) -> Result<Value, (i64, String)> + Send + Sync>;

struct State {
    broadcast: Modes<Broadcast>,
    broadcasts: Vec<Vec<u8>>,
    known: BTreeMap<String, Vec<u8>>,
    /// By script hash.
    histories: BTreeMap<String, Vec<Value>>,
    requests: Vec<(String, Value)>,
    handlers: BTreeMap<String, ElectrumHandler>,
    connections: usize,
    tip_height: u32,
    estimate_fee: f64,
    hold: Option<Hold>,
}

/// What a connection does after one request.
enum Reply {
    Send(Value),
    Drop,
    Hang,
}

/// Electrum server on 127.0.0.1 for `chain`, with scripted broadcasts.
pub struct FakeElectrum {
    chain: ChainId,
    network: AppNetwork,
    state: Arc<Mutex<State>>,
    server: Server,
}

impl std::fmt::Debug for FakeElectrum {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("FakeElectrum").field("chain", &self.chain).field("url", &self.url()).finish_non_exhaustive()
    }
}

impl FakeElectrum {
    /// Bitcoin testnet server that accepts every broadcast.
    pub fn bitcoin() -> Self {
        Self::new(ChainId::Bitcoin, AppNetwork::Testnet)
    }

    /// Liquid testnet server that accepts every broadcast.
    pub fn liquid() -> Self {
        Self::new(ChainId::Liquid, AppNetwork::Testnet)
    }

    /// Server for `chain` on `network`. The network sets the genesis hash and
    /// the headers.
    pub fn new(chain: ChainId, network: AppNetwork) -> Self {
        let state = Arc::new(Mutex::new(State {
            broadcast: Modes::new(Broadcast::Accept),
            broadcasts: Vec::new(),
            known: BTreeMap::new(),
            histories: BTreeMap::new(),
            requests: Vec::new(),
            handlers: BTreeMap::new(),
            connections: 0,
            tip_height: TIP_HEIGHT,
            estimate_fee: 0.0001,
            hold: None,
        }));
        let shared = state.clone();
        let server = Server::start(None, Arc::new(move |stream, gate| serve(stream, &shared, gate, chain, network)));
        Self { chain, network, state, server }
    }

    /// Server URL, `tcp://127.0.0.1:<port>`.
    pub fn url(&self) -> String {
        format!("tcp://{}", self.server.addr())
    }

    /// Resolver whose only endpoint for this chain is this server.
    pub fn resolver(&self) -> EndpointResolver {
        EndpointResolver::new([(self.chain, vec![self.url()])].into_iter().collect(), DEFAULT_FAILURE_THRESHOLD)
    }

    /// Electrum settings for tests: blocking calls run inline, 2 s timeout,
    /// no retry, no TLS.
    ///
    /// `electrum-client` retries a failed call after a reconnect, waiting 2 s,
    /// then 4 s, and so on: tests that want the retry set it themselves.
    pub fn config(&self) -> ElectrumConfig {
        ElectrumConfig { spawner: Arc::new(InlineSpawner), timeout_s: 2, retry: 0, validate_domain: false }
    }

    /// Mode of every later broadcast, after the queued ones.
    pub fn set_broadcast(&self, mode: Broadcast) {
        self.state.lock().expect("poisoned").broadcast.set(mode);
    }

    /// Mode of one later broadcast. Queued modes go first, in order.
    pub fn queue_broadcast(&self, mode: Broadcast) {
        self.state.lock().expect("poisoned").broadcast.queue(mode);
    }

    /// Every transaction received by `blockchain.transaction.broadcast`, in
    /// arrival order, relayed or not.
    pub fn broadcasts(&self) -> Vec<Vec<u8>> {
        self.state.lock().expect("poisoned").broadcasts.clone()
    }

    /// True if the transaction went out: lookups of `txid` find it.
    pub fn knows(&self, txid: &str) -> bool {
        self.state.lock().expect("poisoned").known.contains_key(txid)
    }

    /// Puts a transaction on the network without a broadcast. Returns its txid.
    pub fn add_known_tx(&self, raw: &[u8]) -> String {
        let txid = txid_of(self.chain, raw).expect("a transaction of this chain");
        self.state.lock().expect("poisoned").known.insert(txid.clone(), raw.to_vec());
        txid
    }

    /// Adds `txid`, confirmed at `height`, to the history of `script`.
    pub fn add_history(&self, script: &[u8], txid: &str, height: u32) {
        use bdk_wallet::bitcoin::hashes::{sha256, Hash};
        // Electrum names a script by its hash, in the byte order of a txid.
        let mut hash = sha256::Hash::hash(script).to_byte_array();
        hash.reverse();
        let entry = json!({ "tx_hash": txid, "height": height });
        self.state.lock().expect("poisoned").histories.entry(to_hex(&hash)).or_default().push(entry);
    }

    /// Sets the height `blockchain.headers.subscribe` reports.
    pub fn set_tip_height(&self, height: u32) {
        self.state.lock().expect("poisoned").tip_height = height;
    }

    /// Sets the answer of `blockchain.estimatefee`, in BTC/kvB. A negative
    /// value means "no estimate".
    pub fn set_estimate_fee(&self, btc_per_kvb: f64) {
        self.state.lock().expect("poisoned").estimate_fee = btc_per_kvb;
    }

    /// Adds or replaces `method`.
    pub fn on(&self, method: &str, handler: impl Fn(&Value) -> Result<Value, (i64, String)> + Send + Sync + 'static) {
        self.state.lock().expect("poisoned").handlers.insert(method.to_owned(), Arc::new(handler));
    }

    /// Every request so far: method and params, in arrival order.
    pub fn requests(&self) -> Vec<(String, Value)> {
        self.state.lock().expect("poisoned").requests.clone()
    }

    /// Holds the next call of `method` without an answer, as a server that
    /// stops answering in the middle of a scan. The call answers as usual
    /// once the returned [`HeldCall`] is dropped, or after a minute. Later
    /// calls answer at once.
    pub fn hold_next(&self, method: &str) -> HeldCall {
        let held = Arc::new(AtomicBool::new(false));
        let (release, wait) = mpsc::channel::<()>();
        self.state.lock().expect("poisoned").hold =
            Some(Hold { method: method.to_owned(), held: held.clone(), wait: Arc::new(Mutex::new(wait)) });
        HeldCall { held, _release: release }
    }

    /// Names of the methods called so far, in arrival order.
    pub fn methods(&self) -> Vec<String> {
        self.requests().into_iter().map(|(m, _)| m).collect()
    }

    /// Number of connections accepted so far.
    pub fn connections(&self) -> usize {
        self.state.lock().expect("poisoned").connections
    }

    /// Frees every broadcast held by [`Broadcast::Hang`], now and later.
    /// The held connections close without an answer.
    pub fn release_hangs(&self) {
        self.server.release_hangs();
    }

    /// Closes every open connection, as a server restart would.
    pub fn close_connections(&self) {
        self.server.close_connections();
    }

    /// Network the server reports.
    pub fn network(&self) -> AppNetwork {
        self.network
    }
}

/// A call that [`FakeElectrum::hold_next`] holds. Dropping it lets the
/// call answer.
#[derive(Debug)]
pub struct HeldCall {
    held: Arc<AtomicBool>,
    _release: mpsc::Sender<()>,
}

impl HeldCall {
    /// True once the server holds the call.
    pub fn is_held(&self) -> bool {
        self.held.load(Ordering::SeqCst)
    }
}

/// The call [`FakeElectrum::hold_next`] waits for.
struct Hold {
    method: String,
    held: Arc<AtomicBool>,
    wait: Arc<Mutex<mpsc::Receiver<()>>>,
}

fn serve(stream: TcpStream, state: &Mutex<State>, gate: &Gate, chain: ChainId, network: AppNetwork) {
    state.lock().expect("poisoned").connections += 1;
    let Ok(read_half) = stream.try_clone() else { return };
    let mut reader = BufReader::new(read_half);
    let mut writer = stream;
    let mut line = String::new();
    loop {
        line.clear();
        match reader.read_line(&mut line) {
            Ok(0) | Err(_) => return,
            Ok(_) => {}
        }
        let requests = match serde_json::from_str::<Value>(line.trim()) {
            Ok(Value::Array(batch)) => batch,
            Ok(request) => vec![request],
            Err(_) => vec![json!({ "id": null, "method": "" })],
        };
        for request in requests {
            match reply(&request, state, chain, network) {
                Reply::Send(response) => {
                    let mut out = response.to_string();
                    out.push('\n');
                    if writer.write_all(out.as_bytes()).and_then(|()| writer.flush()).is_err() {
                        return;
                    }
                }
                Reply::Drop => {
                    let _ = writer.shutdown(Shutdown::Both);
                    return;
                }
                Reply::Hang => {
                    gate.wait();
                    let _ = writer.shutdown(Shutdown::Both);
                    return;
                }
            }
        }
    }
}

fn reply(request: &Value, state: &Mutex<State>, chain: ChainId, network: AppNetwork) -> Reply {
    let id = request.get("id").cloned().unwrap_or(Value::Null);
    let method = request.get("method").and_then(Value::as_str).unwrap_or_default().to_owned();
    let params = request.get("params").cloned().unwrap_or_else(|| json!([]));
    let (handler, hold) = {
        let mut state = state.lock().expect("poisoned");
        state.requests.push((method.clone(), params.clone()));
        let hold = match &state.hold {
            Some(h) if h.method == method && !h.held.swap(true, Ordering::SeqCst) => Some(h.wait.clone()),
            _ => None,
        };
        (state.handlers.get(&method).cloned(), hold)
    };
    if let Some(wait) = hold {
        let _ = wait.lock().expect("poisoned").recv_timeout(Duration::from_secs(60));
    }
    let result = match handler {
        Some(handler) => handler(&params),
        None => match builtin(&method, &params, state, chain, network) {
            Ok(result) => result,
            Err(reply) => return reply,
        },
    };
    Reply::Send(match result {
        Ok(result) => json!({ "jsonrpc": "2.0", "id": id, "result": result }),
        Err((code, message)) => json!({ "jsonrpc": "2.0", "id": id, "error": { "code": code, "message": message } }),
    })
}

/// A built-in method: a result or error to send, or a connection action.
fn builtin(
    method: &str,
    params: &Value,
    state: &Mutex<State>,
    chain: ChainId,
    network: AppNetwork,
) -> Result<Result<Value, (i64, String)>, Reply> {
    let first = params.get(0).and_then(Value::as_str).unwrap_or_default();
    let mut state = state.lock().expect("poisoned");
    Ok(match method {
        "server.version" => Ok(json!([SOFTWARE, "1.4"])),
        "server.ping" => Ok(Value::Null),
        "server.features" => Ok(json!({
            "genesis_hash": genesis_hash(chain, network),
            "hosts": {},
            "protocol_max": "1.4",
            "protocol_min": "1.4",
            "pruning": null,
            "server_version": SOFTWARE,
            "hash_function": "sha256",
        })),
        "blockchain.headers.subscribe" => Ok(json!({
            "height": state.tip_height,
            "hex": header_hex(chain, network, state.tip_height),
        })),
        "blockchain.estimatefee" => Ok(json!(state.estimate_fee)),
        "blockchain.relayfee" => Ok(json!(0.00001)),
        "blockchain.scripthash.get_history" => Ok(json!(state.histories.get(first).cloned().unwrap_or_default())),
        "blockchain.scripthash.listunspent" => Ok(json!([])),
        "blockchain.scripthash.subscribe" => Ok(Value::Null),
        "blockchain.scripthash.get_balance" => Ok(json!({ "confirmed": 0, "unconfirmed": 0 })),
        "blockchain.transaction.get" => match state.known.get(first) {
            Some(raw) => Ok(json!(to_hex(raw))),
            None => Err((2, TX_NOT_FOUND.to_owned())),
        },
        "blockchain.transaction.broadcast" => {
            let raw = from_hex(first);
            let txid = raw.as_deref().and_then(|raw| txid_of(chain, raw));
            let (Some(raw), Some(txid)) = (raw, txid) else {
                return Ok(Err(rejected(TX_DECODE_FAILED, first)));
            };
            state.broadcasts.push(raw.clone());
            match state.broadcast.next() {
                Broadcast::Accept => {
                    state.known.insert(txid.clone(), raw);
                    Ok(json!(txid))
                }
                Broadcast::Reject(reason) => Err(rejected(&reason, first)),
                Broadcast::AlreadyInMempool => Err(rejected(ALREADY_IN_MEMPOOL, first)),
                Broadcast::AlreadyInChain => Err(rejected(ALREADY_IN_CHAIN, first)),
                Broadcast::AcceptThenDrop => {
                    state.known.insert(txid, raw);
                    return Err(Reply::Drop);
                }
                Broadcast::Hang => return Err(Reply::Hang),
            }
        }
        _ => Err((-32601, format!("unknown method '{method}'"))),
    })
}

fn rejected(reason: &str, raw_hex: &str) -> (i64, String) {
    (1, format!("the transaction was rejected by network rules.\n\n{reason}\n[{raw_hex}]"))
}

fn genesis_hash(chain: ChainId, network: AppNetwork) -> String {
    match chain {
        ChainId::Liquid => liquid_network(network).genesis_hash().to_string(),
        _ => bdk_wallet::bitcoin::constants::genesis_block(bitcoin_network(network)).block_hash().to_string(),
    }
}

/// Consensus encoding of a header at `height`. Bitcoin sends the genesis
/// header of the network; Liquid sends a header with an empty signblock
/// proof. Neither chains to a real block: clients that check the chain need
/// a custom `blockchain.block.header`.
fn header_hex(chain: ChainId, network: AppNetwork, height: u32) -> String {
    match chain {
        ChainId::Liquid => {
            use lwk_wollet::elements::hashes::Hash;
            use lwk_wollet::elements::{BlockExtData, BlockHash, BlockHeader, Script, TxMerkleNode};
            let header = BlockHeader {
                version: 0x2000_0000,
                prev_blockhash: BlockHash::all_zeros(),
                merkle_root: TxMerkleNode::all_zeros(),
                time: 1_700_000_000,
                height,
                ext: BlockExtData::Proof { challenge: Script::new(), solution: Script::new() },
            };
            lwk_wollet::elements::encode::serialize_hex(&header)
        }
        _ => {
            let header = bdk_wallet::bitcoin::constants::genesis_block(bitcoin_network(network)).header;
            bdk_wallet::bitcoin::consensus::encode::serialize_hex(&header)
        }
    }
}

fn bitcoin_network(network: AppNetwork) -> bdk_wallet::bitcoin::Network {
    match network {
        AppNetwork::Mainnet => bdk_wallet::bitcoin::Network::Bitcoin,
        AppNetwork::Testnet => bdk_wallet::bitcoin::Network::Testnet,
        AppNetwork::Regtest => bdk_wallet::bitcoin::Network::Regtest,
    }
}

fn liquid_network(network: AppNetwork) -> lwk_common::Network {
    match network {
        AppNetwork::Mainnet => lwk_common::Network::Liquid,
        AppNetwork::Testnet => lwk_common::Network::TestnetLiquid,
        AppNetwork::Regtest => lwk_common::Network::default_regtest(),
    }
}

#[cfg(test)]
mod tests {
    use std::io::Read;
    use std::time::Duration;

    use super::super::tests::{bitcoin_tx, liquid_tx};
    use super::*;
    use crate::wallet::backend::validate_genesis;

    /// Line-based JSON-RPC client over a raw socket.
    struct Raw {
        reader: BufReader<TcpStream>,
        writer: TcpStream,
        next_id: u64,
    }

    impl Raw {
        fn connect(server: &FakeElectrum) -> Self {
            let stream = TcpStream::connect(server.url().trim_start_matches("tcp://")).unwrap();
            stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            Self { reader: BufReader::new(stream.try_clone().unwrap()), writer: stream, next_id: 0 }
        }

        fn call(&mut self, method: &str, params: Value) -> std::io::Result<Value> {
            self.next_id += 1;
            let mut line =
                json!({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params}).to_string();
            line.push('\n');
            self.writer.write_all(line.as_bytes())?;
            let mut answer = String::new();
            if self.reader.read_line(&mut answer)? == 0 {
                return Err(std::io::ErrorKind::UnexpectedEof.into());
            }
            let answer: Value = serde_json::from_str(&answer).unwrap();
            assert_eq!(answer["id"], self.next_id);
            Ok(answer)
        }
    }

    #[test]
    fn handshake_header_and_features_match_the_network() {
        let electrum = FakeElectrum::liquid();
        let mut raw = Raw::connect(&electrum);
        assert_eq!(
            raw.call("server.version", json!(["", ["1.4", "1.6"]])).unwrap()["result"],
            json!([SOFTWARE, "1.4"])
        );
        let features = raw.call("server.features", json!([])).unwrap();
        let genesis = features["result"]["genesis_hash"].as_str().unwrap();
        assert!(validate_genesis(ChainId::Liquid, AppNetwork::Testnet, genesis).is_ok());

        electrum.set_tip_height(321);
        let header = raw.call("blockchain.headers.subscribe", json!([])).unwrap()["result"].clone();
        assert_eq!(header["height"], 321);
        let bytes = from_hex(header["hex"].as_str().unwrap()).unwrap();
        let decoded: lwk_wollet::elements::BlockHeader = lwk_wollet::elements::encode::deserialize(&bytes).unwrap();
        assert_eq!(decoded.height, 321);
        assert_eq!(electrum.connections(), 1);
    }

    #[test]
    fn broadcast_modes_over_the_wire() {
        let electrum = FakeElectrum::bitcoin();
        let (tx, txid) = bitcoin_tx(1);
        let hex = to_hex(&tx);
        let mut raw = Raw::connect(&electrum);
        electrum.queue_broadcast(Broadcast::Reject("mandatory-script-verify-flag-failed".into()));
        electrum.queue_broadcast(Broadcast::AlreadyInMempool);
        let reject = raw.call("blockchain.transaction.broadcast", json!([hex])).unwrap();
        assert_eq!(reject["error"]["code"], 1);
        assert_eq!(
            reject["error"]["message"],
            format!("the transaction was rejected by network rules.\n\nmandatory-script-verify-flag-failed\n[{hex}]")
        );
        let again = raw.call("blockchain.transaction.broadcast", json!([hex])).unwrap();
        assert!(again["error"]["message"].as_str().unwrap().contains(ALREADY_IN_MEMPOOL));
        assert!(!electrum.knows(&txid));

        let lookup = raw.call("blockchain.transaction.get", json!([txid])).unwrap();
        assert_eq!(lookup["error"]["code"], 2);
        assert_eq!(raw.call("blockchain.transaction.broadcast", json!([hex])).unwrap()["result"], txid);
        assert_eq!(raw.call("blockchain.transaction.get", json!([txid])).unwrap()["result"], hex);
        assert_eq!(electrum.broadcasts().len(), 3);
        let bad = raw.call("blockchain.transaction.broadcast", json!(["zz"])).unwrap();
        assert!(bad["error"]["message"].as_str().unwrap().contains(TX_DECODE_FAILED));
    }

    #[test]
    fn accept_then_drop_closes_after_relaying() {
        let electrum = FakeElectrum::liquid();
        electrum.set_broadcast(Broadcast::AcceptThenDrop);
        let (tx, txid) = liquid_tx(2);
        let mut raw = Raw::connect(&electrum);
        let err = raw.call("blockchain.transaction.broadcast", json!([to_hex(&tx)])).unwrap_err();
        assert_eq!(err.kind(), std::io::ErrorKind::UnexpectedEof);
        assert!(electrum.knows(&txid));
    }

    #[test]
    fn hang_holds_the_connection_until_released() {
        let electrum = FakeElectrum::bitcoin();
        electrum.set_broadcast(Broadcast::Hang);
        let (tx, txid) = bitcoin_tx(3);
        let mut raw = Raw::connect(&electrum);
        raw.writer.set_read_timeout(Some(Duration::from_millis(300))).unwrap();
        let err = raw.call("blockchain.transaction.broadcast", json!([to_hex(&tx)])).unwrap_err();
        assert!(matches!(err.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut), "{err:?}");
        assert!(!electrum.knows(&txid));

        electrum.release_hangs();
        raw.writer.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut rest = Vec::new();
        assert_eq!(raw.reader.read_to_end(&mut rest).unwrap(), 0, "closed without an answer");
    }

    #[test]
    fn custom_methods_override_builtins_and_unknown_ones_fail() {
        let electrum = FakeElectrum::bitcoin();
        electrum.on("blockchain.scripthash.get_history", |params| Ok(json!([{ "tx_hash": params[0], "height": 5 }])));
        electrum.on("blockchain.block.header", |_| Err((-1, "no header".into())));
        let mut raw = Raw::connect(&electrum);
        let history = raw.call("blockchain.scripthash.get_history", json!(["ab"])).unwrap();
        assert_eq!(history["result"], json!([{ "tx_hash": "ab", "height": 5 }]));
        assert_eq!(raw.call("blockchain.block.header", json!([1])).unwrap()["error"]["message"], "no header");
        assert_eq!(raw.call("nope", json!([])).unwrap()["error"]["code"], -32601);
        assert_eq!(electrum.methods(), ["blockchain.scripthash.get_history", "blockchain.block.header", "nope"]);
    }

    #[test]
    fn closing_connections_ends_the_session() {
        let electrum = FakeElectrum::bitcoin();
        let mut raw = Raw::connect(&electrum);
        raw.call("server.ping", json!([])).unwrap();
        electrum.close_connections();
        assert!(raw.call("server.ping", json!([])).is_err());
    }

    /// The real clients of the app against the fake: the wire format and the
    /// failure modes reach them as they would from a server.
    #[cfg(feature = "electrum")]
    mod clients {
        use super::*;
        use crate::testing::block_on;
        use crate::wallet::backend::{probe_node, BitcoinElectrum, Downloads, LiquidElectrum};
        use crate::Error;

        fn btc_tx(seed: u8) -> (bdk_wallet::bitcoin::Transaction, String) {
            let (raw, txid) = bitcoin_tx(seed);
            (bdk_wallet::bitcoin::consensus::encode::deserialize(&raw).unwrap(), txid)
        }

        #[test]
        fn bitcoin_client_broadcasts_and_reads_the_fee_and_tip() {
            let electrum = FakeElectrum::bitcoin();
            electrum.set_tip_height(77);
            electrum.set_estimate_fee(0.0002);
            let client =
                block_on(BitcoinElectrum::connect(&electrum.url(), &electrum.config(), Downloads::default())).unwrap();
            let (tx, txid) = btc_tx(1);
            assert_eq!(block_on(client.broadcast(tx)).unwrap(), txid);
            assert!(electrum.knows(&txid));
            assert_eq!(block_on(client.tip_height()).unwrap(), 77);
            let fees = block_on(client.fee_estimates()).unwrap();
            assert!((fees[&1] - 20.0).abs() < 1e-9, "{fees:?}");
            assert_eq!(electrum.methods()[0], "server.version", "the handshake comes first");
        }

        #[test]
        fn bitcoin_client_surfaces_each_failure_mode() {
            let electrum = FakeElectrum::bitcoin();
            let client =
                block_on(BitcoinElectrum::connect(&electrum.url(), &electrum.config(), Downloads::default())).unwrap();

            electrum.set_broadcast(Broadcast::Reject("min relay fee not met".into()));
            let (tx, _) = btc_tx(2);
            let err = block_on(client.broadcast(tx)).unwrap_err();
            assert!(matches!(&err, Error::Network(m) if m.contains("min relay fee not met")), "{err:?}");

            electrum.set_broadcast(Broadcast::AcceptThenDrop);
            let (tx, txid) = btc_tx(3);
            let err = block_on(client.broadcast(tx)).unwrap_err();
            assert!(matches!(err, Error::Network(_)), "{err:?}");
            assert!(electrum.knows(&txid), "the transaction went out although the client saw an error");
            assert_eq!(electrum.broadcasts().len(), 2, "no retry configured, no second send");
        }

        #[test]
        fn bitcoin_client_times_out_on_a_hung_broadcast() {
            let electrum = FakeElectrum::bitcoin();
            electrum.set_broadcast(Broadcast::Hang);
            let mut config = electrum.config();
            config.timeout_s = 1;
            let client = block_on(BitcoinElectrum::connect(&electrum.url(), &config, Downloads::default())).unwrap();
            let (tx, txid) = btc_tx(4);
            let started = std::time::Instant::now();
            let err = block_on(client.broadcast(tx)).unwrap_err();
            assert!(matches!(err, Error::Network(_)), "{err:?}");
            assert!(started.elapsed() >= Duration::from_secs(1));
            assert!(!electrum.knows(&txid));
        }

        #[test]
        fn liquid_client_opens_on_the_fake_header_and_broadcasts() {
            let electrum = FakeElectrum::liquid();
            let client =
                block_on(LiquidElectrum::connect(&electrum.url(), &electrum.config(), Downloads::default())).unwrap();
            assert_eq!(electrum.methods(), ["server.version", "blockchain.headers.subscribe"]);
            let (raw, txid) = liquid_tx(5);
            let tx: lwk_wollet::elements::Transaction = lwk_wollet::elements::encode::deserialize(&raw).unwrap();
            assert_eq!(block_on(client.broadcast(tx)).unwrap(), txid);
            assert!(electrum.knows(&txid));
        }

        #[test]
        fn liquid_client_sends_a_dropped_broadcast_again() {
            // LWK keeps the electrum-client default of one retry: after the
            // drop it reconnects (a second handshake) and sends the same
            // transaction again.
            let electrum = FakeElectrum::liquid();
            electrum.queue_broadcast(Broadcast::AcceptThenDrop);
            electrum.queue_broadcast(Broadcast::AlreadyInMempool);
            let client =
                block_on(LiquidElectrum::connect(&electrum.url(), &electrum.config(), Downloads::default())).unwrap();
            let (raw, txid) = liquid_tx(6);
            let tx: lwk_wollet::elements::Transaction = lwk_wollet::elements::encode::deserialize(&raw).unwrap();
            let err = block_on(client.broadcast(tx)).unwrap_err();
            assert!(matches!(&err, Error::Network(m) if m.contains(ALREADY_IN_MEMPOOL)), "{err:?}");
            assert_eq!(electrum.broadcasts(), vec![raw.clone(), raw]);
            assert_eq!(electrum.connections(), 2);
            assert!(electrum.knows(&txid));
        }

        #[test]
        fn node_probe_reads_the_genesis_of_the_fake() {
            let electrum = FakeElectrum::bitcoin();
            let genesis =
                block_on(probe_node(ChainId::Bitcoin, AppNetwork::Testnet, &electrum.url(), &electrum.config()))
                    .unwrap();
            assert_eq!(genesis, genesis_hash(ChainId::Bitcoin, AppNetwork::Testnet));
            let wrong =
                block_on(probe_node(ChainId::Bitcoin, AppNetwork::Mainnet, &electrum.url(), &electrum.config()));
            assert!(wrong.is_err());
        }
    }
}
