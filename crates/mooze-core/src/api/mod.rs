//! Mooze backend HTTP client.
//!
//! The authenticated client, the time of the backend and the error-family
//! mapping (codes only, no copy).

mod client;
mod errors;
mod server_time;
mod url;

pub use client::{
    should_skip_auth, with_backend_user_agent, ApiConfig, MoozeApi, SessionProvider, AUTHORIZATION_HEADER,
    BACKEND_USER_AGENT, DEFAULT_BASE_URL, UNAUTHENTICATED_PATHS, USER_AGENT_HEADER,
};
pub use errors::{classify_error, detect_server_error, ErrorKind, ServerErrorInfo};
pub use server_time::{ServerClock, ServerTime, TimedHttp};
pub use url::{data_object_or_self, data_or_self, encode_path_segment, join_url, UrlError};
