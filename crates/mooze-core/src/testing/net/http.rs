//! Scripted HTTP/1.1 server.
//!
//! Each connection carries one request and closes after the answer
//! (`Connection: close`). Routes decide, per request, to answer, stall, drop
//! the connection or send the body slowly.

use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::net::{Shutdown, TcpStream};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use super::{Gate, Server};

/// How long a connection waits for the request bytes.
const READ_TIMEOUT: Duration = Duration::from_secs(10);
/// Largest request head the server reads.
const MAX_HEAD: usize = 64 * 1024;

/// One request the server read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecordedRequest {
    /// Upper-case method.
    pub method: String,
    /// Path with the query string.
    pub path: String,
    /// Headers, names in lower case.
    pub headers: BTreeMap<String, String>,
    pub body: Vec<u8>,
}

impl RecordedRequest {
    /// Body as UTF-8 text, lossy.
    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }
}

/// A complete answer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FakeResponse {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl FakeResponse {
    /// Answer with a raw body and no content type.
    pub fn new(status: u16, body: impl Into<Vec<u8>>) -> Self {
        Self { status, headers: Vec::new(), body: body.into() }
    }

    /// Plain-text answer.
    pub fn text(status: u16, body: &str) -> Self {
        Self::new(status, body).header("Content-Type", "text/plain")
    }

    /// JSON answer.
    pub fn json(status: u16, body: &serde_json::Value) -> Self {
        Self::new(status, body.to_string()).header("Content-Type", "application/json")
    }

    /// `503 Service Unavailable`, as a proxy in front of a down backend.
    pub fn server_error() -> Self {
        Self::text(503, "Service Unavailable")
    }

    /// `200` with a JSON content type and a truncated JSON body.
    pub fn malformed_json() -> Self {
        Self::new(200, r#"{"status": "pending", "id": "#).header("Content-Type", "application/json")
    }

    /// Adds a header.
    pub fn header(mut self, name: &str, value: &str) -> Self {
        self.headers.push((name.to_owned(), value.to_owned()));
        self
    }
}

/// What the server does with one request.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HttpBehavior {
    /// Sends the whole answer.
    Respond(FakeResponse),
    /// Reads the request and never answers, until the server is dropped or
    /// [`FakeHttpServer::release_stalled`] runs. Then it closes the
    /// connection without answering.
    Stall,
    /// Reads the request and closes the connection without a byte.
    Drop,
    /// Sends the status line and the headers, with the full
    /// `Content-Length`, then the body in `chunk`-byte pieces with `delay`
    /// before each one.
    SlowBody { response: FakeResponse, chunk: usize, delay: Duration },
}

type Handler = Arc<dyn Fn(&RecordedRequest) -> HttpBehavior + Send + Sync>;

struct Route {
    method: String,
    path: String,
    prefix: bool,
    once: bool,
    handler: Handler,
}

#[derive(Default)]
struct State {
    routes: Vec<Route>,
    requests: Vec<RecordedRequest>,
}

impl State {
    /// Handler of the latest matching route. A `once` route is removed.
    fn take_handler(&mut self, req: &RecordedRequest) -> Option<Handler> {
        let path = req.path.split('?').next().unwrap_or_default();
        let i = self.routes.iter().rposition(|r| {
            r.method == req.method && if r.prefix { path.starts_with(&r.path) } else { path == r.path }
        })?;
        if self.routes[i].once {
            Some(self.routes.remove(i).handler)
        } else {
            Some(self.routes[i].handler.clone())
        }
    }
}

/// HTTP server on 127.0.0.1 that answers from registered routes and records
/// every request.
///
/// Later routes win over earlier ones. A request no route matches gets a
/// `404`. The query string is ignored when matching.
pub struct FakeHttpServer {
    state: Arc<Mutex<State>>,
    server: Server,
}

impl std::fmt::Debug for FakeHttpServer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("FakeHttpServer").field("url", &self.url()).finish_non_exhaustive()
    }
}

impl FakeHttpServer {
    /// Starts a server with no routes.
    pub fn start() -> Self {
        let state = Arc::new(Mutex::new(State::default()));
        let shared = state.clone();
        let server = Server::start(Some(READ_TIMEOUT), Arc::new(move |stream, gate| serve(stream, &shared, gate)));
        Self { state, server }
    }

    /// Base URL, `http://127.0.0.1:<port>`.
    pub fn url(&self) -> String {
        format!("http://{}", self.server.addr())
    }

    fn add(&self, method: &str, path: &str, prefix: bool, once: bool, handler: Handler) {
        let route = Route { method: method.to_ascii_uppercase(), path: path.to_owned(), prefix, once, handler };
        self.state.lock().expect("poisoned").routes.push(route);
    }

    /// Every `method path` request gets `behavior`.
    pub fn on(&self, method: &str, path: &str, behavior: HttpBehavior) {
        self.add(method, path, false, false, Arc::new(move |_| behavior.clone()));
    }

    /// The next `method path` request gets `behavior`. Later ones fall back
    /// to the other routes.
    pub fn once(&self, method: &str, path: &str, behavior: HttpBehavior) {
        self.add(method, path, false, true, Arc::new(move |_| behavior.clone()));
    }

    /// Every request whose path starts with `prefix` gets `behavior`.
    pub fn on_prefix(&self, method: &str, prefix: &str, behavior: HttpBehavior) {
        self.add(method, prefix, true, false, Arc::new(move |_| behavior.clone()));
    }

    /// Every request whose path starts with `prefix` gets what `handler`
    /// returns for it.
    pub fn on_with(
        &self,
        method: &str,
        prefix: &str,
        handler: impl Fn(&RecordedRequest) -> HttpBehavior + Send + Sync + 'static,
    ) {
        self.add(method, prefix, true, false, Arc::new(handler));
    }

    /// Every request read so far, in arrival order.
    pub fn requests(&self) -> Vec<RecordedRequest> {
        self.state.lock().expect("poisoned").requests.clone()
    }

    /// Frees every stalled request, now and later.
    pub fn release_stalled(&self) {
        self.server.release_hangs();
    }
}

fn serve(mut stream: TcpStream, state: &Mutex<State>, gate: &Gate) {
    let Some(request) = read_request(&mut stream) else { return };
    let handler = {
        let mut state = state.lock().expect("poisoned");
        state.requests.push(request.clone());
        state.take_handler(&request)
    };
    let behavior = match handler {
        Some(handler) => handler(&request),
        None => {
            HttpBehavior::Respond(FakeResponse::text(404, &format!("no route for {} {}", request.method, request.path)))
        }
    };
    match behavior {
        HttpBehavior::Respond(response) => {
            let _ = write_head(&mut stream, &response).and_then(|()| stream.write_all(&response.body));
        }
        HttpBehavior::Stall => gate.wait(),
        HttpBehavior::Drop => {}
        HttpBehavior::SlowBody { response, chunk, delay } => {
            if write_head(&mut stream, &response).is_ok() {
                for piece in response.body.chunks(chunk.max(1)) {
                    thread::sleep(delay);
                    if stream.write_all(piece).and_then(|()| stream.flush()).is_err() {
                        break;
                    }
                }
            }
        }
    }
    let _ = stream.flush();
    let _ = stream.shutdown(Shutdown::Both);
}

fn read_request(stream: &mut TcpStream) -> Option<RecordedRequest> {
    let mut buf = Vec::new();
    let mut byte = [0u8; 1024];
    let head_end = loop {
        if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break i;
        }
        if buf.len() > MAX_HEAD {
            return None;
        }
        let n = stream.read(&mut byte).ok().filter(|n| *n > 0)?;
        buf.extend_from_slice(&byte[..n]);
    };
    let head = String::from_utf8_lossy(&buf[..head_end]).into_owned();
    let mut lines = head.split("\r\n");
    let mut first = lines.next()?.split_whitespace();
    let method = first.next()?.to_ascii_uppercase();
    let path = first.next()?.to_owned();
    let headers: BTreeMap<String, String> = lines
        .filter_map(|l| l.split_once(':'))
        .map(|(k, v)| (k.trim().to_ascii_lowercase(), v.trim().to_owned()))
        .collect();
    let length = headers.get("content-length").and_then(|v| v.parse::<usize>().ok()).unwrap_or(0);
    let mut body = buf[head_end + 4..].to_vec();
    while body.len() < length {
        let n = stream.read(&mut byte).ok().filter(|n| *n > 0)?;
        body.extend_from_slice(&byte[..n]);
    }
    body.truncate(length);
    Some(RecordedRequest { method, path, headers, body })
}

fn write_head(stream: &mut TcpStream, response: &FakeResponse) -> std::io::Result<()> {
    let mut head = format!("HTTP/1.1 {} {}\r\n", response.status, reason(response.status));
    for (name, value) in &response.headers {
        head.push_str(&format!("{name}: {value}\r\n"));
    }
    head.push_str(&format!("Content-Length: {}\r\nConnection: close\r\n\r\n", response.body.len()));
    stream.write_all(head.as_bytes())?;
    stream.flush()
}

fn reason(status: u16) -> &'static str {
    match status {
        200 => "OK",
        201 => "Created",
        204 => "No Content",
        400 => "Bad Request",
        401 => "Unauthorized",
        404 => "Not Found",
        409 => "Conflict",
        429 => "Too Many Requests",
        500 => "Internal Server Error",
        502 => "Bad Gateway",
        503 => "Service Unavailable",
        504 => "Gateway Timeout",
        _ => "Status",
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use std::time::Instant;

    use super::*;

    /// Minimal blocking HTTP client: sends one request, reads until close.
    /// Returns the raw answer, or the read error.
    pub(crate) fn raw_request(
        url: &str,
        method: &str,
        path: &str,
        body: &[u8],
        timeout: Duration,
    ) -> std::io::Result<Vec<u8>> {
        let addr = url.trim_start_matches("http://");
        let mut stream = TcpStream::connect(addr)?;
        stream.set_read_timeout(Some(timeout))?;
        let head = format!("{method} {path} HTTP/1.1\r\nHost: {addr}\r\nContent-Length: {}\r\n\r\n", body.len());
        stream.write_all(head.as_bytes())?;
        stream.write_all(body)?;
        let mut out = Vec::new();
        stream.read_to_end(&mut out)?;
        Ok(out)
    }

    /// Status code and body of a raw answer.
    pub(crate) fn parse(raw: &[u8]) -> (u16, Vec<u8>) {
        let end = raw.windows(4).position(|w| w == b"\r\n\r\n").expect("head");
        let status = String::from_utf8_lossy(&raw[9..12]).parse().expect("status");
        (status, raw[end + 4..].to_vec())
    }

    const T: Duration = Duration::from_secs(5);

    #[test]
    fn answers_routes_records_requests_and_404s_the_rest() {
        let server = FakeHttpServer::start();
        server.on("GET", "/a", HttpBehavior::Respond(FakeResponse::json(200, &serde_json::json!({"ok": true}))));
        let raw = raw_request(&server.url(), "GET", "/a?x=1", b"", T).unwrap();
        let (status, body) = parse(&raw);
        assert_eq!((status, body.as_slice()), (200, br#"{"ok":true}"#.as_slice()));
        assert!(String::from_utf8_lossy(&raw).contains("Content-Type: application/json"));

        let (status, _) = parse(&raw_request(&server.url(), "POST", "/b", b"payload", T).unwrap());
        assert_eq!(status, 404);
        let requests = server.requests();
        assert_eq!(requests.len(), 2);
        assert_eq!((requests[1].method.as_str(), requests[1].text()), ("POST", "payload".to_owned()));
    }

    #[test]
    fn once_routes_answer_one_request_then_fall_back() {
        let server = FakeHttpServer::start();
        server.on("GET", "/s", HttpBehavior::Respond(FakeResponse::text(200, "ok")));
        server.once("GET", "/s", HttpBehavior::Respond(FakeResponse::server_error()));
        let first = parse(&raw_request(&server.url(), "GET", "/s", b"", T).unwrap());
        let second = parse(&raw_request(&server.url(), "GET", "/s", b"", T).unwrap());
        assert_eq!((first.0, second.0), (503, 200));
    }

    #[test]
    fn malformed_json_is_not_json() {
        let server = FakeHttpServer::start();
        server.on("GET", "/m", HttpBehavior::Respond(FakeResponse::malformed_json()));
        let (status, body) = parse(&raw_request(&server.url(), "GET", "/m", b"", T).unwrap());
        assert_eq!(status, 200);
        assert!(serde_json::from_slice::<serde_json::Value>(&body).is_err());
    }

    #[test]
    fn drop_closes_without_a_byte() {
        let server = FakeHttpServer::start();
        server.on("POST", "/d", HttpBehavior::Drop);
        let raw = raw_request(&server.url(), "POST", "/d", b"tx", T).unwrap();
        assert!(raw.is_empty());
        assert_eq!(server.requests()[0].text(), "tx", "the server read the request before dropping");
    }

    #[test]
    fn stall_holds_the_request_until_released() {
        let server = FakeHttpServer::start();
        server.on("GET", "/h", HttpBehavior::Stall);
        let err = raw_request(&server.url(), "GET", "/h", b"", Duration::from_millis(300)).unwrap_err();
        assert!(matches!(err.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut), "{err:?}");
        assert_eq!(server.requests().len(), 1);

        server.release_stalled();
        let raw = raw_request(&server.url(), "GET", "/h", b"", T).unwrap();
        assert!(raw.is_empty(), "a released stall closes without answering");
    }

    #[test]
    fn slow_body_trickles_the_full_body() {
        let server = FakeHttpServer::start();
        let response = FakeResponse::text(200, "0123456789");
        server.on("GET", "/slow", HttpBehavior::SlowBody { response, chunk: 4, delay: Duration::from_millis(60) });
        let started = Instant::now();
        let raw = raw_request(&server.url(), "GET", "/slow", b"", T).unwrap();
        assert!(started.elapsed() >= Duration::from_millis(180), "three chunks, one delay each");
        assert_eq!(parse(&raw), (200, b"0123456789".to_vec()));
    }

    #[test]
    fn dropping_the_server_frees_stalled_requests() {
        let server = FakeHttpServer::start();
        server.on("GET", "/h", HttpBehavior::Stall);
        let url = server.url();
        let client = thread::spawn(move || raw_request(&url, "GET", "/h", b"", T));
        while server.requests().is_empty() {
            thread::sleep(Duration::from_millis(5));
        }
        drop(server);
        let raw = client.join().unwrap().unwrap();
        assert!(raw.is_empty());
    }
}
