//! Fake SideSwap server at the [`WsConnector`] port, and a recorder for real
//! sessions.
//!
//! [`FakeSideSwap`] answers the JSON-RPC methods the app uses, pushes quotes
//! after `start_quotes` (the answer first, then the quotes, as the server
//! does), hands out an injected PSET on `get_quote`, and scripts
//! `taker_sign`: accept, reject, time out, drop, fail to send or hang. It
//! needs no socket, so it runs under any executor.
//!
//! It mirrors the WebSocket adapter of the app: `recv` with nothing to read
//! fails with [`Error::Timeout`] and keeps the connection, a closed
//! connection reads [`WsMessage::Closed`], and a send on it fails with
//! [`Error::Network`].
//!
//! [`RecordingWs`] wraps a real connector and keeps every frame of a live
//! session in a [`Transcript`]. A transcript of a real swap on testnet is the
//! source of the recorded fixtures in `tests/fixtures/sideswap`.

use std::collections::VecDeque;
use std::future::Future;
use std::sync::{Arc, Mutex};
use std::task::{Poll, Waker};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::ports::{MaybeSend, WsConnection, WsConnector, WsMessage};
use crate::sideswap::SideSwapClient;
use crate::{Error, Result};

/// Session cookie of the fake login answer.
pub const FAKE_SESSION_COOKIE: &str = "fake-session-cookie";

/// Txid [`TakerSign::Accept`] answers by default.
pub const FAKE_SWAP_TXID: &str = "5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a";
/// PSET `get_quote` answers until a test injects one. It is not a PSET.
pub const PLACEHOLDER_PSET: &str = "cHNldP8BAA==";
/// API key the fake's client logs in with.
pub const FAKE_API_KEY: &str = "fake-api-key";
/// What [`RecordingWs`] writes instead of the API key.
pub const REDACTED: &str = "<redacted>";

/// Quotes the fake pushes after each `start_quotes`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum QuoteTerms {
    /// One `status.Success` quote. Each one gets a new `quote_id`.
    Success { base_amount: u64, quote_amount: u64, server_fee: u64, fixed_fee: u64, ttl: u64 },
    /// One `status.LowBalance` quote.
    LowBalance { available: u64, base_amount: u64, quote_amount: u64, server_fee: u64, fixed_fee: u64 },
    /// One `status.Error` quote.
    Error(String),
    /// One quote with this `status` object, as recorded from the server.
    Recorded(Value),
    /// No quote: the subscription stays silent.
    Silent,
}

/// Answer to `get_quote`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GetQuote {
    /// This PSET (base64), honest or tampered.
    Pset(String),
    /// A JSON-RPC error with this message.
    Error(String),
}

/// What the fake does with `taker_sign`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TakerSign {
    /// The swap went out with this txid.
    Accept { txid: String },
    /// A JSON-RPC error with this message.
    Reject(String),
    /// The server got the frame and nothing comes back in time: the next
    /// `recv` fails with [`Error::Timeout`], as the adapter does after its
    /// receive timeout. The connection stays open.
    Timeout,
    /// The server got the frame and closed the connection without answering.
    Drop,
    /// The send fails and closes the connection: the frame never reached the
    /// server.
    SendFails,
    /// The server got the frame and never answers. `recv` waits until
    /// [`FakeSideSwap::release_hangs`], then reads a closed connection.
    Hang,
}

/// One item waiting in a connection.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Inbound {
    Frame(String),
    Timeout,
    Closed,
    Hang,
}

type RequestHandler = Arc<dyn Fn(&Value) -> Option<Vec<Value>> + Send + Sync>;

struct State {
    markets: Vec<Value>,
    /// Side of the fee of the markets and of the `start_quotes` answer.
    fee_asset: String,
    quote: QuoteTerms,
    get_quote: GetQuote,
    taker_sign_default: TakerSign,
    taker_sign_queue: VecDeque<TakerSign>,
    server_status: Value,
    handler: Option<RequestHandler>,
    received: Vec<Value>,
    next_quote_id: u64,
    next_sub_id: u64,
    connections: usize,
}

#[derive(Default)]
struct Release {
    inner: Mutex<(bool, Vec<Waker>)>,
}

impl Release {
    fn release(&self) {
        let mut inner = self.inner.lock().expect("poisoned");
        inner.0 = true;
        for waker in inner.1.drain(..) {
            waker.wake();
        }
    }

    fn wait(&self) -> impl Future<Output = ()> + Send + '_ {
        std::future::poll_fn(move |cx| {
            let mut inner = self.inner.lock().expect("poisoned");
            if inner.0 {
                Poll::Ready(())
            } else {
                inner.1.push(cx.waker().clone());
                Poll::Pending
            }
        })
    }
}

struct Shared {
    state: Mutex<State>,
    release: Release,
}

/// Scripted SideSwap server. Clones share the server; each `connect` opens
/// a new connection to it.
#[derive(Clone)]
pub struct FakeSideSwap {
    shared: Arc<Shared>,
}

impl std::fmt::Debug for FakeSideSwap {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("FakeSideSwap").field("connections", &self.connections()).finish_non_exhaustive()
    }
}

impl Default for FakeSideSwap {
    fn default() -> Self {
        Self::new()
    }
}

impl FakeSideSwap {
    /// No markets, a success quote, the placeholder PSET, and `taker_sign`
    /// accepted with [`FAKE_SWAP_TXID`].
    pub fn new() -> Self {
        let state = State {
            markets: Vec::new(),
            fee_asset: "Quote".to_owned(),
            quote: QuoteTerms::Success {
                base_amount: 100_000,
                quote_amount: 6_000_000,
                server_fee: 100,
                fixed_fee: 50,
                ttl: 30_000,
            },
            get_quote: GetQuote::Pset(PLACEHOLDER_PSET.to_owned()),
            taker_sign_default: TakerSign::Accept { txid: FAKE_SWAP_TXID.to_owned() },
            taker_sign_queue: VecDeque::new(),
            server_status: json!({
                "elements_fee_rate": 0.1,
                "min_peg_in_amount": 10_000,
                "min_peg_out_amount": 25_000,
                "server_fee_percent_peg_in": 0.1,
                "server_fee_percent_peg_out": 0.1,
            }),
            handler: None,
            received: Vec::new(),
            next_quote_id: 1,
            next_sub_id: 1,
            connections: 0,
        };
        Self { shared: Arc::new(Shared { state: Mutex::new(state), release: Release::default() }) }
    }

    /// A server that answers with a recorded exchange: its market, its
    /// accepted quote and its PSET.
    pub fn replaying(fixture: &SwapFixture) -> Self {
        let fake = Self::new();
        if let Some(side) = &fixture.fee_asset {
            fake.set_fee_asset(side);
        }
        let pair = &fixture.start_quotes["asset_pair"];
        let base = pair["base"].as_str().unwrap_or_default();
        let quote = pair["quote"].as_str().unwrap_or_default();
        fake.add_market(base, quote, "Stablecoin");
        fake.set_quote(QuoteTerms::Recorded(fixture.quote["status"].clone()));
        fake.inject_pset(&fixture.pset);
        fake
    }

    fn state(&self) -> std::sync::MutexGuard<'_, State> {
        self.shared.state.lock().expect("poisoned")
    }

    /// A client of this server, not connected yet.
    pub fn client(&self) -> SideSwapClient<FakeSideSwap> {
        SideSwapClient::new(self.clone(), FAKE_API_KEY)
    }

    /// Adds a market to `list_markets`. `market_type` is `Stablecoin`,
    /// `Amp` or `Token`.
    pub fn add_market(&self, base: &str, quote: &str, market_type: &str) {
        let mut state = self.state();
        let market = json!({ "asset_pair": { "base": base, "quote": quote }, "fee_asset": state.fee_asset, "type": market_type });
        state.markets.push(market);
    }

    /// Side of the fee (`Base` or `Quote`) of the markets added later and
    /// of every later `start_quotes` answer. `Quote` by default.
    pub fn set_fee_asset(&self, side: &str) {
        self.state().fee_asset = side.to_owned();
    }

    /// Quotes pushed after each later `start_quotes`.
    pub fn set_quote(&self, terms: QuoteTerms) {
        self.state().quote = terms;
    }

    /// Answer of every later `get_quote`.
    pub fn set_get_quote(&self, answer: GetQuote) {
        self.state().get_quote = answer;
    }

    /// `get_quote` answers with this PSET (base64), honest or tampered.
    pub fn inject_pset(&self, pset_b64: &str) {
        self.set_get_quote(GetQuote::Pset(pset_b64.to_owned()));
    }

    /// Mode of every later `taker_sign`, after the queued ones.
    pub fn set_taker_sign(&self, mode: TakerSign) {
        self.state().taker_sign_default = mode;
    }

    /// Mode of one later `taker_sign`. Queued modes go first, in order.
    pub fn queue_taker_sign(&self, mode: TakerSign) {
        self.state().taker_sign_queue.push_back(mode);
    }

    /// Result of `server_status`.
    pub fn set_server_status(&self, status: Value) {
        self.state().server_status = status;
    }

    /// Answers requests before the built-in methods: `Some(frames)` sends
    /// those frames, `None` leaves the request to the built-ins. Frames are
    /// whole JSON-RPC messages, so they carry the request `id` themselves.
    pub fn on_request(&self, handler: impl Fn(&Value) -> Option<Vec<Value>> + Send + Sync + 'static) {
        self.state().handler = Some(Arc::new(handler));
    }

    /// Every frame that reached the server, in order.
    pub fn received(&self) -> Vec<Value> {
        self.state().received.clone()
    }

    /// The calls that reached the server, in order: the method, or
    /// `market.<request>` for a market request (`market.taker_sign`).
    pub fn calls(&self) -> Vec<String> {
        self.received().iter().map(call_name).collect()
    }

    /// The PSETs of the `taker_sign` frames that reached the server.
    pub fn taker_sign_psets(&self) -> Vec<String> {
        self.received().iter().filter_map(|f| f["params"]["taker_sign"]["pset"].as_str().map(str::to_owned)).collect()
    }

    /// Number of connections opened so far.
    pub fn connections(&self) -> usize {
        self.state().connections
    }

    /// Frees every connection held by [`TakerSign::Hang`], now and later.
    /// They read as closed.
    pub fn release_hangs(&self) {
        self.shared.release.release();
    }
}

fn call_name(frame: &Value) -> String {
    let method = frame["method"].as_str().unwrap_or_default();
    match frame["params"].as_object().and_then(|p| p.keys().next()) {
        Some(request) if method == "market" => format!("market.{request}"),
        _ => method.to_owned(),
    }
}

impl State {
    fn next_taker_sign(&mut self) -> TakerSign {
        self.taker_sign_queue.pop_front().unwrap_or_else(|| self.taker_sign_default.clone())
    }

    /// What the server sends back for `frame`.
    fn answer(&mut self, frame: &Value, taker_sign: Option<TakerSign>) -> Vec<Inbound> {
        if let Some(handler) = self.handler.clone() {
            if let Some(frames) = handler(frame) {
                return frames.into_iter().map(|f| Inbound::Frame(f.to_string())).collect();
            }
        }
        let id = frame["id"].clone();
        let method = frame["method"].as_str().unwrap_or_default().to_owned();
        let params = &frame["params"];
        let reply = |result: Value| Inbound::Frame(json!({ "id": id, "method": method, "result": result }).to_string());
        let error = |message: &str| {
            Inbound::Frame(
                json!({ "id": id, "method": method, "error": { "code": -32000, "message": message } }).to_string(),
            )
        };
        match method.as_str() {
            // SideSwap answers a login with a session cookie.
            "login_client" => vec![reply(json!({ "cookie": FAKE_SESSION_COOKIE }))],
            "server_status" => vec![reply(self.server_status.clone())],
            "market" if params.get("list_markets").is_some() => {
                vec![reply(json!({ "list_markets": { "markets": self.markets } }))]
            }
            "market" if params.get("start_quotes").is_some() => {
                let request = &params["start_quotes"];
                let sub = self.next_sub_id;
                self.next_sub_id += 1;
                let mut out =
                    vec![reply(json!({ "start_quotes": { "quote_sub_id": sub, "fee_asset": self.fee_asset } }))];
                if let Some(status) = self.quote_status() {
                    let quote = json!({
                        "quote_sub_id": sub,
                        "asset_pair": request["asset_pair"],
                        "asset_type": request["asset_type"],
                        "amount": request["amount"],
                        "trade_dir": request["trade_dir"],
                        "status": status,
                    });
                    out.push(Inbound::Frame(json!({ "method": "market", "params": { "quote": quote } }).to_string()));
                }
                out
            }
            "market" if params.get("stop_quotes").is_some() => vec![reply(json!({ "stop_quotes": {} }))],
            "market" if params.get("get_quote").is_some() => match &self.get_quote {
                GetQuote::Pset(pset) => vec![reply(json!({ "get_quote": { "pset": pset, "ttl": 30_000 } }))],
                GetQuote::Error(message) => vec![error(message)],
            },
            "market" if params.get("taker_sign").is_some() => match taker_sign {
                Some(TakerSign::Accept { txid }) => vec![reply(json!({ "taker_sign": { "txid": txid } }))],
                Some(TakerSign::Reject(message)) => vec![error(&message)],
                Some(TakerSign::Timeout) => vec![Inbound::Timeout],
                Some(TakerSign::Drop) => vec![Inbound::Closed],
                Some(TakerSign::Hang) => vec![Inbound::Hang],
                Some(TakerSign::SendFails) | None => Vec::new(),
            },
            _ => vec![error(&format!("unknown request {}", call_name(frame)))],
        }
    }

    fn quote_status(&mut self) -> Option<Value> {
        let status = match &self.quote {
            QuoteTerms::Success { base_amount, quote_amount, server_fee, fixed_fee, ttl } => {
                let quote_id = self.next_quote_id;
                self.next_quote_id += 1;
                json!({ "Success": {
                    "quote_id": quote_id, "base_amount": base_amount, "quote_amount": quote_amount,
                    "server_fee": server_fee, "fixed_fee": fixed_fee, "ttl": ttl,
                } })
            }
            QuoteTerms::LowBalance { available, base_amount, quote_amount, server_fee, fixed_fee } => {
                json!({ "LowBalance": {
                    "available": available, "base_amount": base_amount, "quote_amount": quote_amount,
                    "server_fee": server_fee, "fixed_fee": fixed_fee,
                } })
            }
            QuoteTerms::Error(message) => json!({ "Error": { "error_msg": message } }),
            QuoteTerms::Recorded(status) => status.clone(),
            QuoteTerms::Silent => return None,
        };
        Some(status)
    }
}

/// One connection to a [`FakeSideSwap`].
pub struct FakeSideSwapConnection {
    shared: Arc<Shared>,
    inbox: VecDeque<Inbound>,
    closed: bool,
}

impl std::fmt::Debug for FakeSideSwapConnection {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("FakeSideSwapConnection")
            .field("inbox", &self.inbox)
            .field("closed", &self.closed)
            .finish_non_exhaustive()
    }
}

impl WsConnector for FakeSideSwap {
    type Connection = FakeSideSwapConnection;

    fn connect(&self, _url: &str) -> impl Future<Output = Result<Self::Connection>> + MaybeSend {
        self.state().connections += 1;
        std::future::ready(Ok(FakeSideSwapConnection {
            shared: self.shared.clone(),
            inbox: VecDeque::new(),
            closed: false,
        }))
    }
}

// Explicit futures keep the MaybeSend bound visible at the impl site.
#[allow(clippy::manual_async_fn)]
impl WsConnection for FakeSideSwapConnection {
    fn send_text(&mut self, text: String) -> impl Future<Output = Result<()>> + MaybeSend {
        async move {
            if self.closed {
                return Err(Error::Network("ws send: connection closed".into()));
            }
            let frame: Value = serde_json::from_str(&text).unwrap_or(Value::String(text));
            let mut state = self.shared.state.lock().expect("poisoned");
            let taker_sign = frame["params"].get("taker_sign").map(|_| state.next_taker_sign());
            if taker_sign == Some(TakerSign::SendFails) {
                self.closed = true;
                return Err(Error::Network("ws send: connection reset".into()));
            }
            state.received.push(frame.clone());
            let answer = state.answer(&frame, taker_sign);
            drop(state);
            self.inbox.extend(answer);
            Ok(())
        }
    }

    fn recv(&mut self) -> impl Future<Output = Result<WsMessage>> + MaybeSend {
        async move {
            if self.closed {
                return Ok(WsMessage::Closed);
            }
            match self.inbox.pop_front() {
                Some(Inbound::Frame(text)) => Ok(WsMessage::Text(text)),
                Some(Inbound::Timeout) | None => Err(Error::Timeout("ws recv: no frame in time".into())),
                Some(Inbound::Closed) => {
                    self.closed = true;
                    Ok(WsMessage::Closed)
                }
                Some(Inbound::Hang) => {
                    self.shared.release.wait().await;
                    self.closed = true;
                    Ok(WsMessage::Closed)
                }
            }
        }
    }

    fn close(&mut self) -> impl Future<Output = Result<()>> + MaybeSend {
        self.closed = true;
        std::future::ready(Ok(()))
    }
}

/// Direction of one recorded frame.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Direction {
    /// From the app to the server.
    Sent,
    /// From the server to the app.
    Received,
}

/// One recorded frame. Frames that are not JSON are kept as JSON strings.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TranscriptEntry {
    pub dir: Direction,
    pub frame: Value,
}

/// Every frame of a session, in order.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Transcript {
    pub entries: Vec<TranscriptEntry>,
}

/// A recorded swap: what the app asked, the quote it accepted, and the PSET
/// the server sent for it.
#[derive(Debug, Clone, PartialEq)]
pub struct SwapFixture {
    /// Params of the `start_quotes` sent before the accepted quote.
    pub start_quotes: Value,
    /// The `params.quote` object of the accepted quote.
    pub quote: Value,
    /// PSET (base64) of the `get_quote` answer.
    pub pset: String,
    /// PSET (base64) the app sent with `taker_sign`, if it signed.
    pub signed_pset: Option<String>,
    /// Txid of the `taker_sign` answer, if the swap went out.
    pub txid: Option<String>,
    /// Side of the fee (`Base` or `Quote`) in the `start_quotes` answer.
    pub fee_asset: Option<String>,
}

impl Transcript {
    /// One JSON entry per line.
    pub fn to_json_lines(&self) -> String {
        self.entries.iter().map(|e| serde_json::to_string(e).expect("json") + "\n").collect()
    }

    /// Parses [`Self::to_json_lines`]. Blank lines are skipped.
    pub fn from_json_lines(text: &str) -> Result<Self> {
        let entries = text
            .lines()
            .filter(|l| !l.trim().is_empty())
            .map(serde_json::from_str::<TranscriptEntry>)
            .collect::<std::result::Result<_, _>>()?;
        Ok(Self { entries })
    }

    /// Loads `tests/fixtures/sideswap/<name>.jsonl`.
    pub fn load_fixture(name: &str) -> Result<Self> {
        Self::from_json_lines(&super::fixtures::read(&format!("sideswap/{name}.jsonl")))
    }

    fn sent(&self) -> impl Iterator<Item = &Value> {
        self.entries.iter().filter(|e| e.dir == Direction::Sent).map(|e| &e.frame)
    }

    fn received(&self) -> impl Iterator<Item = &Value> {
        self.entries.iter().filter(|e| e.dir == Direction::Received).map(|e| &e.frame)
    }

    fn answer_to(&self, request: &Value) -> Option<&Value> {
        let id = request.get("id")?;
        self.received().find(|f| f.get("id") == Some(id) && f.get("result").is_some())
    }

    /// The last swap of the session: the last `get_quote`, its answer, the
    /// quote it names, and the `taker_sign` that followed, if any.
    pub fn swap_fixture(&self) -> Option<SwapFixture> {
        let sent: Vec<&Value> = self.sent().collect();
        let at = sent.iter().rposition(|f| f["params"].get("get_quote").is_some())?;
        let get_quote = sent[at];
        let quote_id = get_quote["params"]["get_quote"]["quote_id"].as_u64()?;
        let pset = self.answer_to(get_quote)?["result"]["get_quote"]["pset"].as_str()?.to_owned();
        let quote = self
            .received()
            .filter_map(|f| f["params"].get("quote"))
            .find(|q| q["status"]["Success"]["quote_id"].as_u64() == Some(quote_id))?
            .clone();
        let start_quotes_request = sent[..at].iter().rev().find(|f| f["params"].get("start_quotes").is_some())?;
        let start_quotes = start_quotes_request["params"]["start_quotes"].clone();
        let fee_asset = self
            .answer_to(start_quotes_request)
            .and_then(|a| a["result"]["start_quotes"]["fee_asset"].as_str())
            .map(str::to_owned);
        let taker_sign = sent[at..].iter().find(|f| f["params"].get("taker_sign").is_some());
        let signed_pset = taker_sign.and_then(|f| f["params"]["taker_sign"]["pset"].as_str()).map(str::to_owned);
        let txid = taker_sign
            .and_then(|f| self.answer_to(f))
            .and_then(|a| a["result"]["taker_sign"]["txid"].as_str())
            .map(str::to_owned);
        Some(SwapFixture { start_quotes, quote, pset, signed_pset, txid, fee_asset })
    }
}

/// [`WsConnector`] that records every frame of `inner` into a
/// [`Transcript`]. The API key and the session cookie of `login_client` are
/// never recorded.
#[derive(Clone)]
pub struct RecordingWs<C> {
    inner: C,
    log: Arc<Mutex<Vec<TranscriptEntry>>>,
}

impl<C> std::fmt::Debug for RecordingWs<C> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("RecordingWs").finish_non_exhaustive()
    }
}

impl<C> RecordingWs<C> {
    /// Records the sessions of `inner`.
    pub fn new(inner: C) -> Self {
        Self { inner, log: Arc::default() }
    }

    /// Every frame recorded so far, over all connections.
    pub fn transcript(&self) -> Transcript {
        Transcript { entries: self.log.lock().expect("poisoned").clone() }
    }
}

/// Connection made by [`RecordingWs`].
pub struct RecordingConnection<T> {
    inner: T,
    log: Arc<Mutex<Vec<TranscriptEntry>>>,
}

impl<T> std::fmt::Debug for RecordingConnection<T> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("RecordingConnection").finish_non_exhaustive()
    }
}

fn record(log: &Mutex<Vec<TranscriptEntry>>, dir: Direction, text: &str) {
    let mut frame: Value = serde_json::from_str(text).unwrap_or_else(|_| Value::String(text.to_owned()));
    if let Some(key) = frame.get_mut("params").and_then(|p| p.get_mut("api_key")) {
        *key = json!(REDACTED);
    }
    // The session cookie of the login answer resumes the session.
    if let Some(cookie) = frame.get_mut("result").and_then(|r| r.get_mut("cookie")) {
        *cookie = json!(REDACTED);
    }
    log.lock().expect("poisoned").push(TranscriptEntry { dir, frame });
}

impl<C: WsConnector> WsConnector for RecordingWs<C> {
    type Connection = RecordingConnection<C::Connection>;

    fn connect(&self, url: &str) -> impl Future<Output = Result<Self::Connection>> + MaybeSend {
        let log = self.log.clone();
        let connect = self.inner.connect(url);
        async move { Ok(RecordingConnection { inner: connect.await?, log }) }
    }
}

#[allow(clippy::manual_async_fn)]
impl<T: WsConnection> WsConnection for RecordingConnection<T> {
    fn send_text(&mut self, text: String) -> impl Future<Output = Result<()>> + MaybeSend {
        async move {
            record(&self.log, Direction::Sent, &text);
            self.inner.send_text(text).await
        }
    }

    fn recv(&mut self) -> impl Future<Output = Result<WsMessage>> + MaybeSend {
        async move {
            let message = self.inner.recv().await?;
            match &message {
                WsMessage::Text(text) => record(&self.log, Direction::Received, text),
                WsMessage::Binary(bytes) => record(&self.log, Direction::Received, &String::from_utf8_lossy(bytes)),
                WsMessage::Closed => {}
            }
            Ok(message)
        }
    }

    fn close(&mut self) -> impl Future<Output = Result<()>> + MaybeSend {
        self.inner.close()
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use std::future::ready;
    use std::pin::pin;
    use std::task::Context;

    use super::*;
    use crate::domain::{AppNetwork, ChainId, LiquidUtxo, WalletCredentials};
    use crate::sideswap::protocol::QuoteOutcome;
    use crate::sideswap::swap::StartQuoteOutcome;
    use crate::sideswap::{AcceptedQuote, SwapRejectReason, SwapService, SwapSigner};
    use crate::testing::{block_on, FixedClock, MemoryKv};
    use crate::wallet::{EndpointResolver, LiquidWallet};

    const LBTC: &str = "lbtc";
    const USDT: &str = "usdt";
    const ABANDON: &str =
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

    fn utxos() -> Vec<LiquidUtxo> {
        vec![LiquidUtxo {
            txid: "f".into(),
            vout: 0,
            asset_id: LBTC.into(),
            asset_blinding_factor: "abf".into(),
            value_sat: 500_000,
            value_blinding_factor: "vbf".into(),
        }]
    }

    struct Signer {
        signed: Arc<Mutex<Vec<String>>>,
    }

    impl SwapSigner for Signer {
        fn liquid_utxos(&self) -> impl Future<Output = Result<Vec<LiquidUtxo>>> + MaybeSend {
            ready(Ok(utxos()))
        }
        fn swap_address(&self) -> impl Future<Output = Result<String>> + MaybeSend {
            ready(Ok("lq1swap".to_owned()))
        }
        fn sign_swap_pset(
            &self,
            pset_b64: &str,
            _quote: &AcceptedQuote,
        ) -> impl Future<Output = Result<String>> + MaybeSend {
            self.signed.lock().unwrap().push(pset_b64.to_owned());
            ready(Ok(format!("signed:{pset_b64}")))
        }
    }

    /// Signs the way the Liquid wallet does: only a PSET that matches the
    /// accepted quote (`LiquidWallet::sign_swap_pset`). The wallet owns no
    /// coin, so it offers the ones [`Signer`] offers. It keeps the PSETs it
    /// was asked to sign.
    struct WalletSigner {
        wallet: LiquidWallet<MemoryKv, FixedClock>,
        asked: Arc<Mutex<Vec<String>>>,
    }

    impl SwapSigner for WalletSigner {
        fn liquid_utxos(&self) -> impl Future<Output = Result<Vec<LiquidUtxo>>> + MaybeSend {
            ready(Ok(utxos()))
        }
        fn swap_address(&self) -> impl Future<Output = Result<String>> + MaybeSend {
            ready(Ok("lq1swap".to_owned()))
        }
        fn sign_swap_pset(
            &self,
            pset_b64: &str,
            quote: &AcceptedQuote,
        ) -> impl Future<Output = Result<String>> + MaybeSend {
            self.asked.lock().unwrap().push(pset_b64.to_owned());
            ready(self.wallet.sign_swap_pset(pset_b64, ABANDON, quote))
        }
    }

    fn fake() -> FakeSideSwap {
        let fake = FakeSideSwap::new();
        fake.add_market(LBTC, USDT, "Stablecoin");
        fake
    }

    fn service<C: WsConnector>(connector: C, signed: &Arc<Mutex<Vec<String>>>) -> SwapService<C, Signer> {
        SwapService::new(
            SideSwapClient::new(connector, FAKE_API_KEY),
            Signer { signed: signed.clone() },
            Arc::new(crate::testing::FixedClock::new(0)),
        )
    }

    /// Starts a quote for 20 000 sats of L-BTC and returns its quote id.
    fn quoted<C: WsConnector>(svc: &mut SwapService<C, Signer>) -> u64 {
        let out = block_on(svc.start_quote(LBTC, USDT, 20_000, 0)).unwrap();
        assert!(matches!(out, StartQuoteOutcome::Started(_)));
        let quote = block_on(svc.next_quote()).unwrap();
        quote.quote().expect("a success quote").quote_id
    }

    // A swap through the real service and the fake server, up to the
    // wallet's check: the injected PSET reaches the wallet verbatim, and
    // "cHNldA==" (base64 for "pset", no transaction) is refused, so nothing
    // is submitted. Signed swaps go through the fake server in
    // `wallet::liquid::swap_sign` and `sideswap::recorded`.
    #[test]
    fn full_swap_flow_through_the_real_service() {
        let fake = fake();
        fake.set_quote(QuoteTerms::Success {
            base_amount: 20_000,
            quote_amount: 1_200_000,
            server_fee: 20,
            fixed_fee: 30,
            ttl: 30_000,
        });
        fake.inject_pset("cHNldA==");
        let creds = WalletCredentials { mnemonic: ABANDON.into(), network: AppNetwork::Testnet };
        let endpoints = EndpointResolver::new(Default::default(), 1);
        let wallet = block_on(LiquidWallet::connect(&creds, MemoryKv::new(), FixedClock::new(0), endpoints)).unwrap();
        let asked = Arc::default();
        let mut svc = SwapService::new(
            SideSwapClient::new(fake.clone(), FAKE_API_KEY),
            WalletSigner { wallet, asked: Arc::clone(&asked) },
            Arc::new(FixedClock::new(0)),
        );

        let out = block_on(svc.start_quote(LBTC, USDT, 20_000, 0)).unwrap();
        let StartQuoteOutcome::Started(intent) = out else { panic!("not started") };
        assert_eq!(intent.quote_sub_id, Some(1));
        let quote = block_on(svc.next_quote()).unwrap();
        assert!(quote.matches_intent(LBTC, USDT, 20_000), "the quote echoes the request");
        let terms = quote.quote().unwrap().clone();
        assert_eq!((terms.quote_id, terms.base_amount, terms.quote_amount), (1, 20_000, 1_200_000));

        let err = block_on(svc.execute_swap(terms.quote_id)).unwrap_err();
        assert_eq!(err, Error::SwapPsetRejected { reason: SwapRejectReason::Unreadable });
        assert_eq!(asked.lock().unwrap().as_slice(), ["cHNldA=="], "the injected PSET reached the wallet");
        assert!(fake.taker_sign_psets().is_empty(), "nothing was submitted");
        assert_eq!(
            fake.calls(),
            ["login_client", "market.list_markets", "market.start_quotes", "market.stop_quotes", "market.get_quote"]
        );
        let start = &fake.received()[2]["params"]["start_quotes"];
        assert_eq!(
            (start["change_address"].as_str(), start["utxos"][0]["txid"].as_str()),
            (Some("lq1swap"), Some("f"))
        );
    }

    #[test]
    fn quote_statuses_and_a_silent_subscription() {
        let fake = fake();
        let signed = Arc::default();
        let mut svc = service(fake.clone(), &signed);
        fake.set_quote(QuoteTerms::LowBalance {
            available: 5,
            base_amount: 20_000,
            quote_amount: 1,
            server_fee: 1,
            fixed_fee: 1,
        });
        block_on(svc.start_quote(LBTC, USDT, 20_000, 0)).unwrap();
        assert!(block_on(svc.next_quote()).unwrap().is_low_balance());

        fake.set_quote(QuoteTerms::Error("no liquidity".into()));
        svc.reset_quote_progress();
        block_on(svc.start_quote(LBTC, USDT, 20_000, 0)).unwrap();
        assert_eq!(block_on(svc.next_quote()).unwrap().error_message(), Some("no liquidity"));

        fake.set_quote(QuoteTerms::Silent);
        svc.reset_quote_progress();
        block_on(svc.start_quote(LBTC, USDT, 20_000, 0)).unwrap();
        let err = block_on(svc.next_quote()).unwrap_err();
        assert!(matches!(err, Error::Timeout(_)), "nothing to read reads as the adapter timeout: {err:?}");
    }

    #[test]
    fn tampered_pset_reaches_the_signer_verbatim() {
        let fake = fake();
        let signed = Arc::default();
        let mut svc = service(fake.clone(), &signed);
        let id = quoted(&mut svc);
        fake.inject_pset("dGFtcGVyZWQ=");
        assert_eq!(block_on(svc.get_quote_pset(id)).unwrap(), "dGFtcGVyZWQ=");
        fake.set_get_quote(GetQuote::Error("quote expired".into()));
        let err = block_on(svc.get_quote_pset(id)).unwrap_err();
        assert_eq!(err, Error::Protocol("quote expired".into()));
    }

    #[test]
    fn taker_sign_reject_keeps_the_message_of_the_server() {
        let fake = fake();
        fake.set_taker_sign(TakerSign::Reject("utxo already spent".into()));
        let signed = Arc::default();
        let mut svc = service(fake.clone(), &signed);
        let id = quoted(&mut svc);
        // Once signed material went out, every submission error is
        // ambiguous; the message of the server stays in it.
        let err = block_on(svc.execute_swap(id)).unwrap_err();
        assert!(
            matches!(&err, Error::SubmissionUnknown { chain: ChainId::Liquid, message } if message.contains("utxo already spent")),
            "{err:?}"
        );
        assert_eq!(fake.taker_sign_psets().len(), 1);
    }

    #[test]
    fn taker_sign_timeout_is_unknown_and_drops_the_connection() {
        let fake = fake();
        fake.set_taker_sign(TakerSign::Timeout);
        let signed = Arc::default();
        let mut svc = service(fake.clone(), &signed);
        let id = quoted(&mut svc);
        let err = block_on(svc.execute_swap_authorized(id, &|| Ok(()))).unwrap_err();
        assert!(matches!(err, Error::SubmissionUnknown { chain: ChainId::Liquid, .. }), "{err:?}");
        // No answer while one was due: the connection is dead, and the next
        // call opens a new one. The swap is not sent again on it.
        assert!(!svc.client_mut().is_connected());
        assert_eq!(fake.taker_sign_psets().len(), 1, "the server got it, once");
        assert_eq!(fake.connections(), 1);
    }

    #[test]
    fn dropped_taker_sign_is_not_sent_again() {
        let fake = fake();
        fake.set_taker_sign(TakerSign::Drop);
        let signed = Arc::default();
        let mut svc = service(fake.clone(), &signed);
        let id = quoted(&mut svc);
        let err = block_on(svc.execute_swap_authorized(id, &|| Ok(()))).unwrap_err();
        assert!(matches!(err, Error::SubmissionUnknown { .. }), "{err:?}");
        assert!(!svc.client_mut().is_connected());
        assert_eq!(fake.taker_sign_psets().len(), 1, "a signed swap is never resent");
        assert_eq!(fake.connections(), 1);
    }

    #[test]
    fn failed_send_never_reaches_the_server() {
        let fake = fake();
        fake.queue_taker_sign(TakerSign::SendFails);
        let signed = Arc::default();
        let mut svc = service(fake.clone(), &signed);
        let id = quoted(&mut svc);
        let err = block_on(svc.execute_swap(id)).unwrap_err();
        assert!(matches!(&err, Error::SubmissionUnknown { message, .. } if message.starts_with("network")), "{err:?}");
        assert!(fake.taker_sign_psets().is_empty());
        assert!(fake.calls().ends_with(&["market.get_quote".to_owned()]));
    }

    #[test]
    fn hung_taker_sign_waits_until_released() {
        let fake = fake();
        fake.set_taker_sign(TakerSign::Hang);
        let signed = Arc::default();
        let mut svc = service(fake.clone(), &signed);
        let id = quoted(&mut svc);
        let mut swap = pin!(svc.execute_swap(id));
        let mut cx = Context::from_waker(futures::task::noop_waker_ref());
        assert!(swap.as_mut().poll(&mut cx).is_pending());
        assert!(swap.as_mut().poll(&mut cx).is_pending(), "still waiting");
        assert_eq!(fake.taker_sign_psets().len(), 1);
        fake.release_hangs();
        let err = block_on(swap).unwrap_err();
        assert!(
            matches!(&err, Error::SubmissionUnknown { message, .. } if message.starts_with("network")),
            "the released connection reads as closed: {err:?}"
        );
    }

    #[test]
    fn queued_taker_sign_modes_go_first() {
        let fake = fake();
        fake.queue_taker_sign(TakerSign::Reject("busy".into()));
        let mut client = fake.client();
        let first = block_on(client.taker_sign(1, "p")).unwrap_err();
        let second = block_on(client.taker_sign(1, "p")).unwrap();
        assert_eq!((first, second.as_str()), (Error::Protocol("busy".into()), FAKE_SWAP_TXID));
    }

    #[test]
    fn custom_requests_and_server_status() {
        let fake = fake();
        fake.on_request(|frame| {
            (frame["method"] == "peg").then(|| {
                vec![json!({ "id": frame["id"], "method": "peg", "result": {
                    "order_id": "o1", "peg_addr": "addr", "created_at": 1, "expires_at": 2,
                } })]
            })
        });
        let mut client = fake.client();
        assert_eq!(block_on(client.create_peg_order(true, "bc1q")).unwrap().order_id, "o1");
        assert_eq!(block_on(client.server_status()).unwrap().min_peg_out_amount, 25_000);
        let err = block_on(client.call(&crate::sideswap::Request::new("nope", json!({})))).unwrap_err();
        assert_eq!(err, Error::Protocol("unknown request nope".into()));
    }

    #[test]
    fn recording_redacts_the_key_and_yields_a_replayable_fixture() {
        let fake = fake();
        fake.inject_pset("cmVjb3JkZWQ=");
        let recorder = RecordingWs::new(fake.clone());
        let signed = Arc::default();
        let mut svc = service(recorder.clone(), &signed);
        let id = quoted(&mut svc);
        let txid = block_on(svc.execute_swap(id)).unwrap();

        let transcript = recorder.transcript();
        let login = &transcript.entries[0];
        assert_eq!((login.dir, &login.frame["params"]["api_key"]), (Direction::Sent, &json!(REDACTED)));
        assert!(!transcript.to_json_lines().contains(FAKE_API_KEY));
        let answer = &transcript.entries[1];
        assert_eq!((answer.dir, &answer.frame["result"]["cookie"]), (Direction::Received, &json!(REDACTED)));
        assert!(!transcript.to_json_lines().contains(FAKE_SESSION_COOKIE));
        let reparsed = Transcript::from_json_lines(&transcript.to_json_lines()).unwrap();
        assert_eq!(reparsed, transcript);

        let fixture = reparsed.swap_fixture().unwrap();
        assert_eq!(fixture.pset, "cmVjb3JkZWQ=");
        assert_eq!(fixture.quote["status"]["Success"]["quote_id"], id);
        assert_eq!(fixture.start_quotes["amount"], 20_000);
        assert_eq!(fixture.signed_pset.as_deref(), Some("signed:cmVjb3JkZWQ="));
        assert_eq!(fixture.txid, Some(txid));

        // The fixture drives a new fake: same market, same quote, same PSET.
        let replay = FakeSideSwap::replaying(&fixture);
        let mut svc = service(replay, &signed);
        let quote = {
            block_on(svc.start_quote(LBTC, USDT, 20_000, 0)).unwrap();
            block_on(svc.next_quote()).unwrap()
        };
        assert!(matches!(&quote.outcome, QuoteOutcome::Success(q) if q.quote_id == id));
        assert_eq!(block_on(svc.get_quote_pset(id)).unwrap(), "cmVjb3JkZWQ=");
    }

    #[test]
    fn a_transcript_without_a_swap_has_no_fixture() {
        let transcript = Transcript::from_json_lines("\n{\"dir\":\"sent\",\"frame\":{\"id\":1}}\n").unwrap();
        assert_eq!(transcript.entries.len(), 1);
        assert!(transcript.swap_fixture().is_none());
        assert!(Transcript::from_json_lines("not json").is_err());
    }
}
