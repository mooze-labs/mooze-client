//! Client of `GET /transactions/history`.
//!
//! An item of a kind, an asset or a shape this version does not know is
//! left out: it hides none of the others.

use serde_json::Value;

use crate::api::{encode_path_segment, with_backend_user_agent};
use crate::domain::{Asset, DEPIX_ASSET_ID};
use crate::pix::store::DepositRecord;
use crate::pix::TokenProvider;
use crate::ports::{HttpClient, HttpRequest, HttpResponse, DEFAULT_REQUEST_TIMEOUT_MS};
use crate::sideshift::{parse_rfc3339_ms, MAX_STATUS_IDS};

/// Items asked per page: the most the route gives, and the most shifts one
/// status call takes.
pub const HISTORY_PAGE_LIMIT: usize = MAX_STATUS_IDS;

/// Longest id and cursor taken from a reply.
const MAX_ID_LEN: usize = 128;
const MAX_CURSOR_LEN: usize = 1024;

/// Why a page did not come.
#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
pub enum HistoryError {
    /// The pages of the minute or of the day are spent.
    #[error("rate_limited")]
    RateLimited { retry_after_secs: Option<u64> },
    /// The cursor is not good any more: begin again without one.
    #[error("bad_cursor")]
    BadCursor,
    /// The user is banned.
    #[error("banned")]
    Banned,
    /// The backend does not have the route.
    #[error("no_route")]
    NoRoute,
    /// No session, no answer, a server error or an unreadable reply.
    #[error("unavailable")]
    Unavailable,
}

/// One page, newest first.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct HistoryPage {
    /// PIX deposits, without their code: the backend does not give it.
    pub deposits: Vec<DepositRecord>,
    /// Mooze ids of the SideShift transfers.
    pub shift_ids: Vec<String>,
    /// `None` after the last page.
    pub next_cursor: Option<String>,
}

/// An id that can be a key of a store and a value of a query.
fn id_of(item: &Value) -> Option<String> {
    let id = item.get("id")?.as_str()?;
    let known = |b: u8| b.is_ascii_alphanumeric() || b == b'-' || b == b'_';
    (!id.is_empty() && id.len() <= MAX_ID_LEN && id.bytes().all(known)).then(|| id.to_owned())
}

/// The id of a supported asset. The backend writes the id, or a name.
fn asset_id_of(text: &str) -> Option<&'static str> {
    if text.eq_ignore_ascii_case("depix") {
        return Some(DEPIX_ASSET_ID);
    }
    Asset::from_id(text).map(Asset::id)
}

fn deposit_of(item: &Value) -> Option<DepositRecord> {
    let text = |key: &str| item.get(key).and_then(Value::as_str).filter(|v| !v.is_empty());
    Some(DepositRecord {
        deposit_id: id_of(item)?,
        pix_key: String::new(),
        asset_id: asset_id_of(text("asset")?)?.to_owned(),
        amount_in_cents: item.get("amount_in_cents")?.as_u64()?,
        created_at_ms: parse_rfc3339_ms(text("created_at")?)?,
        status: text("status")?.to_owned(),
        asset_amount: item.get("asset_amount").and_then(Value::as_u64),
        blockchain_txid: text("blockchain_txid").map(str::to_owned),
    })
}

/// Reads the `data` of a reply. `None` when it is no page.
fn page_of(reply: &Value) -> Option<HistoryPage> {
    let data = reply.get("data")?;
    let mut page = HistoryPage::default();
    for item in data.get("items")?.as_array()? {
        match item.get("type").and_then(Value::as_str) {
            Some("pix") => page.deposits.extend(deposit_of(item)),
            Some("swap") => page.shift_ids.extend(id_of(item)),
            _ => {}
        }
    }
    page.next_cursor = match data.get("next_cursor") {
        None | Some(Value::Null) => None,
        // An unreadable cursor is no last page.
        Some(cursor) => {
            Some(cursor.as_str().filter(|c| !c.is_empty() && c.len() <= MAX_CURSOR_LEN).map(str::to_owned)?)
        }
    };
    Some(page)
}

/// The error of a reply that is not 2xx. The backend says to decide on the
/// status alone.
fn refusal(response: &HttpResponse) -> HistoryError {
    match response.status {
        400 => HistoryError::BadCursor,
        403 => HistoryError::Banned,
        404 | 405 => HistoryError::NoRoute,
        429 => HistoryError::RateLimited {
            retry_after_secs: response.headers.get("retry-after").and_then(|v| v.trim().parse().ok()),
        },
        _ => HistoryError::Unavailable,
    }
}

/// Client of the history route.
#[derive(Debug, Clone)]
pub struct HistoryClient<H: HttpClient, T: TokenProvider> {
    http: H,
    tokens: T,
    base_url: String,
}

impl<H: HttpClient, T: TokenProvider> HistoryClient<H, T> {
    /// Client for the backend at `base_url`.
    pub fn new(http: H, tokens: T, base_url: impl Into<String>) -> Self {
        Self { http, tokens, base_url: base_url.into().trim_end_matches('/').to_owned() }
    }

    /// The page after `cursor`, or the first one. Spends one page of the
    /// user's quota.
    pub async fn page(&self, cursor: Option<&str>) -> Result<HistoryPage, HistoryError> {
        let token = self.tokens.token().await.map_err(|_| HistoryError::Unavailable)?;
        let mut url = format!("{}/transactions/history?limit={HISTORY_PAGE_LIMIT}", self.base_url);
        if let Some(cursor) = cursor {
            url.push_str("&cursor=");
            url.push_str(&encode_path_segment(cursor));
        }
        let request = with_backend_user_agent(
            HttpRequest::get(url)
                .header("Authorization", format!("Bearer {token}"))
                .timeout_ms(DEFAULT_REQUEST_TIMEOUT_MS),
        );
        let response = self.http.send(request).await.map_err(|_| HistoryError::Unavailable)?;
        if !response.is_success() {
            return Err(refusal(&response));
        }
        let reply: Value = serde_json::from_slice(&response.body).map_err(|_| HistoryError::Unavailable)?;
        page_of(&reply).ok_or(HistoryError::Unavailable)
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
pub(crate) mod tests {
    use serde_json::json;

    use super::*;
    use crate::domain::LBTC_ASSET_ID;
    use crate::pix::client::tests::StaticToken;
    use crate::ports::HttpMethod;
    use crate::testing::{block_on, MockHttp};
    use crate::Error;

    pub(crate) const BASE: &str = "https://test";

    pub(crate) fn page_url(cursor: Option<&str>) -> String {
        let cursor = cursor.map(|c| format!("&cursor={c}")).unwrap_or_default();
        format!("{BASE}/transactions/history?limit=50{cursor}")
    }

    pub(crate) fn pix_item(id: &str, status: &str, created_at: &str) -> Value {
        json!({
            "type": "pix", "id": id, "created_at": created_at, "status": status, "asset": DEPIX_ASSET_ID,
            "amount_in_cents": 10_000, "asset_amount": 9_900_000_000u64, "blockchain_txid": "ab12"
        })
    }

    pub(crate) fn swap_item(id: &str) -> Value {
        json!({
            "type": "swap", "id": id, "provider_id": "c3a4e1b2c4d5", "created_at": "2026-12-05T02:00:00Z",
            "updated_at": "2026-12-05T02:00:00Z", "status": "waiting", "shift_type": "fixed",
            "deposit_coin": "USDT", "deposit_network": "liquid", "settle_coin": "USDT", "settle_network": "tron",
            "deposit_amount": "100.5", "settle_amount": "96.7", "rate": "0.9622", "expires_at": null,
            "deposit_hash": null, "settle_hash": null
        })
    }

    pub(crate) fn page_json(items: Vec<Value>, next_cursor: Option<&str>) -> Value {
        json!({"data": {"items": items, "next_cursor": next_cursor}, "error": null})
    }

    fn client(http: &MockHttp) -> HistoryClient<MockHttp, StaticToken> {
        HistoryClient::new(http.clone(), StaticToken("jwt-1"), format!("{BASE}/"))
    }

    #[test]
    fn a_page_is_asked_with_the_session_and_the_cursor_as_one_value() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Get, &page_url(None), 200, page_json(vec![], Some("MS4+/=")));
        http.on_json(HttpMethod::Get, &page_url(Some("MS4%2B%2F%3D")), 200, page_json(vec![], None));
        let c = client(&http);
        let first = block_on(c.page(None)).unwrap();
        assert_eq!(first.next_cursor.as_deref(), Some("MS4+/="));
        let sent = http.last_request().unwrap();
        assert_eq!(sent.headers.get("Authorization").map(String::as_str), Some("Bearer jwt-1"));
        assert_eq!(sent.timeout_ms, Some(DEFAULT_REQUEST_TIMEOUT_MS));
        assert_eq!(block_on(c.page(first.next_cursor.as_deref())).unwrap(), HistoryPage::default());
    }

    #[test]
    fn items_are_read_and_the_unknown_ones_left_out() {
        let mut named = pix_item("p2", "pending", "2026-12-28T09:30:00.123456Z");
        named["asset"] = json!("depix");
        named["asset_amount"] = Value::Null;
        named["blockchain_txid"] = Value::Null;
        let mut other_asset = pix_item("p3", "finished", "2026-12-28T09:30:00Z");
        other_asset["asset"] = json!("brl");
        let mut negative = pix_item("p4", "finished", "2026-12-28T09:30:00Z");
        negative["amount_in_cents"] = json!(-1);
        let items = vec![
            swap_item("s1"),
            pix_item("p1", "finished", "2026-12-28T09:30:00Z"),
            named,
            other_asset,
            negative,
            pix_item("../p5", "finished", "2026-12-28T09:30:00Z"),
            pix_item("p6", "finished", "yesterday"),
            swap_item("a/b"),
            json!({"type": "withdrawal", "id": "w1"}),
            json!(7),
        ];
        let page = page_of(&page_json(items, None)).unwrap();
        assert_eq!(page.shift_ids, ["s1"]);
        assert_eq!(page.deposits.iter().map(|d| d.deposit_id.as_str()).collect::<Vec<_>>(), ["p1", "p2"]);
        let first = &page.deposits[0];
        assert_eq!(
            (first.asset_id.as_str(), first.amount_in_cents, first.created_at_ms, first.status.as_str()),
            (DEPIX_ASSET_ID, 10_000, 1_798_450_200_000, "finished")
        );
        assert_eq!((first.asset_amount, first.blockchain_txid.as_deref()), (Some(9_900_000_000), Some("ab12")));
        assert_eq!(first.pix_key, "");
        let second = &page.deposits[1];
        assert_eq!((second.asset_id.as_str(), second.created_at_ms), (DEPIX_ASSET_ID, 1_798_450_200_123));
        assert_eq!((second.asset_amount, &second.blockchain_txid), (None, &None));
        assert_eq!(asset_id_of(LBTC_ASSET_ID), Some(LBTC_ASSET_ID));
    }

    #[test]
    fn a_reply_that_is_no_page_is_never_the_last_one() {
        for reply in [
            json!({"data": null, "error": "x"}),
            json!({"data": {"next_cursor": null}}),
            json!({"data": {"items": [], "next_cursor": 7}}),
            json!({"data": {"items": [], "next_cursor": ""}}),
            json!([]),
        ] {
            assert_eq!(page_of(&reply), None, "{reply}");
        }
    }

    #[test]
    fn errors_are_decided_on_the_status() {
        let http = MockHttp::new();
        let c = client(&http);
        for (status, expected) in [
            (400, HistoryError::BadCursor),
            (401, HistoryError::Unavailable),
            (403, HistoryError::Banned),
            (404, HistoryError::NoRoute),
            (405, HistoryError::NoRoute),
            (429, HistoryError::RateLimited { retry_after_secs: None }),
            (500, HistoryError::Unavailable),
            (503, HistoryError::Unavailable),
        ] {
            http.once_json(HttpMethod::Get, &page_url(None), status, json!({"data": null, "error": "x"}));
            assert_eq!(block_on(c.page(None)).unwrap_err(), expected, "{status}");
        }
        http.once_response(HttpMethod::Get, &page_url(None), 429, &[("retry-after", "3700")], json!({}));
        assert_eq!(block_on(c.page(None)).unwrap_err(), HistoryError::RateLimited { retry_after_secs: Some(3700) });
        http.on_raw(HttpMethod::Get, &page_url(None), 200, "<html>");
        assert_eq!(block_on(c.page(None)).unwrap_err(), HistoryError::Unavailable);
        http.on_error(HttpMethod::Get, &page_url(None), Error::Network("x".into()));
        assert_eq!(block_on(c.page(None)).unwrap_err(), HistoryError::Unavailable);
    }
}
