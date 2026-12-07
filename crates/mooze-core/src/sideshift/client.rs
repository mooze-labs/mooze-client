//! Client of the backend `/sideshift/*` routes.
//!
//! The app never calls sideshift.ai: the SideShift credentials and the
//! affiliate id live on the backend, which signs every provider call.
//!
//! **End-user IP.** SideShift needs the IP of the person behind each call
//! (`x-user-ip`): it blocks restricted countries with it, rate-limits per
//! user with it, and blocks an integrator whose server calls without it.
//! The backend reads that IP from the connection (Cloudflare or the trusted
//! proxy) and forwards it. The app sends no IP header or field of its own:
//! the backend ignores any, and a value the app could set could be forged.
//! What the app must do is call these routes directly from the device,
//! never through a server of ours, so that the connection IP is the user's.
//!
//! Every call carries the session JWT. The request bodies go out without the
//! device `metrics` that [`crate::api::MoozeApi`] adds: the backend refuses
//! unknown fields on these routes.
//!
//! [`SideshiftClient::create_shift`] is never retried: a second request can
//! open a second shift. A reply that may hide a created shift fails with
//! [`Error::SubmissionUnknown`]; the shift then has no deposit address the
//! app knows, so nothing can be funded by mistake.

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::api::{encode_path_segment, join_url, with_backend_user_agent};
use crate::domain::ChainId;
use crate::pix::TokenProvider;
use crate::ports::{HttpClient, HttpMethod, HttpRequest, HttpResponse, DEFAULT_REQUEST_TIMEOUT_MS};
use crate::{Error, Result};

use super::entities::{
    NewQuoteRequest, NewShiftRequest, RefundAddressRequest, SideshiftCoin, SideshiftPair, SideshiftPermissions,
    SideshiftQuote, SideshiftShift,
};
use super::networks::StableAsset;

/// Timeout of every `/sideshift/*` call.
pub const SIDESHIFT_REQUEST_TIMEOUT_MS: u64 = DEFAULT_REQUEST_TIMEOUT_MS;

/// Most ids one status call accepts.
pub const MAX_STATUS_IDS: usize = 50;

/// Longest error text kept from a reply.
const MAX_ERROR_TEXT: usize = 512;

const SHIFTS_PATH: &str = "/sideshift/shifts";

/// Error texts of the backend (`SideshiftError` in mooze-engine). These
/// routes return no error codes yet, so the client reads the text; the
/// tests pin each one.
pub(crate) mod messages {
    pub const NOT_CONFIGURED: &str = "SideShift integration is not configured";
    /// Provider down, refused secret, or an end-user IP the backend could
    /// not resolve. Sent before any shift exists.
    pub const UNAVAILABLE: &str = "SideShift is unavailable";
    pub const OUTCOME_UNKNOWN: &str = "Shift outcome is unknown; do not send funds and try again later";
    pub const REGION_BLOCKED: &str = "SideShift does not allow shifts from this location";
    pub const TOO_MANY_OPEN_PREFIX: &str = "Too many open shifts";
    pub const REJECTED_PREFIX: &str = "Shift rejected by SideShift (";
    pub const INVALID_ADDRESS: &str = "invalid_address";
    pub const PAIR_NOT_ALLOWED: &str = "pair_not_allowed";
}

/// Client of the backend SideShift routes.
#[derive(Debug, Clone)]
pub struct SideshiftClient<H: HttpClient, T: TokenProvider> {
    http: H,
    tokens: T,
    base_url: String,
}

#[derive(Deserialize)]
struct Envelope<D> {
    data: Option<D>,
}

impl<H: HttpClient, T: TokenProvider> SideshiftClient<H, T> {
    /// Client for the backend at `base_url`.
    pub fn new(http: H, tokens: T, base_url: impl Into<String>) -> Self {
        Self { http, tokens, base_url: base_url.into().trim_end_matches('/').to_owned() }
    }

    /// Base URL in use.
    pub fn base_url(&self) -> &str {
        &self.base_url
    }

    /// `GET path` with the session token. A path outside the base URL is
    /// refused before anything is sent.
    pub fn get_request(&self, path: &str, token: &str) -> Result<HttpRequest> {
        let request = HttpRequest::get(join_url(&self.base_url, path)?);
        Ok(authorized(request, token))
    }

    /// `POST path` with a JSON body and the session token.
    pub fn post_request<B: Serialize>(&self, path: &str, body: &B, token: &str) -> Result<HttpRequest> {
        let request = HttpRequest::json(HttpMethod::Post, join_url(&self.base_url, path)?, body)?;
        Ok(authorized(request, token))
    }

    async fn send_get(&self, path: &str) -> Result<HttpResponse> {
        let token = self.tokens.token().await?;
        let request = self.get_request(path, &token)?;
        self.http.send(request).await
    }

    async fn send_post<B: Serialize>(&self, path: &str, body: &B) -> Result<HttpResponse> {
        let token = self.tokens.token().await?;
        let request = self.post_request(path, body, &token)?;
        self.http.send(request).await
    }

    /// Whether SideShift lets the user create shifts from their location.
    /// Ask before showing a cross-chain flow.
    pub async fn permissions(&self) -> Result<SideshiftPermissions> {
        parse_data(self.send_get("/sideshift/permissions").await?)
    }

    /// Coins and networks, cached 5 minutes by the backend.
    pub async fn coins(&self) -> Result<Vec<SideshiftCoin>> {
        parse_data(self.send_get("/sideshift/coins").await?)
    }

    /// Rate and limits of `from` -> `to` (`coin-network` ids). `amount` is a
    /// decimal deposit amount; without it SideShift assumes 500 USD.
    pub async fn pair(&self, from: &str, to: &str, amount: Option<&str>) -> Result<SideshiftPair> {
        parse_data(self.send_get(&pair_path(from, to, amount)).await?)
    }

    /// [`Self::pair`] between two stablecoin assets.
    pub async fn asset_pair(&self, from: StableAsset, to: StableAsset, amount: Option<&str>) -> Result<SideshiftPair> {
        self.pair(&from.pair_id(), &to.pair_id(), amount).await
    }

    /// A fixed-rate quote, valid 15 minutes. Exactly one amount must be set.
    pub async fn request_quote(&self, request: &NewQuoteRequest) -> Result<SideshiftQuote> {
        if request.deposit_amount.is_some() == request.settle_amount.is_some() {
            return Err(Error::invalid("a quote needs exactly one of deposit_amount and settle_amount"));
        }
        parse_data(self.send_post("/sideshift/quotes", request).await?)
    }

    /// Creates a shift and returns its deposit instructions.
    ///
    /// Sent once. A timeout, a reply the client cannot read, or a server
    /// error after which the shift may exist fails with
    /// [`Error::SubmissionUnknown`]: show "do not send funds", never retry
    /// on your own. Errors that prove no shift exists stay [`Error::Http`].
    pub async fn create_shift(&self, request: &NewShiftRequest) -> Result<SideshiftShift> {
        let token = self.tokens.token().await?;
        let http_request = self.post_request(SHIFTS_PATH, request, &token)?;
        let response = match self.http.send(http_request).await {
            Ok(response) => response,
            Err(Error::Timeout(message)) => return Err(shift_outcome_unknown(format!("timeout: {message}"))),
            Err(other) => return Err(other),
        };
        if response.is_success() {
            return parse_data(response).map_err(|e| shift_outcome_unknown(format!("unreadable reply: {e}")));
        }
        let text = error_text(&response.body);
        if create_outcome_unknown(response.status, &text) {
            return Err(shift_outcome_unknown(format!("http {}: {text}", response.status)));
        }
        Err(Error::Http { status: response.status, body: text })
    }

    /// Shifts of the session user, refreshed by the backend when older than
    /// 15 s. Unknown ids are absent from the result. At most
    /// [`MAX_STATUS_IDS`] ids; none sends nothing.
    pub async fn shifts(&self, ids: &[String]) -> Result<Vec<SideshiftShift>> {
        if ids.is_empty() {
            return Ok(Vec::new());
        }
        if ids.len() > MAX_STATUS_IDS {
            return Err(Error::invalid(format!("at most {MAX_STATUS_IDS} shift ids per call")));
        }
        let query: Vec<String> = ids.iter().map(|id| format!("ids={}", encode_path_segment(id))).collect();
        parse_data(self.send_get(&format!("{SHIFTS_PATH}?{}", query.join("&"))).await?)
    }

    /// One shift of the session user. 404 for an unknown or foreign id.
    pub async fn shift(&self, id: &str) -> Result<SideshiftShift> {
        parse_data(self.send_get(&shift_path(id, "")).await?)
    }

    /// Sets where SideShift returns the deposit. The address must be on the
    /// deposit network of the shift.
    pub async fn set_refund_address(&self, id: &str, request: &RefundAddressRequest) -> Result<SideshiftShift> {
        parse_data(self.send_post(&shift_path(id, "/refund-address"), request).await?)
    }

    /// Expires a shift without a deposit. SideShift refuses it in the first
    /// 5 minutes (422).
    pub async fn cancel_shift(&self, id: &str) -> Result<SideshiftShift> {
        parse_data(self.send_post(&shift_path(id, "/cancel"), &serde_json::json!({})).await?)
    }
}

fn authorized(request: HttpRequest, token: &str) -> HttpRequest {
    with_backend_user_agent(
        request.header("Authorization", format!("Bearer {token}")).timeout_ms(SIDESHIFT_REQUEST_TIMEOUT_MS),
    )
}

fn pair_path(from: &str, to: &str, amount: Option<&str>) -> String {
    let mut path = format!("/sideshift/pair/{}/{}", encode_path_segment(from), encode_path_segment(to));
    if let Some(amount) = amount {
        path.push_str("?amount=");
        path.push_str(&encode_path_segment(amount));
    }
    path
}

fn shift_path(id: &str, suffix: &str) -> String {
    format!("{SHIFTS_PATH}/{}{suffix}", encode_path_segment(id))
}

/// The `data` of a 2xx reply. Other statuses become [`Error::Http`] with
/// the backend error text.
fn parse_data<D: DeserializeOwned>(response: HttpResponse) -> Result<D> {
    if !response.is_success() {
        return Err(Error::Http { status: response.status, body: error_text(&response.body) });
    }
    let envelope: Envelope<D> = serde_json::from_slice(&response.body)?;
    envelope.data.ok_or_else(|| Error::protocol("sideshift: reply without data"))
}

/// The `error` string of the JSON envelope, or the body as text (framework
/// rejections are plain text). Bounded.
fn error_text(body: &[u8]) -> String {
    let text = serde_json::from_slice::<Value>(body)
        .ok()
        .and_then(|v| v.get("error").and_then(Value::as_str).map(str::to_owned))
        .unwrap_or_else(|| String::from_utf8_lossy(body).into_owned());
    text.chars().take(MAX_ERROR_TEXT).collect()
}

/// True when a failed creation may have created a shift. 500 can come after
/// the provider call; 502 and 504 lose the backend reply; a 503 is safe only
/// with the two texts sent before any provider call.
fn create_outcome_unknown(status: u16, text: &str) -> bool {
    match status {
        500 | 502 | 504 => true,
        503 => text != messages::NOT_CONFIGURED && text != messages::UNAVAILABLE,
        _ => false,
    }
}

fn shift_outcome_unknown(message: String) -> Error {
    Error::SubmissionUnknown { chain: ChainId::Liquid, message: format!("sideshift shift: {message}") }
}

/// Error family of a `/sideshift/*` failure. Codes only: the hosts own the
/// copy.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum SideshiftFailure {
    /// An address is not valid on its network (400 `invalid_address`).
    InvalidAddress,
    /// The backend does not offer this pair (400 `pair_not_allowed`).
    PairNotAllowed,
    /// Any other refused input.
    InvalidInput,
    /// The account may not use the feature (403).
    AccountBlocked,
    /// SideShift refuses the user's location (403).
    RegionBlocked,
    /// Unknown or foreign shift (404).
    NotFound,
    /// SideShift refused the request (422), with its code.
    ProviderRejected {
        code: String,
    },
    /// Too many shifts without a deposit (429).
    TooManyOpenShifts,
    /// Rate limited by the backend or SideShift (429).
    RateLimited,
    /// The backend has no SideShift configuration (503).
    NotConfigured,
    /// SideShift or the backend is unavailable; nothing was created.
    Unavailable,
    /// A shift may have been created: never fund, check later.
    OutcomeUnknown,
    /// The session is missing or was refused.
    Session,
    Network,
    Timeout,
    Unexpected,
}

/// Classifies an error of [`SideshiftClient`].
pub fn classify_failure(error: &Error) -> SideshiftFailure {
    match error {
        Error::SubmissionUnknown { .. } => SideshiftFailure::OutcomeUnknown,
        Error::Session(_) | Error::Credential(_) => SideshiftFailure::Session,
        Error::Network(_) => SideshiftFailure::Network,
        Error::Timeout(_) => SideshiftFailure::Timeout,
        Error::InvalidInput(_) => SideshiftFailure::InvalidInput,
        Error::Http { status, body } => classify_http(*status, body),
        _ => SideshiftFailure::Unexpected,
    }
}

fn classify_http(status: u16, text: &str) -> SideshiftFailure {
    match status {
        400 if text.ends_with(messages::INVALID_ADDRESS) => SideshiftFailure::InvalidAddress,
        400 if text.ends_with(messages::PAIR_NOT_ALLOWED) => SideshiftFailure::PairNotAllowed,
        400 => SideshiftFailure::InvalidInput,
        401 => SideshiftFailure::Session,
        403 if text == messages::REGION_BLOCKED => SideshiftFailure::RegionBlocked,
        403 => SideshiftFailure::AccountBlocked,
        404 => SideshiftFailure::NotFound,
        422 => match provider_code(text) {
            Some(code) => SideshiftFailure::ProviderRejected { code },
            // A body the backend could not decode: plain text.
            None => SideshiftFailure::InvalidInput,
        },
        429 if text.starts_with(messages::TOO_MANY_OPEN_PREFIX) => SideshiftFailure::TooManyOpenShifts,
        429 => SideshiftFailure::RateLimited,
        503 if text == messages::NOT_CONFIGURED => SideshiftFailure::NotConfigured,
        503 if text == messages::OUTCOME_UNKNOWN => SideshiftFailure::OutcomeUnknown,
        500..=599 => SideshiftFailure::Unavailable,
        _ => SideshiftFailure::Unexpected,
    }
}

/// `CODE` of "Shift rejected by SideShift (CODE): message".
fn provider_code(text: &str) -> Option<String> {
    let rest = text.strip_prefix(messages::REJECTED_PREFIX)?;
    let code = &rest[..rest.find(')')?];
    let valid = !code.is_empty() && code.len() <= 64 && code.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_');
    valid.then(|| code.to_owned())
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use super::*;
    use crate::pix::client::tests::StaticToken;
    use crate::sideshift::entities::tests::shift_json;
    use crate::sideshift::entities::{QuoteAmount, ShiftStatus};
    use crate::sideshift::networks::{StableNetwork, USDT_LIQUID};
    use crate::testing::{block_on, MockHttp};
    use serde_json::json;

    const BASE: &str = "https://api.test";
    const SHIFTS: &str = "https://api.test/sideshift/shifts";
    const ID: &str = "6f1c3a4e-1b2c-4d5e-8f90-123456789abc";

    fn client(http: &MockHttp) -> SideshiftClient<MockHttp, StaticToken> {
        SideshiftClient::new(http.clone(), StaticToken("jwt-1"), "https://api.test/")
    }

    fn ok(data: Value) -> Value {
        json!({"data": data, "error": null})
    }

    fn err(text: &str) -> Value {
        json!({"data": null, "error": text})
    }

    fn send_request() -> NewShiftRequest {
        NewShiftRequest::fixed("q-1", "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", Some("lq1-refund".into()))
    }

    #[test]
    fn reads_unwrap_the_envelope_and_carry_the_session() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Get, "https://api.test/sideshift/permissions", 200, ok(json!({"create_shift": true})));
        http.on_json(
            HttpMethod::Get,
            "https://api.test/sideshift/pair/usdt-liquid/usdt0-polygon?amount=100.5",
            200,
            ok(json!({"min": "20", "max": "30000", "rate": "0.981", "depositCoin": "USDT", "settleCoin": "USDT0",
                      "depositNetwork": "liquid", "settleNetwork": "polygon"})),
        );
        http.on_json(HttpMethod::Get, "https://api.test/sideshift/coins", 200, ok(json!([{"coin": "USDT"}])));
        let c = client(&http);
        assert!(block_on(c.permissions()).unwrap().create_shift);
        let polygon = StableAsset::usdt(StableNetwork::Polygon);
        let pair = block_on(c.asset_pair(USDT_LIQUID, polygon, Some("100.5"))).unwrap();
        assert_eq!(pair.settle_coin, "USDT0");
        assert_eq!(block_on(c.coins()).unwrap()[0].coin, "USDT");
        for request in http.requests() {
            assert_eq!(request.headers["Authorization"], "Bearer jwt-1");
            assert_eq!(request.headers[crate::api::USER_AGENT_HEADER], crate::api::BACKEND_USER_AGENT);
            assert_eq!(request.timeout_ms, Some(SIDESHIFT_REQUEST_TIMEOUT_MS));
        }
    }

    #[test]
    fn no_request_carries_an_ip_or_the_device_metrics() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Post, "https://api.test/sideshift/quotes", 200, ok(json!({})));
        http.on_json(HttpMethod::Post, SHIFTS, 200, ok(shift_json()));
        let c = client(&http);
        let tron = StableAsset::usdt(StableNetwork::Tron);
        let quote = NewQuoteRequest::between(USDT_LIQUID, tron, QuoteAmount::Deposit("50".into()));
        let _ = block_on(c.request_quote(&quote));
        block_on(c.create_shift(&send_request())).unwrap();
        let _ = block_on(c.cancel_shift(ID));
        let _ = block_on(c.permissions());
        assert_eq!(http.requests().len(), 4);
        for request in http.requests() {
            for name in request.headers.keys() {
                let name = name.to_ascii_lowercase();
                assert!(!name.contains("ip") && !name.contains("forwarded"), "{name}");
            }
            if let Some(body) = &request.body {
                let body: Value = serde_json::from_slice(body).unwrap();
                assert!(body.get("metrics").is_none(), "{body}");
                assert!(body.get("user_ip").is_none(), "{body}");
            }
        }
    }

    #[test]
    fn create_shift_returns_the_backend_record() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Post, SHIFTS, 200, ok(shift_json()));
        let shift = block_on(client(&http).create_shift(&send_request())).unwrap();
        assert_eq!(shift.id, ID);
        assert_eq!(shift.status, ShiftStatus::Waiting);
        let body: Value = serde_json::from_slice(http.last_request().unwrap().body.as_ref().unwrap()).unwrap();
        assert_eq!(
            body,
            json!({"type": "fixed", "quote_id": "q-1", "settle_address": "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t",
                   "refund_address": "lq1-refund"})
        );
    }

    fn is_unknown(error: &Error) -> bool {
        matches!(error, Error::SubmissionUnknown { message, .. } if message.starts_with("sideshift shift"))
    }

    #[test]
    fn a_create_that_may_have_opened_a_shift_is_unknown_and_sent_once() {
        let cases: Vec<(u16, Value)> = vec![
            (503, err(messages::OUTCOME_UNKNOWN)),
            (500, err("Internal server error")),
            (502, json!("bad gateway")),
            (504, json!("gateway timeout")),
            (503, json!("<html>maintenance</html>")),
        ];
        for (status, body) in cases {
            let http = MockHttp::new();
            http.on_json(HttpMethod::Post, SHIFTS, status, body.clone());
            let error = block_on(client(&http).create_shift(&send_request())).unwrap_err();
            assert!(is_unknown(&error), "{status} {body}: {error:?}");
            assert_eq!(classify_failure(&error), SideshiftFailure::OutcomeUnknown);
            assert_eq!(http.requests().len(), 1, "never sent again");
        }

        let http = MockHttp::new();
        http.on_error(HttpMethod::Post, SHIFTS, Error::Timeout("read".into()));
        assert!(is_unknown(&block_on(client(&http).create_shift(&send_request())).unwrap_err()));

        let http = MockHttp::new();
        http.on_json(HttpMethod::Post, SHIFTS, 200, json!({"data": {"id": ID}}));
        assert!(is_unknown(&block_on(client(&http).create_shift(&send_request())).unwrap_err()), "unreadable reply");
    }

    #[test]
    fn a_create_refused_before_any_shift_stays_a_plain_error() {
        let cases = [
            (400, messages::INVALID_ADDRESS, SideshiftFailure::InvalidAddress),
            (400, messages::PAIR_NOT_ALLOWED, SideshiftFailure::PairNotAllowed),
            (403, messages::REGION_BLOCKED, SideshiftFailure::RegionBlocked),
            (403, "User is not allowed to shift", SideshiftFailure::AccountBlocked),
            (
                429,
                "Too many open shifts; fund or wait for the expiration of an open shift",
                SideshiftFailure::TooManyOpenShifts,
            ),
            (429, "SideShift is rate limited; try again later", SideshiftFailure::RateLimited),
            (503, messages::NOT_CONFIGURED, SideshiftFailure::NotConfigured),
            (503, messages::UNAVAILABLE, SideshiftFailure::Unavailable),
        ];
        for (status, text, family) in cases {
            let http = MockHttp::new();
            let text = if status == 400 { format!("Invalid input: {text}") } else { text.to_owned() };
            http.on_json(HttpMethod::Post, SHIFTS, status, err(&text));
            let error = block_on(client(&http).create_shift(&send_request())).unwrap_err();
            assert!(matches!(&error, Error::Http { status: s, body } if *s == status && *body == text), "{error:?}");
            assert_eq!(classify_failure(&error), family, "{status} {text}");
        }

        let http = MockHttp::new();
        http.on_error(HttpMethod::Post, SHIFTS, Error::Network("refused".into()));
        let error = block_on(client(&http).create_shift(&send_request())).unwrap_err();
        assert_eq!(classify_failure(&error), SideshiftFailure::Network);
    }

    #[test]
    fn provider_refusals_keep_their_code() {
        let text = "Shift rejected by SideShift (QUOTE_ALREADY_ACCEPTED): Quote already accepted";
        assert_eq!(
            classify_failure(&Error::Http { status: 422, body: text.into() }),
            SideshiftFailure::ProviderRejected { code: "QUOTE_ALREADY_ACCEPTED".into() }
        );
        assert_eq!(
            classify_failure(&Error::Http { status: 422, body: "Failed to deserialize the JSON body".into() }),
            SideshiftFailure::InvalidInput
        );
        assert_eq!(provider_code("Shift rejected by SideShift (A B): x"), None);
        assert_eq!(provider_code("Shift rejected by SideShift (OPEN"), None);
    }

    #[test]
    fn status_reads_use_repeated_keys_and_never_exceed_the_limit() {
        let http = MockHttp::new();
        let url = format!("{SHIFTS}?ids={ID}&ids=other");
        http.on_json(HttpMethod::Get, &url, 200, ok(json!([shift_json()])));
        let c = client(&http);
        let list = block_on(c.shifts(&[ID.to_owned(), "other".to_owned()])).unwrap();
        assert_eq!(list.len(), 1);

        assert!(block_on(c.shifts(&[])).unwrap().is_empty());
        let too_many: Vec<String> = (0..=MAX_STATUS_IDS).map(|i| i.to_string()).collect();
        assert!(matches!(block_on(c.shifts(&too_many)), Err(Error::InvalidInput(_))));
        assert_eq!(http.requests().len(), 1, "empty and oversized lists send nothing");
    }

    #[test]
    fn ids_are_encoded_into_one_path_segment() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Get, &format!("{SHIFTS}/{ID}"), 200, ok(shift_json()));
        http.on_json(HttpMethod::Post, &format!("{SHIFTS}/{ID}/refund-address"), 200, ok(shift_json()));
        http.on_json(HttpMethod::Post, &format!("{SHIFTS}/{ID}/cancel"), 200, ok(shift_json()));
        let c = client(&http);
        block_on(c.shift(ID)).unwrap();
        block_on(c.set_refund_address(ID, &RefundAddressRequest { address: "T1".into(), memo: None })).unwrap();
        block_on(c.cancel_shift(ID)).unwrap();
        let last: Value = serde_json::from_slice(http.last_request().unwrap().body.as_ref().unwrap()).unwrap();
        assert_eq!(last, json!({}));

        let sent = http.requests().len();
        // Encoded into one segment, then refused: `..%2F` decodes to a dot segment.
        assert!(matches!(block_on(c.shift("../withdraw")), Err(Error::InvalidInput(_))));
        assert!(matches!(block_on(c.cancel_shift("a/b")), Err(Error::Http { status: 404, .. })));
        assert_eq!(http.last_request().unwrap().url, format!("{SHIFTS}/a%2Fb/cancel"));
        assert_eq!(http.requests().len(), sent + 1, "the dot segment never left");
        assert!(matches!(c.get_request("//evil.example/x", "t"), Err(Error::InvalidInput(_))));
    }

    #[test]
    fn a_quote_needs_exactly_one_amount() {
        let http = MockHttp::new();
        let c = client(&http);
        let tron = StableAsset::usdt(StableNetwork::Tron);
        let mut quote = NewQuoteRequest::between(USDT_LIQUID, tron, QuoteAmount::Deposit("1".into()));
        quote.settle_amount = Some("1".into());
        assert!(matches!(block_on(c.request_quote(&quote)), Err(Error::InvalidInput(_))));
        quote.deposit_amount = None;
        quote.settle_amount = None;
        assert!(matches!(block_on(c.request_quote(&quote)), Err(Error::InvalidInput(_))));
        assert!(http.requests().is_empty());
    }

    #[test]
    fn errors_read_the_envelope_text_or_plain_text() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Get, &format!("{SHIFTS}/{ID}"), 404, err("Shift not found"));
        http.on_raw(HttpMethod::Get, "https://api.test/sideshift/coins", 401, "");
        http.on_json(HttpMethod::Get, "https://api.test/sideshift/permissions", 200, json!({"data": null}));
        let c = client(&http);
        let e = block_on(c.shift(ID)).unwrap_err();
        assert!(matches!(&e, Error::Http { status: 404, body } if body == "Shift not found"));
        assert_eq!(classify_failure(&e), SideshiftFailure::NotFound);
        assert_eq!(classify_failure(&block_on(c.coins()).unwrap_err()), SideshiftFailure::Session);
        assert!(matches!(block_on(c.permissions()), Err(Error::Protocol(_))));
        assert_eq!(error_text("x".repeat(2_000).as_bytes()).len(), MAX_ERROR_TEXT);
        assert_eq!(BASE, c.base_url());
    }
}
