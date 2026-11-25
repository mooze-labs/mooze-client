//! SideSwap WebSocket JSON-RPC client.
//!
//! The client runs no background task. [`SideSwapClient::call`] reads frames
//! until the matching id arrives and queues every other frame as a
//! [`Notification`]. Callers drain the queue or wait with
//! [`SideSwapClient::next_event`].

use std::collections::VecDeque;
use std::sync::Arc;

use serde::de::DeserializeOwned;
use serde_json::Value;

use super::protocol::{
    describe_rpc_error, AssetPairMarketData, Notification, PegOrderResponse, PegOrderStatus, Request, RequestIdGen,
    ServerStatus, SideswapAsset, SideswapMarket, StartQuotes, StartQuotesResult, PEG_IN_WALLET_BALANCE,
    PEG_OUT_WALLET_BALANCE, SIDESWAP_API_URL,
};
use crate::ports::{Clock, WsConnection, WsConnector, WsMessage};
use crate::{Error, Result};

/// Message when the client is disposed.
pub const CLOSED_MESSAGE: &str = "conexão encerrada";
/// Message when `result` is not an object.
pub const UNEXPECTED_RESULT: &str = "resposta inesperada do servidor SideSwap";

/// JSON-RPC client over a [`WsConnector`].
pub struct SideSwapClient<C: WsConnector> {
    connector: C,
    url: String,
    api_key: String,
    conn: Option<C::Connection>,
    /// Whether `conn` finished its `login_client`. A login whose future was
    /// dropped (the event driver yields the session that way) leaves a
    /// connection without one, which must never carry a request.
    logged_in: bool,
    ids: RequestIdGen,
    notifications: VecDeque<Notification>,
    disposed: bool,
    clock: Option<Arc<dyn Clock>>,
    last_frame_ms: Option<u64>,
    login_result: Option<Value>,
}

impl<C: WsConnector> std::fmt::Debug for SideSwapClient<C> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SideSwapClient")
            .field("url", &self.url)
            .field("connected", &self.is_connected())
            .field("queued", &self.notifications.len())
            .field("disposed", &self.disposed)
            .finish_non_exhaustive()
    }
}

impl<C: WsConnector> SideSwapClient<C> {
    /// Client for the production endpoint. Does not connect yet.
    pub fn new(connector: C, api_key: impl Into<String>) -> Self {
        Self {
            connector,
            url: SIDESWAP_API_URL.to_owned(),
            api_key: api_key.into(),
            conn: None,
            logged_in: false,
            ids: RequestIdGen::default(),
            notifications: VecDeque::new(),
            disposed: false,
            clock: None,
            last_frame_ms: None,
            login_result: None,
        }
    }

    /// Overrides the endpoint URL.
    pub fn with_url(mut self, url: impl Into<String>) -> Self {
        self.url = url.into();
        self
    }

    /// Records the time of each received frame for idle checks.
    pub fn with_clock(mut self, clock: Arc<dyn Clock>) -> Self {
        self.clock = Some(clock);
        self
    }

    /// True while a connection is open and logged in.
    pub fn is_connected(&self) -> bool {
        self.conn.is_some() && self.logged_in
    }

    /// True after [`Self::dispose`].
    pub fn is_disposed(&self) -> bool {
        self.disposed
    }

    /// Time of the last received frame, if a clock is set.
    pub fn last_frame_ms(&self) -> Option<u64> {
        self.last_frame_ms
    }

    /// Result of the last `login_client`.
    pub fn login_result(&self) -> Option<&Value> {
        self.login_result.as_ref()
    }

    /// Opens the connection and sends `login_client`, like `SideswapService.init`.
    /// No-op when already connected.
    pub async fn connect(&mut self) -> Result<()> {
        if self.disposed {
            return Err(Error::Protocol(CLOSED_MESSAGE.into()));
        }
        if self.is_connected() {
            return Ok(());
        }
        // A connection left without its login is not used: a new one logs in.
        self.close_transport().await;
        let conn = self.connector.connect(&self.url).await?;
        self.conn = Some(conn);
        self.logged_in = false;
        self.touch();
        let login = Request::login(&self.api_key);
        let result = self.call_connected(&login, Value::is_object).await?;
        self.login_result = Some(result);
        self.logged_in = true;
        Ok(())
    }

    /// Closes the transport and connects again with a fresh login.
    pub async fn force_reconnect(&mut self) -> Result<()> {
        if self.disposed {
            return Ok(());
        }
        self.close_transport().await;
        self.connect().await
    }

    /// Closes the connection for good. Later calls fail fast.
    pub async fn dispose(&mut self) {
        if self.disposed {
            return;
        }
        self.disposed = true;
        self.notifications.clear();
        self.close_transport().await;
    }

    async fn close_transport(&mut self) {
        if let Some(mut c) = self.conn.take() {
            // Best-effort close, like `_teardownTransport`.
            let _ = c.close().await;
        }
    }

    fn touch(&mut self) {
        if let Some(c) = &self.clock {
            self.last_frame_ms = Some(c.now_ms());
        }
    }

    /// Sends `req` and waits for the response with the same id.
    ///
    /// Connects first when needed. An RPC `error` or a non-object `result`
    /// becomes [`Error::Protocol`] with the server text. A closed transport
    /// becomes [`Error::Network`]. Timeouts are the platform's job: the
    /// connection's `recv` returns [`Error::Timeout`] after
    /// [`super::protocol::DEFAULT_REQUEST_TIMEOUT_MS`].
    pub async fn call(&mut self, req: &Request) -> Result<Value> {
        self.call_with(req, Value::is_object).await
    }

    /// Sends `req` and waits for an acknowledgement without data.
    ///
    /// SideSwap answers such a method (`Empty` in its API crate, for example
    /// `peg_return_address`) with `"result": null`, which [`Self::call`]
    /// refuses. An object is taken too. Errors are those of [`Self::call`].
    pub async fn call_ack(&mut self, req: &Request) -> Result<()> {
        self.call_with(req, |r| r.is_null() || r.is_object()).await.map(drop)
    }

    /// [`Self::call`], taking a `result` that passes `accept`.
    async fn call_with(&mut self, req: &Request, accept: fn(&Value) -> bool) -> Result<Value> {
        if self.disposed {
            return Err(Error::Protocol(CLOSED_MESSAGE.into()));
        }
        self.connect().await?;
        match self.call_connected(req, accept).await {
            // The server, a proxy or the OS dropped an idle connection, for
            // example while the app slept: the request got no answer. A new
            // connection answers it, once. A signed swap or a peg order is
            // not sent again (see `Request::is_resendable`).
            Err(Error::Network(_)) if !self.is_connected() && req.is_resendable() => {
                self.connect().await?;
                self.call_connected(req, accept).await
            }
            result => result,
        }
    }

    async fn call_connected(&mut self, req: &Request, accept: fn(&Value) -> bool) -> Result<Value> {
        let id = self.ids.allocate();
        self.send_raw(req.encode(id)).await?;
        loop {
            let frame = match self.read_frame().await {
                Ok(frame) => frame,
                // No frame at all while an answer is due: the server answers
                // at once, so the connection died without a word, as when the
                // phone changes networks. It is dropped, or every later call
                // would wait out the timeout on it again; the next call opens
                // a new one. A quiet socket without a request (the event
                // driver's read) is not dropped: see `read_frame`.
                Err(e @ Error::Timeout(_)) => {
                    self.close_transport().await;
                    return Err(e);
                }
                Err(e) => return Err(e),
            };
            let Some(frame) = frame else { continue };
            if frame.get("id").and_then(Value::as_u64) == Some(id) {
                if let Some(err) = frame.get("error").filter(|e| !e.is_null()) {
                    // The error also goes out on the market stream.
                    if let Some(n) = Notification::from_frame(&frame) {
                        self.notifications.push_back(n);
                    }
                    return Err(Error::Protocol(describe_rpc_error(err)));
                }
                return match frame.get("result") {
                    Some(r) if accept(r) => Ok(r.clone()),
                    _ => Err(Error::Protocol(UNEXPECTED_RESULT.into())),
                };
            }
            // Unknown ids are not misrouted: they become notifications.
            if let Some(n) = Notification::from_frame(&frame) {
                self.notifications.push_back(n);
            }
        }
    }

    /// Calls and decodes the result as `T`.
    pub async fn call_typed<T: DeserializeOwned>(&mut self, req: &Request) -> Result<T> {
        let v = self.call(req).await?;
        Ok(serde_json::from_value(v)?)
    }

    async fn send_raw(&mut self, text: String) -> Result<()> {
        let conn = self.conn.as_mut().ok_or_else(|| Error::Network("sideswap not connected".into()))?;
        match conn.send_text(text).await {
            Ok(()) => Ok(()),
            Err(e) => {
                // A send error drops the transport.
                self.conn = None;
                Err(e)
            }
        }
    }

    /// Reads one frame. `None` for keepalive or non-JSON frames.
    async fn read_frame(&mut self) -> Result<Option<Value>> {
        let conn = self.conn.as_mut().ok_or_else(|| Error::Network("sideswap not connected".into()))?;
        let msg = match conn.recv().await {
            Ok(m) => m,
            Err(e) => {
                if !matches!(e, Error::Timeout(_)) {
                    self.conn = None;
                }
                return Err(e);
            }
        };
        let text = match msg {
            WsMessage::Text(t) => t,
            WsMessage::Binary(b) => String::from_utf8_lossy(&b).into_owned(),
            WsMessage::Closed => {
                self.conn = None;
                return Err(Error::Network("sideswap connection closed".into()));
            }
        };
        self.touch();
        let trimmed = text.trim();
        if trimmed == "ping" || trimmed == "pong" {
            return Ok(None);
        }
        // Non-JSON frames are ignored.
        match serde_json::from_str::<Value>(trimmed) {
            Ok(v @ Value::Object(_)) => Ok(Some(v)),
            _ => Ok(None),
        }
    }

    /// Takes every queued notification.
    pub fn drain_notifications(&mut self) -> Vec<Notification> {
        self.notifications.drain(..).collect()
    }

    /// Returns the next notification, reading frames if the queue is empty.
    pub async fn next_event(&mut self) -> Result<Notification> {
        if let Some(n) = self.notifications.pop_front() {
            return Ok(n);
        }
        if self.disposed {
            return Err(Error::Protocol(CLOSED_MESSAGE.into()));
        }
        self.connect().await?;
        // The login may have buffered pushes.
        if let Some(n) = self.notifications.pop_front() {
            return Ok(n);
        }
        loop {
            if let Some(frame) = self.read_frame().await? {
                if let Some(n) = Notification::from_frame(&frame) {
                    return Ok(n);
                }
            }
        }
    }

    /// `server_status`.
    pub async fn server_status(&mut self) -> Result<ServerStatus> {
        self.call_typed(&Request::server_status()).await
    }

    /// `assets`. Usual values: `all_assets` true, `embedded_icons` false.
    pub async fn assets(&mut self, all_assets: bool, embedded_icons: bool) -> Result<Vec<SideswapAsset>> {
        let v = self.call(&Request::assets(all_assets, embedded_icons)).await?;
        sub_field(&v, &["assets"])
    }

    /// `market` / `list_markets`.
    pub async fn list_markets(&mut self) -> Result<Vec<SideswapMarket>> {
        let v = self.call(&Request::list_markets()).await?;
        sub_field(&v, &["list_markets", "markets"])
    }

    /// `market` / `start_quotes`. Quotes then arrive as notifications.
    pub async fn start_quotes(&mut self, req: &StartQuotes) -> Result<StartQuotesResult> {
        let v = self.call(&Request::start_quotes(req)).await?;
        sub_field(&v, &["start_quotes"])
    }

    /// `market` / `stop_quotes`.
    pub async fn stop_quotes(&mut self) -> Result<()> {
        self.call(&Request::stop_quotes()).await.map(|_| ())
    }

    /// `market` / `get_quote`: returns the PSET to sign.
    pub async fn get_quote_pset(&mut self, quote_id: u64) -> Result<String> {
        let v = self.call(&Request::get_quote(quote_id)).await?;
        sub_field(&v, &["get_quote", "pset"])
    }

    /// `market` / `taker_sign`: submits the signed PSET, returns the txid.
    pub async fn taker_sign(&mut self, quote_id: u64, pset: &str) -> Result<String> {
        let v = self.call(&Request::taker_sign(quote_id, pset)).await?;
        sub_field(&v, &["taker_sign", "txid"])
    }

    /// `market` / `chart_sub`: returns the initial chart points.
    pub async fn chart_sub(&mut self, base: &str, quote: &str) -> Result<Vec<AssetPairMarketData>> {
        let v = self.call(&Request::chart_sub(base, quote)).await?;
        sub_field(&v, &["chart_sub", "data"])
    }

    /// `market` / `chart_unsub`.
    pub async fn chart_unsub(&mut self, base: &str, quote: &str) -> Result<()> {
        self.call(&Request::chart_unsub(base, quote)).await.map(|_| ())
    }

    /// `peg`: creates a peg order.
    pub async fn create_peg_order(&mut self, peg_in: bool, receive_address: &str) -> Result<PegOrderResponse> {
        self.call_typed(&Request::peg(peg_in, receive_address)).await
    }

    /// `peg_status` for one order.
    pub async fn fetch_peg_status(&mut self, peg_in: bool, order_id: &str) -> Result<PegOrderStatus> {
        self.call_typed(&Request::peg_status(peg_in, order_id)).await
    }

    /// Subscribes to `PegInWalletBalance` or `PegOutWalletBalance`.
    pub async fn subscribe_wallet_balance(&mut self, peg_in: bool) -> Result<Value> {
        let name = if peg_in { PEG_IN_WALLET_BALANCE } else { PEG_OUT_WALLET_BALANCE };
        self.call(&Request::subscribe_value(name)).await
    }

    /// Unsubscribes from a wallet balance value.
    pub async fn unsubscribe_wallet_balance(&mut self, peg_in: bool) -> Result<Value> {
        let name = if peg_in { PEG_IN_WALLET_BALANCE } else { PEG_OUT_WALLET_BALANCE };
        self.call(&Request::unsubscribe_value(name)).await
    }
}

fn sub_field<T: DeserializeOwned>(v: &Value, path: &[&str]) -> Result<T> {
    let mut cur = v;
    for p in path {
        cur = cur.get(*p).ok_or_else(|| Error::Protocol(format!("missing field {p}")))?;
    }
    Ok(serde_json::from_value(cur.clone())?)
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use serde_json::json;

    use super::*;
    use crate::ports::MaybeSend;
    use crate::sideswap::protocol::QuoteOutcome;
    use crate::testing::{block_on, FixedClock, MockWs};
    use std::future::Future;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;

    fn id_of(frame: &str) -> u64 {
        serde_json::from_str::<Value>(frame).unwrap()["id"].as_u64().unwrap()
    }
    fn method_of(frame: &str) -> String {
        serde_json::from_str::<Value>(frame).unwrap()["method"].as_str().unwrap().to_owned()
    }

    fn login_ok(frame: &str) -> Option<Vec<String>> {
        (method_of(frame) == "login_client")
            .then(|| vec![json!({"id": id_of(frame), "method": "login_client", "result": {}}).to_string()])
    }

    #[test]
    fn future_is_send() {
        fn assert_send<T: Send>(_: T) {}
        let mut c = SideSwapClient::new(MockWs::new(|_| vec![]), "k");
        assert_send(c.call(&Request::server_status()));
    }

    #[test]
    fn connect_logs_in_and_calls_with_distinct_ids() {
        let ws = MockWs::new(|f| {
            login_ok(f).unwrap_or_else(|| {
                vec![json!({"id": id_of(f), "method": "server_status", "result": {
                    "elements_fee_rate": 0.1, "min_peg_in_amount": 10000, "min_peg_out_amount": 25000,
                    "server_fee_percent_peg_in": 0.1, "server_fee_percent_peg_out": 0.1}})
                .to_string()]
            })
        });
        let clock = Arc::new(FixedClock::new(1234));
        let mut c = SideSwapClient::new(ws.clone(), "key").with_clock(clock);
        let s = block_on(c.server_status()).unwrap();
        assert_eq!(s.min_peg_out_amount, 25000);
        let sent = ws.sent();
        assert_eq!(method_of(&sent[0]), "login_client");
        assert_ne!(id_of(&sent[0]), id_of(&sent[1]));
        assert_eq!(c.last_frame_ms(), Some(1234));
    }

    #[test]
    fn out_of_order_responses_and_notifications_are_buffered() {
        // The server answers a stale id, pushes a quote and a balance, then answers.
        let ws = MockWs::new(|f| {
            login_ok(f).unwrap_or_else(|| {
                let id = id_of(f);
                vec![
                    "ping".to_owned(),
                    "garbage".to_owned(),
                    json!({"id": 999999, "method": "peg", "result": {"order_id": "X"}}).to_string(),
                    json!({"method": "market", "params": {"quote": {"quote_sub_id": 1, "amount": 10,
                        "asset_pair": {"base": "B", "quote": "Q"},
                        "status": {"Success": {"quote_id": 7, "base_amount": 10, "quote_amount": 6,
                        "server_fee": 1, "fixed_fee": 2, "ttl": 30000}}}}})
                    .to_string(),
                    json!({"method": "subscribed_value", "params": {"value": {"PegInWalletBalance": {"available": 5}}}})
                        .to_string(),
                    json!({"id": id, "method": "peg_status", "result": {"order_id": "B"}}).to_string(),
                ]
            })
        });
        let mut c = SideSwapClient::new(ws, "k");
        let r = block_on(c.call(&Request::peg_status(true, "B"))).unwrap();
        assert_eq!(r["order_id"], "B");
        let n = c.drain_notifications();
        assert_eq!(n.len(), 3);
        assert!(matches!(&n[0], Notification::Other(v) if v["id"] == 999999));
        match &n[1] {
            Notification::Quote(q) => assert!(matches!(q.outcome, QuoteOutcome::Success(ref s) if s.quote_id == 7)),
            other => panic!("{other:?}"),
        }
        assert_eq!(n[2], Notification::PegInWalletBalance(5));
        assert!(c.drain_notifications().is_empty());
    }

    #[test]
    fn rpc_error_and_bad_result_are_protocol_errors() {
        let ws = MockWs::new(|f| {
            login_ok(f).unwrap_or_else(|| {
                let id = id_of(f);
                if method_of(f) == "peg" {
                    vec![json!({"id": id, "error": {"code": -1, "message": "peg disabled"}}).to_string()]
                } else {
                    vec![json!({"id": id, "method": "peg_status", "result": "not-an-object"}).to_string()]
                }
            })
        });
        let mut c = SideSwapClient::new(ws, "k");
        assert_eq!(block_on(c.call(&Request::peg(true, "x"))), Err(Error::Protocol("peg disabled".into())));
        assert_eq!(block_on(c.call(&Request::peg_status(true, "x"))), Err(Error::Protocol(UNEXPECTED_RESULT.into())));
    }

    // A method without data, as `peg_return_address`, answers
    // `"result": null` (`Empty` in the sideswap_api crate). An ack takes it.
    // A data call still needs an object.
    #[test]
    fn an_ack_takes_a_null_result() {
        let ws = MockWs::new(|f| {
            login_ok(f).unwrap_or_else(|| {
                let id = id_of(f);
                let order = serde_json::from_str::<Value>(f).unwrap()["params"]["order_id"].clone();
                let frame = match order.as_str().unwrap() {
                    "null" => json!({"id": id, "method": "peg_return_address", "result": null}),
                    "object" => json!({"id": id, "method": "peg_return_address", "result": {}}),
                    "text" => json!({"id": id, "method": "peg_return_address", "result": "ok"}),
                    _ => json!({"id": id, "method": "peg_return_address"}),
                };
                vec![frame.to_string()]
            })
        });
        let mut c = SideSwapClient::new(ws, "k");
        let ack = |order: &str| Request::peg_return_address(order, "lq1ret");
        assert_eq!(block_on(c.call_ack(&ack("null"))), Ok(()));
        assert_eq!(block_on(c.call_ack(&ack("object"))), Ok(()));
        assert_eq!(block_on(c.call_ack(&ack("text"))), Err(Error::Protocol(UNEXPECTED_RESULT.into())));
        assert_eq!(block_on(c.call_ack(&ack("missing"))), Err(Error::Protocol(UNEXPECTED_RESULT.into())));
        assert_eq!(block_on(c.call(&ack("null"))), Err(Error::Protocol(UNEXPECTED_RESULT.into())));
    }

    fn count(ws: &MockWs, method: &str) -> usize {
        ws.sent().iter().filter(|f| method_of(f) == method).count()
    }

    #[test]
    fn closed_transport_is_network_error_and_reconnects() {
        // Server answers login only, so the call sees the close, on the
        // first connection and on the one it opens to send again.
        let ws = MockWs::new(|f| login_ok(f).unwrap_or_default());
        let mut c = SideSwapClient::new(ws.clone(), "k");
        assert!(matches!(block_on(c.call(&Request::server_status())), Err(Error::Network(_))));
        assert!(!c.is_connected());
        assert_eq!((count(&ws, "login_client"), count(&ws, "server_status")), (2, 2));
        let _ = block_on(c.call(&Request::server_status()));
        assert_eq!(count(&ws, "login_client"), 4);
    }

    #[test]
    fn a_request_on_a_dropped_connection_goes_out_once_more() {
        // The first connection died without notice, as after the app slept:
        // the request gets no answer. A fresh connection answers it.
        let answered = Arc::new(AtomicUsize::new(0));
        let seen = answered.clone();
        let ws = MockWs::new(move |f| {
            if let Some(login) = login_ok(f) {
                return login;
            }
            if seen.fetch_add(1, Ordering::SeqCst) == 0 {
                return vec![];
            }
            vec![json!({"id": id_of(f), "method": "server_status", "result": {"ok": true}}).to_string()]
        });
        let mut c = SideSwapClient::new(ws.clone(), "k");
        assert_eq!(block_on(c.call(&Request::server_status())), Ok(json!({"ok": true})));
        assert_eq!((count(&ws, "login_client"), count(&ws, "server_status")), (2, 2));
    }

    #[test]
    fn a_signed_swap_is_never_sent_twice() {
        // The first taker_sign may have reached the server before the drop.
        let ws = MockWs::new(|f| login_ok(f).unwrap_or_default());
        let mut c = SideSwapClient::new(ws.clone(), "k");
        assert!(matches!(block_on(c.call(&Request::taker_sign(7, "pset"))), Err(Error::Network(_))));
        assert_eq!(count(&ws, "market"), 1);
        assert!(!Request::taker_sign(7, "pset").is_resendable());
    }

    // The first `peg` may have created an order before the drop: sent
    // again on a new connection, it would create a second one. The caller
    // gets the drop, and the client stays down until the next call.
    #[test]
    fn a_peg_order_is_never_sent_twice() {
        // The server answers a `peg` only on a second connection, as if the
        // first answer was lost with its connection.
        let pegs = AtomicUsize::new(0);
        let ws = MockWs::new(move |f| {
            if let Some(login) = login_ok(f) {
                return login;
            }
            if pegs.fetch_add(1, Ordering::SeqCst) == 0 {
                return vec![];
            }
            vec![json!({"id": id_of(f), "method": "peg", "result": {"order_id": "second"}}).to_string()]
        });
        let mut c = SideSwapClient::new(ws.clone(), "k");

        assert!(matches!(block_on(c.call(&Request::peg(true, "lq1"))), Err(Error::Network(_))));

        assert_eq!((count(&ws, "login_client"), count(&ws, "peg")), (1, 1));
        assert!(!c.is_connected());
    }

    // Only a signed swap and a new peg order act twice when sent twice.
    // Every other request reads, or sets the same state again, so a new
    // connection may send it once more.
    #[test]
    fn only_requests_that_act_twice_are_never_resent() {
        use crate::sideswap::protocol::{AssetPair, AssetType, TradeDir};

        let never = [Request::taker_sign(7, "pset"), Request::peg(true, "lq1"), Request::peg(false, "bc1")];
        for request in &never {
            assert!(!request.is_resendable(), "{request:?}");
        }
        let start = StartQuotes {
            asset_pair: AssetPair { base: "B".into(), quote: "Q".into() },
            asset_type: AssetType::Base,
            amount: 1,
            trade_dir: TradeDir::Sell,
            utxos: vec![],
            receive_address: "lq1".into(),
            change_address: "lq1".into(),
        };
        let again = [
            Request::login("k"),
            Request::server_status(),
            Request::peg_status(true, "o"),
            Request::peg_return_address("o", "lq1"),
            Request::subscribe_value(PEG_IN_WALLET_BALANCE),
            Request::unsubscribe_value(PEG_IN_WALLET_BALANCE),
            Request::assets(true, false),
            Request::list_markets(),
            Request::start_quotes(&start),
            Request::stop_quotes(),
            Request::get_quote(7),
            Request::chart_sub("B", "Q"),
            Request::chart_unsub("B", "Q"),
        ];
        for request in &again {
            assert!(request.is_resendable(), "{request:?}");
        }
    }

    #[test]
    fn dispose_fails_fast() {
        let ws = MockWs::new(|f| login_ok(f).unwrap_or_default());
        let mut c = SideSwapClient::new(ws, "k");
        block_on(c.dispose());
        assert_eq!(block_on(c.call(&Request::server_status())), Err(Error::Protocol(CLOSED_MESSAGE.into())));
    }

    #[test]
    fn next_event_reads_pushes() {
        let ws = MockWs::new(|f| login_ok(f).unwrap_or_default()).with_preload(vec![json!({
            "method": "subscribed_value", "params": {"value": {"PegOutWalletBalance": {"available": 9}}}})
        .to_string()]);
        let mut c = SideSwapClient::new(ws, "k");
        // Login frame is answered after the preloaded push, which is buffered.
        assert_eq!(block_on(c.next_event()).unwrap(), Notification::PegOutWalletBalance(9));
    }

    #[test]
    fn market_helpers_extract_sub_results() {
        let ws = MockWs::new(|f| {
            login_ok(f).unwrap_or_else(|| {
                let v: Value = serde_json::from_str(f).unwrap();
                let id = v["id"].clone();
                let p = &v["params"];
                let result = if p.get("get_quote").is_some() {
                    json!({"get_quote": {"pset": "cHNldA==", "ttl": 30000}})
                } else if p.get("taker_sign").is_some() {
                    json!({"taker_sign": {"txid": "deadbeef"}})
                } else if p.get("list_markets").is_some() {
                    json!({"list_markets": {"markets": [{"asset_pair": {"base": "B", "quote": "Q"},
                        "fee_asset": "Quote", "type": "Stablecoin"}]}})
                } else {
                    json!({"assets": [{"asset_id": "A", "name": "Tether", "precision": 8, "ticker": "USDt",
                        "icon_url": null, "extra": 1}]})
                };
                vec![json!({"id": id, "method": v["method"], "result": result}).to_string()]
            })
        });
        let mut c = SideSwapClient::new(ws, "k");
        assert_eq!(block_on(c.get_quote_pset(7)).unwrap(), "cHNldA==");
        assert_eq!(block_on(c.taker_sign(7, "signed")).unwrap(), "deadbeef");
        let m = block_on(c.list_markets()).unwrap();
        assert_eq!((m[0].base_asset_id(), m[0].market_type.as_str()), ("B", "Stablecoin"));
        let a = block_on(c.assets(true, false)).unwrap();
        assert_eq!(a[0].ticker, "USDt");
    }

    /// What a connection of [`ScriptedWs`] does when nothing is left to read.
    #[derive(Clone, Copy)]
    enum Quiet {
        /// The platform's receive timeout fires, as after a silent drop.
        TimesOut,
        /// Nothing arrives yet: the read stays pending.
        Waits,
    }

    /// Frames a connection, by its number, answers to a sent frame.
    type Respond = Arc<dyn Fn(usize, &str) -> Vec<String> + Send + Sync>;

    /// Connector whose connections answer through `respond(connection,
    /// frame)`, numbered from 0, and behave as `quiet(connection)` once
    /// nothing is left to read.
    #[derive(Clone)]
    struct ScriptedWs {
        respond: Respond,
        quiet: Arc<dyn Fn(usize) -> Quiet + Send + Sync>,
        opened: Arc<AtomicUsize>,
        sent: Arc<std::sync::Mutex<Vec<(usize, String)>>>,
    }

    impl ScriptedWs {
        fn new(
            respond: impl Fn(usize, &str) -> Vec<String> + Send + Sync + 'static,
            quiet: impl Fn(usize) -> Quiet + Send + Sync + 'static,
        ) -> Self {
            Self { respond: Arc::new(respond), quiet: Arc::new(quiet), opened: Arc::default(), sent: Arc::default() }
        }

        fn opened(&self) -> usize {
            self.opened.load(Ordering::SeqCst)
        }

        /// The methods sent on `connection`, in order.
        fn sent_on(&self, connection: usize) -> Vec<String> {
            let sent = self.sent.lock().unwrap();
            sent.iter().filter(|(c, _)| *c == connection).map(|(_, f)| method_of(f)).collect()
        }
    }

    struct ScriptedConnection {
        index: usize,
        ws: ScriptedWs,
        inbox: VecDeque<String>,
    }

    impl WsConnector for ScriptedWs {
        type Connection = ScriptedConnection;

        fn connect(&self, _url: &str) -> impl Future<Output = Result<Self::Connection>> + MaybeSend {
            let index = self.opened.fetch_add(1, Ordering::SeqCst);
            futures::future::ready(Ok(ScriptedConnection { index, ws: self.clone(), inbox: VecDeque::new() }))
        }
    }

    impl WsConnection for ScriptedConnection {
        fn send_text(&mut self, text: String) -> impl Future<Output = Result<()>> + MaybeSend {
            self.inbox.extend((self.ws.respond)(self.index, &text));
            self.ws.sent.lock().unwrap().push((self.index, text));
            futures::future::ready(Ok(()))
        }

        fn recv(&mut self) -> impl Future<Output = Result<WsMessage>> + MaybeSend {
            use futures::future::Either;
            match self.inbox.pop_front() {
                Some(text) => Either::Left(futures::future::ready(Ok(WsMessage::Text(text)))),
                None => match (self.ws.quiet)(self.index) {
                    Quiet::TimesOut => {
                        Either::Left(futures::future::ready(Err(Error::Timeout("ws recv: no frame".into()))))
                    }
                    Quiet::Waits => Either::Right(futures::future::pending()),
                },
            }
        }

        fn close(&mut self) -> impl Future<Output = Result<()>> + MaybeSend {
            futures::future::ready(Ok(()))
        }
    }

    fn status_ok(frame: &str) -> Vec<String> {
        vec![json!({"id": id_of(frame), "method": "server_status", "result": {"ok": true}}).to_string()]
    }

    // The network dropped the first connection without a word, as when the
    // phone changes networks: the request gets no answer and the receive
    // times out. That connection is dead, so the next call opens a new one,
    // and does not wait out the timeout again on the dead one.
    #[test]
    fn a_request_that_times_out_drops_the_connection_and_the_next_call_reconnects() {
        let ws = ScriptedWs::new(
            |connection, f| match login_ok(f) {
                Some(login) => login,
                None if connection == 0 => vec![],
                None => status_ok(f),
            },
            |_| Quiet::TimesOut,
        );
        let mut c = SideSwapClient::new(ws.clone(), "k");

        assert!(matches!(block_on(c.call(&Request::server_status())), Err(Error::Timeout(_))));
        assert!(!c.is_connected());

        assert_eq!(block_on(c.call(&Request::server_status())), Ok(json!({"ok": true})));
        assert_eq!(ws.opened(), 2);
        assert_eq!(ws.sent_on(1), ["login_client", "server_status"]);
    }

    // A login cut short, its future dropped before the answer came (the
    // event driver yields the session to a command that way), leaves a
    // connection without a login. The next call logs in again on a new
    // connection, never sends a request on that one.
    #[test]
    fn a_login_cut_short_is_done_again_before_the_next_request() {
        let ws = ScriptedWs::new(
            |connection, f| match (connection, login_ok(f)) {
                // The answer to the first login has not come yet.
                (0, Some(_)) => vec![],
                (_, Some(login)) => login,
                (0, None) => {
                    vec![json!({"id": id_of(f), "error": {"code": -1, "message": "login required"}}).to_string()]
                }
                (_, None) => status_ok(f),
            },
            |_| Quiet::Waits,
        );
        let mut c = SideSwapClient::new(ws.clone(), "k");
        assert!(futures::FutureExt::now_or_never(c.connect()).is_none());

        assert_eq!(block_on(c.call(&Request::server_status())), Ok(json!({"ok": true})));
        assert_eq!(ws.sent_on(0), ["login_client"]);
        assert_eq!(ws.sent_on(1), ["login_client", "server_status"]);
    }
}
