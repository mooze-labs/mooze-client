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
    NewQuoteRequest, NewShiftRequest, SideshiftCoin, SideshiftPair, SideshiftPermissions, SideshiftQuote,
    SideshiftShift,
};
use super::networks::StableAsset;

/// Timeout of every `/sideshift/*` call.
pub const SIDESHIFT_REQUEST_TIMEOUT_MS: u64 = DEFAULT_REQUEST_TIMEOUT_MS;

/// Most ids one status call accepts.
pub const MAX_STATUS_IDS: usize = 50;

/// Longest error text kept from a reply.
const MAX_ERROR_TEXT: usize = 512;

const SHIFTS_PATH: &str = "/sideshift/shifts";

/// Longest `code` and `limit` accepted from a reply.
const MAX_CODE_LEN: usize = 64;
const MAX_LIMIT_LEN: usize = 30;

/// The `code` of an error reply (`SideshiftError::code` in mooze-engine).
/// The client decides on it alone; the text beside it may change.
mod codes {
    pub const PAIR_NOT_ALLOWED: &str = "pair_not_allowed";
    pub const INVALID_ADDRESS: &str = "invalid_address";
    pub const BELOW_MIN: &str = "below_min";
    pub const ABOVE_MAX: &str = "above_max";
    pub const FORBIDDEN: &str = "forbidden";
    pub const REGION_BLOCKED: &str = "region_blocked";
    pub const NOT_FOUND: &str = "not_found";
    pub const QUOTE_NOT_FOUND: &str = "quote_not_found";
    pub const QUOTE_USED: &str = "quote_used";
    pub const PROVIDER_REFUSED: &str = "provider_refused";
    pub const TOO_MANY_OPEN: &str = "too_many_open_orders";
    pub const CREATION_IN_PROGRESS: &str = "creation_in_progress";
    pub const RATE_LIMITED: &str = "rate_limited";
    pub const OUTCOME_UNKNOWN: &str = "outcome_unknown";
    pub const PAIR_UNAVAILABLE: &str = "pair_unavailable";
    pub const QUOTES_UNAVAILABLE: &str = "quotes_unavailable";
    pub const PROVIDER_UNAVAILABLE: &str = "provider_unavailable";
    /// SideShift refuses for a time. The backend keeps the reason to its
    /// own log, so the app has none to show.
    pub const PROVIDER_UNAVAILABLE_02: &str = "provider_unavailable_02";
    pub const NOT_CONFIGURED: &str = "not_configured";

    /// The server errors that say no shift was created. Any other one,
    /// `internal` included, may hide a shift.
    pub const NOTHING_CREATED: [&str; 5] =
        [PAIR_UNAVAILABLE, QUOTES_UNAVAILABLE, PROVIDER_UNAVAILABLE, PROVIDER_UNAVAILABLE_02, NOT_CONFIGURED];
}

/// Error texts of a backend that sends no `code` yet. Read only then; the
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
    /// on your own. Errors that prove no shift exists stay
    /// [`Error::SideshiftRefused`] or, without a code, [`Error::Http`].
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
        let error = refusal(&response);
        if create_outcome_unknown(&error) {
            return Err(shift_outcome_unknown(error.to_string()));
        }
        Err(error)
    }

    /// Shifts of the session user, as the backend saw them last: a paid one
    /// can stay `waiting` here ([`super::live`] reads the live status).
    /// Unknown ids are absent from the result, and so is a shift that does
    /// not decode: it hides none of the others. At most [`MAX_STATUS_IDS`]
    /// ids; none sends nothing.
    pub async fn shifts(&self, ids: &[String]) -> Result<Vec<SideshiftShift>> {
        if ids.is_empty() {
            return Ok(Vec::new());
        }
        if ids.len() > MAX_STATUS_IDS {
            return Err(Error::invalid(format!("at most {MAX_STATUS_IDS} shift ids per call")));
        }
        let query: Vec<String> = ids.iter().map(|id| format!("ids={}", encode_path_segment(id))).collect();
        let shifts: Vec<Value> = parse_data(self.send_get(&format!("{SHIFTS_PATH}?{}", query.join("&"))).await?)?;
        Ok(shifts.into_iter().filter_map(|shift| serde_json::from_value(shift).ok()).collect())
    }

    /// One shift of the session user. 404 for an unknown or foreign id.
    pub async fn shift(&self, id: &str) -> Result<SideshiftShift> {
        parse_data(self.send_get(&shift_path(id)).await?)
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

fn shift_path(id: &str) -> String {
    format!("{SHIFTS_PATH}/{}", encode_path_segment(id))
}

/// The `data` of a 2xx reply. Other statuses become a [`refusal`].
fn parse_data<D: DeserializeOwned>(response: HttpResponse) -> Result<D> {
    if !response.is_success() {
        return Err(refusal(&response));
    }
    let envelope: Envelope<D> = serde_json::from_slice(&response.body)?;
    envelope.data.ok_or_else(|| Error::protocol("sideshift: reply without data"))
}

/// Why a `/sideshift/*` route refused a call, as the backend says it.
///
/// The reply of a full set of open shifts also lists them, with their ids at
/// SideShift. Those are private and stay out of here, so no log has them.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SideshiftRefusal {
    pub status: u16,
    /// Stable code; an unknown one is read by its status.
    pub code: String,
    /// Text of the backend, for the log only.
    pub message: String,
    /// Minimum or maximum deposit, a plain decimal in the deposit coin.
    pub limit: Option<String>,
    /// Most shifts one user can have without a deposit.
    pub max_open: Option<u64>,
    /// Seconds until the first of those places may open.
    pub retry_after_secs: Option<u64>,
}

impl std::fmt::Display for SideshiftRefusal {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "http {} {}: {}", self.status, self.code, self.message)
    }
}

/// The error of a reply that is not 2xx: [`Error::SideshiftRefused`] when it
/// has a `code`, else [`Error::Http`] with its text.
fn refusal(response: &HttpResponse) -> Error {
    let status = response.status;
    let body = serde_json::from_slice::<Value>(&response.body).ok();
    let message = error_text(body.as_ref(), &response.body);
    let field = |name: &str| body.as_ref().and_then(|b| b.get(name));
    let Some(code) = field("code").and_then(Value::as_str).filter(|c| is_code(c)) else {
        return Error::Http { status, body: message };
    };
    Error::SideshiftRefused(Box::new(SideshiftRefusal {
        status,
        code: code.to_owned(),
        message,
        limit: field("limit").and_then(Value::as_str).filter(|l| is_limit(l)).map(str::to_owned),
        max_open: field("max_open").and_then(Value::as_u64),
        retry_after_secs: field("retry_after_seconds").and_then(Value::as_u64),
    }))
}

/// The `error` string of the JSON envelope, or the body as text (framework
/// rejections are plain text). Bounded. A JSON object without an `error`
/// gives no text: its other fields can be private.
fn error_text(json: Option<&Value>, body: &[u8]) -> String {
    let text = match json {
        Some(Value::Object(envelope)) => {
            envelope.get("error").and_then(Value::as_str).unwrap_or("reply without an error text").to_owned()
        }
        _ => String::from_utf8_lossy(body).into_owned(),
    };
    text.chars().take(MAX_ERROR_TEXT).collect()
}

fn is_code(text: &str) -> bool {
    !text.is_empty() && text.len() <= MAX_CODE_LEN && text.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
}

/// Digits, with at most one dot between them.
fn is_limit(text: &str) -> bool {
    let digits = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
    let (whole, fraction) = text.split_once('.').unwrap_or((text, "0"));
    text.len() <= MAX_LIMIT_LEN && digits(whole) && digits(fraction)
}

/// True when a failed creation may have created a shift: the backend says
/// so, or a server error does not say that nothing was created. A proxy
/// error (502, 504, the 52x of Cloudflare) loses the reply of the backend.
fn create_outcome_unknown(error: &Error) -> bool {
    match error {
        Error::SideshiftRefused(refusal) => {
            let code = refusal.code.as_str();
            code == codes::OUTCOME_UNKNOWN || (refusal.status >= 500 && !codes::NOTHING_CREATED.contains(&code))
        }
        Error::Http { status: 503, body } => body != messages::NOT_CONFIGURED && body != messages::UNAVAILABLE,
        Error::Http { status, .. } => *status >= 500,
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
    /// The amount is below what SideShift takes, with the minimum in the
    /// deposit coin when the backend knows it.
    BelowMinimum {
        limit: Option<String>,
    },
    /// The amount is above what SideShift takes, as [`Self::BelowMinimum`].
    AboveMaximum {
        limit: Option<String>,
    },
    /// Unknown or expired quote: ask for a new one.
    QuoteNotFound,
    /// The quote already made a shift, maybe one the app never heard of:
    /// look at the history before a new quote.
    QuoteUsed,
    /// Another creation of the same user is running (429).
    CreationInProgress,
    /// SideShift has no price for the pair now (503).
    PairUnavailable,
    /// SideShift refuses for some minutes (503). Nothing was created.
    TemporarilyUnavailable,
    /// SideShift refused the request (422), with the code there is.
    ProviderRejected {
        code: String,
    },
    /// Too many shifts without a deposit (429), with how many fit and the
    /// wait for the next place when the backend says them.
    TooManyOpenShifts {
        max_open: Option<u64>,
        retry_after_secs: Option<u64>,
    },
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
        Error::SideshiftRefused(refusal) => classify_refusal(refusal),
        Error::Http { status, body } => classify_http(*status, body),
        _ => SideshiftFailure::Unexpected,
    }
}

/// Reads the `code`. The codes of requests the app never makes (a memo, a
/// variable shift, a cancel) and the ones it does not know go by status.
fn classify_refusal(refusal: &SideshiftRefusal) -> SideshiftFailure {
    match refusal.code.as_str() {
        codes::INVALID_ADDRESS => SideshiftFailure::InvalidAddress,
        codes::PAIR_NOT_ALLOWED => SideshiftFailure::PairNotAllowed,
        codes::BELOW_MIN => SideshiftFailure::BelowMinimum { limit: refusal.limit.clone() },
        codes::ABOVE_MAX => SideshiftFailure::AboveMaximum { limit: refusal.limit.clone() },
        codes::FORBIDDEN => SideshiftFailure::AccountBlocked,
        codes::REGION_BLOCKED => SideshiftFailure::RegionBlocked,
        codes::NOT_FOUND => SideshiftFailure::NotFound,
        codes::QUOTE_NOT_FOUND => SideshiftFailure::QuoteNotFound,
        codes::QUOTE_USED => SideshiftFailure::QuoteUsed,
        codes::PROVIDER_REFUSED => SideshiftFailure::ProviderRejected { code: refusal.code.clone() },
        codes::TOO_MANY_OPEN => SideshiftFailure::TooManyOpenShifts {
            max_open: refusal.max_open,
            retry_after_secs: refusal.retry_after_secs,
        },
        codes::CREATION_IN_PROGRESS => SideshiftFailure::CreationInProgress,
        codes::RATE_LIMITED => SideshiftFailure::RateLimited,
        codes::OUTCOME_UNKNOWN => SideshiftFailure::OutcomeUnknown,
        codes::PAIR_UNAVAILABLE => SideshiftFailure::PairUnavailable,
        codes::PROVIDER_UNAVAILABLE_02 => SideshiftFailure::TemporarilyUnavailable,
        codes::QUOTES_UNAVAILABLE | codes::PROVIDER_UNAVAILABLE => SideshiftFailure::Unavailable,
        codes::NOT_CONFIGURED => SideshiftFailure::NotConfigured,
        _ => classify_status(refusal.status),
    }
}

/// Reads the text of a reply without a `code`.
fn classify_http(status: u16, text: &str) -> SideshiftFailure {
    match status {
        400 if text.ends_with(messages::INVALID_ADDRESS) => SideshiftFailure::InvalidAddress,
        400 if text.ends_with(messages::PAIR_NOT_ALLOWED) => SideshiftFailure::PairNotAllowed,
        403 if text == messages::REGION_BLOCKED => SideshiftFailure::RegionBlocked,
        422 => match provider_code(text) {
            Some(code) => SideshiftFailure::ProviderRejected { code },
            // A body the backend could not decode: plain text.
            None => SideshiftFailure::InvalidInput,
        },
        429 if text.starts_with(messages::TOO_MANY_OPEN_PREFIX) => {
            SideshiftFailure::TooManyOpenShifts { max_open: None, retry_after_secs: None }
        }
        503 if text == messages::NOT_CONFIGURED => SideshiftFailure::NotConfigured,
        503 if text == messages::OUTCOME_UNKNOWN => SideshiftFailure::OutcomeUnknown,
        _ => classify_status(status),
    }
}

fn classify_status(status: u16) -> SideshiftFailure {
    match status {
        400 | 422 => SideshiftFailure::InvalidInput,
        401 => SideshiftFailure::Session,
        403 => SideshiftFailure::AccountBlocked,
        404 => SideshiftFailure::NotFound,
        429 => SideshiftFailure::RateLimited,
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

    /// An error reply whose text says nothing the client could decide on.
    fn coded(code: &str) -> Value {
        json!({"data": null, "error": "some text", "code": code})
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
            "https://api.test/sideshift/pair/usdt-liquid/usdc-polygon?amount=100.5",
            200,
            ok(json!({"min": "20", "max": "30000", "rate": "0.981", "depositCoin": "USDT", "settleCoin": "USDC",
                      "depositNetwork": "liquid", "settleNetwork": "polygon"})),
        );
        http.on_json(HttpMethod::Get, "https://api.test/sideshift/coins", 200, ok(json!([{"coin": "USDT"}])));
        let c = client(&http);
        assert!(block_on(c.permissions()).unwrap().create_shift);
        let polygon = StableAsset::usdc(StableNetwork::Polygon);
        let pair = block_on(c.asset_pair(USDT_LIQUID, polygon, Some("100.5"))).unwrap();
        assert_eq!(pair.settle_coin, "USDC");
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
        let _ = block_on(c.shift(ID));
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
            (524, json!("a timeout occurred")),
            (503, coded("outcome_unknown")),
            (500, coded("internal")),
            (503, coded("a_code_of_next_year")),
            // A code the client cannot read says nothing.
            (503, json!({"data": null, "error": "x", "code": 7})),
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
                SideshiftFailure::TooManyOpenShifts { max_open: None, retry_after_secs: None },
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

    /// Every code of the backend contract, on the creation of a shift.
    #[test]
    fn a_create_refused_with_a_code_is_read_by_the_code() {
        use SideshiftFailure as F;
        let cases = [
            (400, "pair_not_allowed", F::PairNotAllowed),
            (400, "invalid_address", F::InvalidAddress),
            (400, "refund_address_required", F::InvalidInput),
            (400, "memo_not_allowed", F::InvalidInput),
            (400, "invalid_input", F::InvalidInput),
            (400, "too_many_ids", F::InvalidInput),
            (400, "variable_not_allowed", F::InvalidInput),
            (400, "refund_address_locked", F::InvalidInput),
            (400, "cancel_not_allowed", F::InvalidInput),
            (400, "below_min", F::BelowMinimum { limit: None }),
            (400, "above_max", F::AboveMaximum { limit: None }),
            (403, "forbidden", F::AccountBlocked),
            (403, "region_blocked", F::RegionBlocked),
            (404, "not_found", F::NotFound),
            (404, "quote_not_found", F::QuoteNotFound),
            (409, "quote_used", F::QuoteUsed),
            (422, "provider_refused", F::ProviderRejected { code: "provider_refused".into() }),
            (429, "too_many_open_orders", F::TooManyOpenShifts { max_open: None, retry_after_secs: None }),
            (429, "creation_in_progress", F::CreationInProgress),
            (429, "rate_limited", F::RateLimited),
            (500, "internal", F::OutcomeUnknown),
            (503, "outcome_unknown", F::OutcomeUnknown),
            (503, "pair_unavailable", F::PairUnavailable),
            (503, "quotes_unavailable", F::Unavailable),
            (503, "provider_unavailable", F::Unavailable),
            (503, "provider_unavailable_02", F::TemporarilyUnavailable),
            (503, "not_configured", F::NotConfigured),
            // Codes of a later backend go by their status.
            (400, "new_refusal", F::InvalidInput),
            (403, "new_refusal", F::AccountBlocked),
            (429, "new_refusal", F::RateLimited),
            (409, "new_refusal", F::Unexpected),
        ];
        for (status, code, family) in cases {
            let http = MockHttp::new();
            http.on_json(HttpMethod::Post, SHIFTS, status, coded(code));
            let error = block_on(client(&http).create_shift(&send_request())).unwrap_err();
            assert_eq!(classify_failure(&error), family, "{status} {code}");
            assert_eq!(is_unknown(&error), family == F::OutcomeUnknown, "{status} {code}: {error:?}");
            assert_eq!(http.requests().len(), 1, "{code}: never sent again");
        }
    }

    #[test]
    fn a_read_that_fails_inside_the_backend_is_only_unavailable() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Get, "https://api.test/sideshift/coins", 500, coded("internal"));
        let error = block_on(client(&http).coins()).unwrap_err();
        assert_eq!(classify_failure(&error), SideshiftFailure::Unavailable);
    }

    #[test]
    fn the_code_wins_over_the_text() {
        let body = json!({"data": null, "error": messages::REGION_BLOCKED, "code": "forbidden"});
        let http = MockHttp::new();
        http.on_json(HttpMethod::Get, "https://api.test/sideshift/coins", 403, body);
        let error = block_on(client(&http).coins()).unwrap_err();
        assert_eq!(classify_failure(&error), SideshiftFailure::AccountBlocked);
    }

    #[test]
    fn a_limit_is_kept_only_as_a_plain_decimal() {
        let read = |limit: Value| {
            let http = MockHttp::new();
            let body = json!({"data": null, "error": "x", "code": "below_min", "limit": limit});
            http.on_json(HttpMethod::Post, SHIFTS, 400, body);
            classify_failure(&block_on(client(&http).create_shift(&send_request())).unwrap_err())
        };
        for limit in ["24.12105892", "5", "0.00015"] {
            assert_eq!(read(json!(limit)), SideshiftFailure::BelowMinimum { limit: Some(limit.into()) });
        }
        let too_long = "1".repeat(MAX_LIMIT_LEN + 1);
        for limit in [json!("1e3"), json!("-1"), json!("1."), json!(".5"), json!(""), json!(24.1), json!(too_long)] {
            assert_eq!(read(limit.clone()), SideshiftFailure::BelowMinimum { limit: None }, "{limit}");
        }
    }

    #[test]
    fn too_many_open_shifts_keep_the_numbers_and_not_the_private_ids() {
        let http = MockHttp::new();
        let mut body = coded("too_many_open_orders");
        body["max_open"] = json!(5);
        body["retry_after_seconds"] = json!(540);
        body["replaced_provider_id"] = json!("private-1");
        body["open_shifts"] = json!([{"id": ID, "provider_id": "private-2", "type": "fixed"}]);
        http.on_json(HttpMethod::Post, SHIFTS, 429, body.clone());
        let error = block_on(client(&http).create_shift(&send_request())).unwrap_err();
        assert_eq!(
            classify_failure(&error),
            SideshiftFailure::TooManyOpenShifts { max_open: Some(5), retry_after_secs: Some(540) }
        );
        assert!(!format!("{error} {error:?}").contains("private"), "{error:?}");

        // Nor when the reply has no text or no code.
        for missing in ["error", "code"] {
            let mut body = body.clone();
            body.as_object_mut().unwrap().remove(missing);
            let http = MockHttp::new();
            http.on_json(HttpMethod::Post, SHIFTS, 429, body);
            let error = block_on(client(&http).create_shift(&send_request())).unwrap_err();
            assert!(!format!("{error} {error:?}").contains("private"), "without {missing}: {error:?}");
        }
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
        // A shift that does not decode hides none of the others.
        http.once_json(HttpMethod::Get, &url, 200, ok(json!([{"id": "other", "type": "new"}, shift_json()])));
        let list = block_on(c.shifts(&[ID.to_owned(), "other".to_owned()])).unwrap();
        assert_eq!(list.iter().map(|s| s.id.as_str()).collect::<Vec<_>>(), [ID]);

        assert!(block_on(c.shifts(&[])).unwrap().is_empty());
        let too_many: Vec<String> = (0..=MAX_STATUS_IDS).map(|i| i.to_string()).collect();
        assert!(matches!(block_on(c.shifts(&too_many)), Err(Error::InvalidInput(_))));
        assert_eq!(http.requests().len(), 2, "empty and oversized lists send nothing");
    }

    #[test]
    fn ids_are_encoded_into_one_path_segment() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Get, &format!("{SHIFTS}/{ID}"), 200, ok(shift_json()));
        let c = client(&http);
        block_on(c.shift(ID)).unwrap();

        let sent = http.requests().len();
        // Encoded into one segment, then refused: `..%2F` decodes to a dot segment.
        assert!(matches!(block_on(c.shift("../withdraw")), Err(Error::InvalidInput(_))));
        assert!(matches!(block_on(c.shift("a/b")), Err(Error::Http { status: 404, .. })));
        assert_eq!(http.last_request().unwrap().url, format!("{SHIFTS}/a%2Fb"));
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
        assert_eq!(error_text(None, "x".repeat(2_000).as_bytes()).len(), MAX_ERROR_TEXT);
        assert_eq!(BASE, c.base_url());
    }
}
