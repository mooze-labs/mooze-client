//! The time of the backend, learned from the `Date` header of its answers.
//!
//! The backend gives absolute deadlines: when a session ends, until when a
//! SideShift quote can be paid. Compared with a device clock 15 minutes
//! ahead, every quote of 15 minutes arrives expired and no swap goes
//! through. [`ServerTime`] keeps how far the device clock is from the
//! backend, [`TimedHttp`] measures it and [`ServerClock`] tells the time
//! corrected by it.
//!
//! Only these deadlines use it. What the app measures by itself, such as the
//! window before the coins of an unknown send are free again, stays on the
//! device clock: a correction that arrives in between must not shorten it.
//!
//! Without a `Date` (offline, or a browser that hides the header) the
//! device clock stands as it is. Nothing here ever fails a call.

use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

use crate::ports::{Clock, HttpClient, HttpRequest, HttpResponse};
use crate::sideshift::parse_rfc3339_ms;
use crate::Result;

const MONTHS: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/// How far the device clock is from the backend. Clones share it.
#[derive(Debug, Clone, Default)]
pub struct ServerTime {
    /// Milliseconds to add to the device clock.
    offset_ms: Arc<AtomicI64>,
}

impl ServerTime {
    /// The time of the backend when the device clock reads `device_ms`.
    pub fn at(&self, device_ms: u64) -> u64 {
        device_ms.saturating_add_signed(self.offset())
    }

    /// What the device clock reads at `server_ms`, for a host that compares
    /// a deadline with its own clock.
    pub fn on_device(&self, server_ms: u64) -> u64 {
        server_ms.saturating_add_signed(self.offset().saturating_neg())
    }

    fn offset(&self) -> i64 {
        self.offset_ms.load(Ordering::Relaxed)
    }

    /// Learns from an answer to a request sent at `sent_ms` and received at
    /// `received_ms`, both on the device clock.
    ///
    /// The backend wrote the date somewhere between the two, and without its
    /// milliseconds, so an answer gives a range of offsets. The one in use
    /// stays while it fits the range: a right clock is never touched, and a
    /// deadline on the screen does not move with each answer.
    fn learn(&self, response: &HttpResponse, sent_ms: u64, received_ms: u64) {
        let Some(date) = written_at_ms(response) else { return };
        let (date, sent, received) = (date as i64, sent_ms as i64, received_ms as i64);
        let (lowest, highest) = (date - received, date + 999 - sent);
        let fits = |offset: i64| (lowest..=highest).contains(&offset);
        // An empty range: the device clock went back during the request.
        if lowest > highest || fits(self.offset()) {
            return;
        }
        let offset = if fits(0) { 0 } else { lowest + (highest - lowest) / 2 };
        self.offset_ms.store(offset, Ordering::Relaxed);
    }
}

/// When the backend wrote `response`. `None` without a readable date, or
/// for an answer that a cache kept: its date is from the past.
fn written_at_ms(response: &HttpResponse) -> Option<u64> {
    let header =
        |name: &str| response.headers.iter().find(|(k, _)| k.eq_ignore_ascii_case(name)).map(|(_, v)| v.trim());
    if header("age").is_some_and(|age| age != "0") {
        return None;
    }
    parse_http_date_ms(header("date")?)
}

/// Unix ms of an HTTP date (`Fri, 15 Jan 2027 08:00:00 GMT`).
fn parse_http_date_ms(text: &str) -> Option<u64> {
    let parts: Vec<&str> = text.split(' ').collect();
    let [_weekday, day, month, year, time, "GMT"] = parts[..] else { return None };
    let month = MONTHS.iter().position(|m| *m == month)? + 1;
    parse_rfc3339_ms(&format!("{year}-{month:02}-{day}T{time}Z"))
}

/// A device [`Clock`] corrected to the time of the backend.
#[derive(Debug, Clone)]
pub struct ServerClock<C> {
    device: C,
    time: ServerTime,
}

impl<C: Clock> ServerClock<C> {
    pub fn new(device: C, time: ServerTime) -> Self {
        Self { device, time }
    }
}

impl<C: Clock> Clock for ServerClock<C> {
    fn now_ms(&self) -> u64 {
        self.time.at(self.device.now_ms())
    }
}

/// An [`HttpClient`] that learns the [`ServerTime`] from each answer. For
/// requests to the backend only: no other server sets the time.
#[derive(Debug, Clone)]
pub struct TimedHttp<H, C> {
    http: H,
    device: C,
    time: ServerTime,
}

impl<H: HttpClient, C: Clock> TimedHttp<H, C> {
    pub fn new(http: H, device: C, time: ServerTime) -> Self {
        Self { http, device, time }
    }
}

impl<H: HttpClient, C: Clock> HttpClient for TimedHttp<H, C> {
    async fn send(&self, request: HttpRequest) -> Result<HttpResponse> {
        let sent_ms = self.device.now_ms();
        let response = self.http.send(request).await?;
        self.time.learn(&response, sent_ms, self.device.now_ms());
        Ok(response)
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use serde_json::json;

    use super::*;
    use crate::ports::HttpMethod;
    use crate::testing::{block_on, json_response, FixedClock, MockHttp};
    use crate::Error;

    /// 2027-01-15T08:00:00Z.
    const NOW: u64 = 1_800_000_000_000;
    const NOW_DATE: &str = "Fri, 15 Jan 2027 08:00:00 GMT";
    const HOUR: u64 = 60 * 60_000;
    const URL: &str = "https://api.mooze.app/users/me";

    fn answer(headers: &[(&str, &str)]) -> HttpResponse {
        let mut response = json_response(200, &json!({}));
        response.headers.extend(headers.iter().map(|(k, v)| ((*k).to_owned(), (*v).to_owned())));
        response
    }

    /// What `time` tells after one answer dated [`NOW`].
    fn learn(time: &ServerTime, sent_ms: u64, received_ms: u64) {
        time.learn(&answer(&[("date", NOW_DATE)]), sent_ms, received_ms);
    }

    #[test]
    fn a_right_clock_is_left_alone() {
        let time = ServerTime::default();
        // The date has no milliseconds: the backend wrote it at NOW + 700.
        learn(&time, NOW + 600, NOW + 800);
        assert_eq!(time.at(NOW + 800), NOW + 800);
        // A slow answer proves less, not more.
        learn(&time, NOW - 20_000, NOW + 5_000);
        assert_eq!(time.at(NOW), NOW);
    }

    #[test]
    fn a_wrong_clock_is_corrected_both_ways() {
        for device in [NOW + HOUR, NOW - HOUR] {
            let time = ServerTime::default();
            learn(&time, device, device + 200);
            let error = time.at(device + 200).abs_diff(NOW + 200);
            assert!(error <= 600, "off by {error} ms");
            assert_eq!(time.on_device(time.at(device)), device);
        }
    }

    #[test]
    fn the_correction_does_not_move_with_each_answer() {
        let time = ServerTime::default();
        learn(&time, NOW + HOUR, NOW + HOUR + 200);
        let first = time.at(NOW);
        learn(&time, NOW + HOUR + 100, NOW + HOUR + 900);
        assert_eq!(time.at(NOW), first);
    }

    #[test]
    fn a_clock_the_user_sets_right_is_trusted_again() {
        let time = ServerTime::default();
        learn(&time, NOW + HOUR, NOW + HOUR + 200);
        learn(&time, NOW, NOW + 200);
        assert_eq!(time.at(NOW), NOW);
    }

    #[test]
    fn an_answer_without_a_usable_date_changes_nothing() {
        let device = NOW + HOUR;
        let unusable: [&[(&str, &str)]; 6] = [
            &[],
            &[("date", "")],
            &[("date", "2027-01-15T08:00:00Z")],
            &[("date", "Fri, 32 Jan 2027 08:00:00 GMT")],
            &[("date", "Fri, 15 Jan 2027 08:00:00 -0300")],
            // Kept by a cache for an hour.
            &[("date", NOW_DATE), ("age", "3600")],
        ];
        for headers in unusable {
            let time = ServerTime::default();
            time.learn(&answer(headers), device, device + 200);
            assert_eq!(time.at(device), device, "{headers:?}");
        }
        // The device clock went back while the request ran.
        let time = ServerTime::default();
        learn(&time, device, device - HOUR);
        assert_eq!(time.at(device), device);
    }

    #[test]
    fn reads_the_date_whatever_the_case_of_its_name() {
        let time = ServerTime::default();
        time.learn(&answer(&[("Date", NOW_DATE), ("Age", "0")]), NOW + HOUR, NOW + HOUR);
        assert!(time.at(NOW + HOUR).abs_diff(NOW) <= 600);
    }

    #[test]
    fn the_clock_follows_the_answers_of_the_client() {
        let (http, device, time) = (MockHttp::new(), Arc::new(FixedClock::new(NOW + HOUR)), ServerTime::default());
        let client = TimedHttp::new(http.clone(), device.clone(), time.clone());
        let clock = ServerClock::new(device.clone(), time);
        assert_eq!(clock.now_ms(), NOW + HOUR, "no answer yet: the device clock");

        // An error of the backend has a date too.
        http.once_response(HttpMethod::Get, URL, 503, &[("date", NOW_DATE)], json!({}));
        assert_eq!(block_on(client.send(HttpRequest::get(URL))).unwrap().status, 503);
        assert!(clock.now_ms().abs_diff(NOW) <= 600);
        device.advance(60_000);
        assert!(clock.now_ms().abs_diff(NOW + 60_000) <= 600);

        let corrected = clock.now_ms();
        http.on_error(HttpMethod::Get, URL, Error::Network("offline".into()));
        assert!(block_on(client.send(HttpRequest::get(URL))).is_err());
        assert_eq!(clock.now_ms(), corrected, "a failed request keeps what is known");
    }
}
