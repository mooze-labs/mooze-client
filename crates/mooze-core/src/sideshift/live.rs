//! The live status of a shift, read from SideShift itself.
//!
//! The backend does not poll SideShift: `GET /sideshift/shifts` answers the
//! last status it saw, and a paid shift can stay `waiting` there. SideShift
//! publishes the status of an order to whoever has its id ([`OrderRef`]), so
//! the device reads it there.
//!
//! This is the only call the app makes to SideShift. It is a public read: no
//! session, no credential, no header about the user. Quotes, creations and
//! everything else go through the backend ([`super::client`]).
//!
//! - Only the progress is taken from the reply: status, amounts, hashes and
//!   the issue. Addresses, above all the one that is paid, stay as the
//!   backend returned them at the creation ([`LiveStatus::onto`]).
//! - The id is in the URL, and a transport error may quote the URL:
//!   [`LiveError`] carries no text.

use std::collections::BTreeMap;

use futures::future::join_all;
use serde_json::Value;

use super::entities::{ShiftStatus, SideshiftShift};
use super::order_ref::OrderRef;
use crate::ports::{HttpClient, HttpRequest};

/// SideShift's public read of one shift, followed by `/<order id>`.
pub const PUBLIC_SHIFTS_URL: &str = "https://sideshift.ai/api/v2/shifts";

/// Timeout of one read. Shorter than a backend call: the backend answers in
/// its place.
pub const LIVE_READ_TIMEOUT_MS: u64 = 10_000;

/// Reads sent at once. A user has at most five open orders.
const MAX_PARALLEL_READS: usize = 5;

/// Longest text taken from a reply.
const MAX_TEXT_LEN: usize = 1024;

/// Why a live read brought nothing.
#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
pub enum LiveError {
    #[error("SideShift asks to wait")]
    RateLimited,
    #[error("SideShift does not know the order")]
    NotFound,
    /// No answer, a refusal, or a reply that cannot be read.
    #[error("no live status from SideShift")]
    Unavailable,
}

/// The progress of a shift, as SideShift reports it now.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LiveStatus {
    pub status: ShiftStatus,
    pub deposit_amount: Option<String>,
    pub settle_amount: Option<String>,
    pub rate: Option<String>,
    /// Text of SideShift. Show it as plain text only.
    pub issue: Option<String>,
    pub deposit_hash: Option<String>,
    pub settle_hash: Option<String>,
    pub deposit_received_at: Option<String>,
    pub updated_at: Option<String>,
}

/// A status SideShift can report. The backend's own states and a status this
/// version does not know are none: the shift keeps the one it has.
fn provider_status(text: &str) -> Option<ShiftStatus> {
    match ShiftStatus::from_api_str(text) {
        ShiftStatus::Creating | ShiftStatus::Rejected | ShiftStatus::Uncertain | ShiftStatus::Unknown => None,
        status => Some(status),
    }
}

impl LiveStatus {
    /// Reads a reply. `None` when it is of another order or has no status
    /// this version knows. A field of another type is left out.
    fn read(reply: &Value, order: &OrderRef) -> Option<Self> {
        let text = |key: &str| {
            let value = reply.get(key)?.as_str().filter(|v| !v.is_empty())?;
            Some(value.chars().take(MAX_TEXT_LEN).collect::<String>())
        };
        if reply.get("id")?.as_str()? != order.expose() {
            return None;
        }
        Some(Self {
            status: provider_status(reply.get("status")?.as_str()?)?,
            deposit_amount: text("depositAmount"),
            settle_amount: text("settleAmount"),
            rate: text("rate"),
            issue: text("issue"),
            deposit_hash: text("depositHash"),
            settle_hash: text("settleHash"),
            deposit_received_at: text("depositReceivedAt"),
            updated_at: text("updatedAt"),
        })
    }

    /// `stored` with this progress, for [`super::store::merge_shift`].
    /// Everything else, the deposit address included, is the stored value.
    pub fn onto(self, stored: &SideshiftShift) -> SideshiftShift {
        SideshiftShift {
            status: self.status,
            deposit_amount: self.deposit_amount,
            settle_amount: self.settle_amount,
            rate: self.rate,
            issue: self.issue,
            deposit_hash: self.deposit_hash,
            settle_hash: self.settle_hash,
            deposit_received_at: self.deposit_received_at,
            updated_at: self.updated_at.unwrap_or_else(|| stored.updated_at.clone()),
            ..stored.clone()
        }
    }
}

/// Reads the live status of orders. Holds no session.
#[derive(Debug, Clone)]
pub struct LiveReader<H> {
    http: H,
}

impl<H: HttpClient> LiveReader<H> {
    /// Reader over the HTTP client of the platform.
    pub fn new(http: H) -> Self {
        Self { http }
    }

    /// The live status of one order.
    pub async fn read(&self, order: &OrderRef) -> Result<LiveStatus, LiveError> {
        let request = HttpRequest::get(format!("{PUBLIC_SHIFTS_URL}/{}", order.expose()))
            .header("Accept", "application/json")
            .timeout_ms(LIVE_READ_TIMEOUT_MS);
        let response = self.http.send(request).await.map_err(|_| LiveError::Unavailable)?;
        match response.status {
            200..=299 => {}
            404 => return Err(LiveError::NotFound),
            429 => return Err(LiveError::RateLimited),
            _ => return Err(LiveError::Unavailable),
        }
        let reply: Value = serde_json::from_slice(&response.body).map_err(|_| LiveError::Unavailable)?;
        LiveStatus::read(&reply, order).ok_or(LiveError::Unavailable)
    }

    /// The live status of each order that answered, by the key given with
    /// it. After a 429 the orders not asked yet are left for later.
    pub async fn read_all(&self, orders: &BTreeMap<String, OrderRef>) -> BTreeMap<String, LiveStatus> {
        self.read_each(orders).await.into_iter().filter_map(|(id, reply)| Some((id, reply.ok()?))).collect()
    }

    /// [`Self::read_all`], with why an order brought nothing. An order not
    /// asked after a 429 is [`LiveError::RateLimited`].
    pub async fn read_each(
        &self,
        orders: &BTreeMap<String, OrderRef>,
    ) -> BTreeMap<String, Result<LiveStatus, LiveError>> {
        let mut read: BTreeMap<String, Result<LiveStatus, LiveError>> =
            orders.keys().map(|id| (id.clone(), Err(LiveError::RateLimited))).collect();
        let orders: Vec<(&String, &OrderRef)> = orders.iter().collect();
        for group in orders.chunks(MAX_PARALLEL_READS) {
            let replies = join_all(group.iter().map(|(_, order)| self.read(order))).await;
            let limited = replies.contains(&Err(LiveError::RateLimited));
            read.extend(group.iter().zip(replies).map(|((id, _), reply)| ((*id).clone(), reply)));
            if limited {
                break;
            }
        }
        read
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
pub(crate) mod tests {
    use serde_json::json;

    use super::*;
    use crate::ports::HttpMethod;
    use crate::sideshift::store::merge_shift;
    use crate::sideshift::store::tests::shift_with;
    use crate::testing::{block_on, MockHttp};
    use crate::Error;

    /// SideShift id of the fixture shift.
    pub(crate) const ORDER: &str = "c3a4e1b2c4d5";

    /// URL of the live read of `order`.
    pub(crate) fn live_url(order: &str) -> String {
        format!("{PUBLIC_SHIFTS_URL}/{order}")
    }

    /// A reply of SideShift: camelCase, no envelope. The addresses are not
    /// the ones of the fixture shift.
    pub(crate) fn live_json(order: &str, status: &str) -> Value {
        json!({
            "id": order, "createdAt": "2026-12-05T02:00:00.000Z", "depositCoin": "USDT", "settleCoin": "USDT",
            "depositNetwork": "liquid", "settleNetwork": "tron", "depositAddress": "lq1-of-someone-else",
            "settleAddress": "T-of-someone-else", "depositMin": "100.5", "depositMax": "100.5",
            "refundAddress": "lq1-refund-of-someone-else", "type": "fixed", "quoteId": "q-1",
            "depositAmount": "100.5", "settleAmount": "96.7", "expiresAt": "2026-12-05T02:15:00.000Z",
            "status": status, "averageShiftSeconds": "44.6", "rate": "0.9622"
        })
    }

    fn order() -> OrderRef {
        OrderRef::new(ORDER).unwrap()
    }

    fn read(reply: Value) -> Option<LiveStatus> {
        LiveStatus::read(&reply, &order())
    }

    #[test]
    fn the_read_is_public_and_says_nothing_about_the_user() {
        let http = MockHttp::new();
        http.on_json(HttpMethod::Get, &live_url(ORDER), 200, live_json(ORDER, "pending"));
        let got = block_on(LiveReader::new(http.clone()).read(&order())).unwrap();
        assert_eq!(got.status, ShiftStatus::Pending);

        let sent = http.last_request().unwrap();
        assert_eq!(sent.url, live_url(ORDER));
        assert_eq!((sent.method, &sent.body), (HttpMethod::Get, &None));
        assert_eq!(sent.headers.keys().collect::<Vec<_>>(), ["Accept"]);
        assert_eq!(sent.timeout_ms, Some(LIVE_READ_TIMEOUT_MS));
    }

    #[test]
    fn a_failure_never_tells_the_order() {
        let http = MockHttp::new();
        let reader = LiveReader::new(http.clone());
        let url = live_url(ORDER);
        let fails = |expected: LiveError| {
            let e = block_on(reader.read(&order())).unwrap_err();
            assert_eq!(e, expected);
            assert!(!format!("{e} {e:?}").contains(ORDER));
        };
        // reqwest quotes the URL in its errors.
        http.on_error(HttpMethod::Get, &url, Error::Network(format!("error sending request for url ({url})")));
        fails(LiveError::Unavailable);
        http.on_json(HttpMethod::Get, &url, 404, json!({"error": {"message": "Order not found", "code": "NOT_FOUND"}}));
        fails(LiveError::NotFound);
        http.on_json(HttpMethod::Get, &url, 429, json!({"error": {"message": "slow down"}}));
        fails(LiveError::RateLimited);
        http.on_json(HttpMethod::Get, &url, 503, json!({}));
        fails(LiveError::Unavailable);
        http.on_raw(HttpMethod::Get, &url, 200, "<html>");
        fails(LiveError::Unavailable);
        // The reply of another order is no answer.
        http.on_json(HttpMethod::Get, &url, 200, live_json("another", "settled"));
        fails(LiveError::Unavailable);
    }

    #[test]
    fn only_a_status_of_sideshift_is_read() {
        for status in [
            "waiting",
            "pending",
            "processing",
            "review",
            "settling",
            "settled",
            "refund",
            "refunding",
            "refunded",
            "expired",
            "multiple",
        ] {
            assert_eq!(read(live_json(ORDER, status)).unwrap().status.as_str(), status);
        }
        // `rejected` is a final state of the backend: it would end the watch.
        for status in ["creating", "rejected", "uncertain", "unknown", "WAITING", "something new", ""] {
            assert_eq!(read(live_json(ORDER, status)), None, "{status}");
        }
        let mut odd = live_json(ORDER, "settled");
        odd["settleHash"] = json!("b".repeat(5_000));
        odd["issue"] = json!({"html": "<b>"});
        odd["settleAmount"] = json!("");
        let got = read(odd).unwrap();
        assert_eq!(got.settle_hash.unwrap().len(), MAX_TEXT_LEN);
        assert_eq!((got.issue, got.settle_amount), (None, None));
    }

    #[test]
    fn only_the_progress_reaches_the_stored_shift() {
        let stored = shift_with(json!({"provider_id": null, "order_url": null}));
        let mut reply = live_json(ORDER, "settled");
        reply["depositAmount"] = json!("999");
        reply["settleAmount"] = json!("96.71");
        reply["depositHash"] = json!("d1");
        reply["settleHash"] = json!("s1");
        reply["depositReceivedAt"] = json!("2026-12-05T02:03:00.000Z");
        reply["updatedAt"] = json!("2026-12-05T02:04:00.000Z");
        let merged = merge_shift(&stored, read(reply).unwrap().onto(&stored)).unwrap();
        let expected = SideshiftShift {
            status: ShiftStatus::Settled,
            settle_amount: Some("96.71".into()),
            deposit_hash: Some("d1".into()),
            settle_hash: Some("s1".into()),
            deposit_received_at: Some("2026-12-05T02:03:00.000Z".into()),
            updated_at: "2026-12-05T02:04:00.000Z".into(),
            ..stored.clone()
        };
        assert_eq!(merged, expected, "addresses and the exact deposit stay");

        // Without them the known values stay, and SideShift releasing the
        // address does not take it from the record.
        let mut reply = live_json(ORDER, "pending");
        reply["depositAddress"] = Value::Null;
        reply.as_object_mut().unwrap().remove("settleAmount");
        let merged = merge_shift(&stored, read(reply).unwrap().onto(&stored)).unwrap();
        assert_eq!(merged, SideshiftShift { status: ShiftStatus::Pending, ..stored });
    }

    #[test]
    fn a_429_leaves_the_orders_not_asked_yet_for_later() {
        let http = MockHttp::new();
        let mut orders = BTreeMap::new();
        for i in 0..12 {
            let id = format!("order-{i:02}");
            http.on_json(HttpMethod::Get, &live_url(&id), 200, live_json(&id, "pending"));
            orders.insert(format!("t{i:02}"), OrderRef::new(&id).unwrap());
        }
        let reader = LiveReader::new(http.clone());
        assert_eq!(block_on(reader.read_all(&orders)).len(), 12);
        assert_eq!(http.requests().len(), 12);

        http.on_json(HttpMethod::Get, &live_url("order-06"), 429, json!({}));
        let read = block_on(reader.read_all(&orders));
        assert_eq!(http.requests().len(), 12 + 2 * MAX_PARALLEL_READS);
        assert_eq!(read.len(), 9);
        assert!(!read.contains_key("t06") && !read.contains_key("t10"));
    }
}
