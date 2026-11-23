use std::collections::BTreeMap;
use std::future::Future;

use super::{MaybeSend, MaybeSync};
use crate::{Error, Result};

/// Longest wait for a connection to the server. Nothing was sent before
/// it ends.
pub const DEFAULT_CONNECT_TIMEOUT_MS: u64 = 10_000;

/// Longest wait for a whole request, from the connection to the last byte
/// of the body, when the request sets no timeout of its own. A call that
/// legitimately takes longer sets [`HttpRequest::timeout_ms`]; none does
/// today.
pub const DEFAULT_REQUEST_TIMEOUT_MS: u64 = 30_000;

/// HTTP method.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HttpMethod {
    Get,
    Post,
    Put,
    Patch,
    Delete,
}

impl HttpMethod {
    /// Upper-case method name.
    pub fn as_str(self) -> &'static str {
        match self {
            HttpMethod::Get => "GET",
            HttpMethod::Post => "POST",
            HttpMethod::Put => "PUT",
            HttpMethod::Patch => "PATCH",
            HttpMethod::Delete => "DELETE",
        }
    }
}

/// One HTTP request.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HttpRequest {
    pub method: HttpMethod,
    pub url: String,
    pub headers: BTreeMap<String, String>,
    pub body: Option<Vec<u8>>,
    /// Timeout of the whole request in milliseconds. `None` means the
    /// platform default, [`DEFAULT_REQUEST_TIMEOUT_MS`] for
    /// `ReqwestHttpClient`.
    pub timeout_ms: Option<u64>,
}

impl HttpRequest {
    /// GET request without a body.
    pub fn get(url: impl Into<String>) -> Self {
        Self { method: HttpMethod::Get, url: url.into(), headers: BTreeMap::new(), body: None, timeout_ms: None }
    }

    /// Request with a JSON body and a JSON content type.
    pub fn json<T: serde::Serialize>(method: HttpMethod, url: impl Into<String>, body: &T) -> Result<Self> {
        let mut headers = BTreeMap::new();
        headers.insert("Content-Type".to_owned(), "application/json".to_owned());
        Ok(Self { method, url: url.into(), headers, body: Some(serde_json::to_vec(body)?), timeout_ms: None })
    }

    /// Adds or replaces one header.
    pub fn header(mut self, name: impl Into<String>, value: impl Into<String>) -> Self {
        self.headers.insert(name.into(), value.into());
        self
    }

    /// Sets the timeout.
    pub fn timeout_ms(mut self, ms: u64) -> Self {
        self.timeout_ms = Some(ms);
        self
    }
}

/// One HTTP response.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HttpResponse {
    pub status: u16,
    pub headers: BTreeMap<String, String>,
    pub body: Vec<u8>,
}

impl HttpResponse {
    /// True for 2xx.
    pub fn is_success(&self) -> bool {
        (200..300).contains(&self.status)
    }

    /// Body as UTF-8 text, lossy.
    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }

    /// Returns `self` for 2xx, else [`Error::Http`].
    pub fn error_for_status(self) -> Result<Self> {
        if self.is_success() {
            Ok(self)
        } else {
            Err(Error::Http { status: self.status, body: self.text() })
        }
    }

    /// Parses a 2xx JSON body. Non-2xx becomes [`Error::Http`].
    pub fn json<T: serde::de::DeserializeOwned>(self) -> Result<T> {
        let ok = self.error_for_status()?;
        Ok(serde_json::from_slice(&ok.body)?)
    }
}

/// Sends HTTP requests.
pub trait HttpClient: MaybeSend + MaybeSync {
    /// Sends one request. Transport failures return [`Error::Network`]; a
    /// request past its connect or request timeout returns
    /// [`Error::Timeout`]. Non-2xx statuses are not errors here.
    fn send(&self, request: HttpRequest) -> impl Future<Output = Result<HttpResponse>> + MaybeSend;
}

impl<T: HttpClient + ?Sized> HttpClient for std::sync::Arc<T> {
    fn send(&self, request: HttpRequest) -> impl Future<Output = Result<HttpResponse>> + MaybeSend {
        (**self).send(request)
    }
}

/// [`HttpClient`] backed by `reqwest`. Works on native and wasm.
///
/// reqwest sets no timeout of its own, so a stalled server would hold a
/// request, and the screen waiting on it, forever. [`Default`] therefore
/// bounds every request on native targets: [`DEFAULT_CONNECT_TIMEOUT_MS`]
/// to connect and [`DEFAULT_REQUEST_TIMEOUT_MS`] in all, unless the request
/// sets its own [`HttpRequest::timeout_ms`]. A request past either limit
/// fails with [`Error::Timeout`].
#[cfg(feature = "http-reqwest")]
#[derive(Debug, Clone)]
pub struct ReqwestHttpClient {
    inner: reqwest::Client,
    connect_timeout_ms: Option<u64>,
    request_timeout_ms: Option<u64>,
}

#[cfg(feature = "http-reqwest")]
impl Default for ReqwestHttpClient {
    fn default() -> Self {
        Self::with_timeouts(DEFAULT_CONNECT_TIMEOUT_MS, DEFAULT_REQUEST_TIMEOUT_MS)
    }
}

#[cfg(feature = "http-reqwest")]
impl ReqwestHttpClient {
    /// Wraps an existing client. Its own timeouts apply, if it has any.
    pub fn new(inner: reqwest::Client) -> Self {
        Self { inner, connect_timeout_ms: None, request_timeout_ms: None }
    }

    /// Client with these connect and request timeouts, in milliseconds.
    /// The browser decides on wasm, where reqwest cannot set them.
    ///
    /// # Panics
    ///
    /// If the TLS backend cannot start, like `reqwest::Client::new`.
    pub fn with_timeouts(connect_timeout_ms: u64, request_timeout_ms: u64) -> Self {
        let builder = reqwest::Client::builder();
        #[cfg(not(target_arch = "wasm32"))]
        let builder = builder
            .connect_timeout(std::time::Duration::from_millis(connect_timeout_ms))
            .timeout(std::time::Duration::from_millis(request_timeout_ms));
        let inner = builder.build().expect("reqwest client");
        Self { inner, connect_timeout_ms: Some(connect_timeout_ms), request_timeout_ms: Some(request_timeout_ms) }
    }

    /// Connect timeout in milliseconds, `None` for a wrapped client.
    pub fn connect_timeout_ms(&self) -> Option<u64> {
        self.connect_timeout_ms
    }

    /// Timeout of a request without its own, in milliseconds, `None` for a
    /// wrapped client.
    pub fn request_timeout_ms(&self) -> Option<u64> {
        self.request_timeout_ms
    }
}

/// A reqwest failure as a core error. A timeout can also end the body
/// read, after the status arrived.
#[cfg(feature = "http-reqwest")]
fn transport_error(e: reqwest::Error) -> Error {
    if e.is_timeout() {
        Error::Timeout(e.to_string())
    } else {
        Error::Network(e.to_string())
    }
}

#[cfg(feature = "http-reqwest")]
impl HttpClient for ReqwestHttpClient {
    fn send(&self, request: HttpRequest) -> impl Future<Output = Result<HttpResponse>> + MaybeSend {
        let client = self.inner.clone();
        async move {
            let method = reqwest::Method::from_bytes(request.method.as_str().as_bytes())
                .map_err(|e| Error::Unexpected(e.to_string()))?;
            let mut builder = client.request(method, &request.url);
            for (k, v) in &request.headers {
                builder = builder.header(k, v);
            }
            if let Some(body) = request.body {
                builder = builder.body(body);
            }
            #[cfg(not(target_arch = "wasm32"))]
            if let Some(ms) = request.timeout_ms {
                builder = builder.timeout(std::time::Duration::from_millis(ms));
            }
            let resp = builder.send().await.map_err(transport_error)?;
            let status = resp.status().as_u16();
            let headers = resp
                .headers()
                .iter()
                .filter_map(|(k, v)| v.to_str().ok().map(|v| (k.as_str().to_owned(), v.to_owned())))
                .collect();
            let body = resp.bytes().await.map_err(transport_error)?.to_vec();
            Ok(HttpResponse { status, headers, body })
        }
    }
}

#[cfg(all(test, feature = "http-reqwest", not(target_arch = "wasm32")))]
mod tests {
    use super::*;

    // The bridge tests send requests to a stalled server: reqwest needs a
    // tokio runtime, which this crate does not have.
    #[test]
    fn the_default_client_bounds_the_connection_and_the_request() {
        assert_eq!((DEFAULT_CONNECT_TIMEOUT_MS, DEFAULT_REQUEST_TIMEOUT_MS), (10_000, 30_000));
        let client = ReqwestHttpClient::default();
        assert_eq!((client.connect_timeout_ms(), client.request_timeout_ms()), (Some(10_000), Some(30_000)));
        let short = ReqwestHttpClient::with_timeouts(100, 200);
        assert_eq!((short.connect_timeout_ms(), short.request_timeout_ms()), (Some(100), Some(200)));
        let wrapped = ReqwestHttpClient::new(reqwest::Client::new());
        assert_eq!((wrapped.connect_timeout_ms(), wrapped.request_timeout_ms()), (None, None));
    }
}
