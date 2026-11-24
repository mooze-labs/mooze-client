//! URL and JSON envelope helpers shared by the API clients.

use serde_json::Value;

/// Why [`join_url`] refused to build a URL.
///
/// Every request of the API clients carries the session token, so a path
/// must never reach another host or leave the base path.
#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
pub enum UrlError {
    /// The base is not `http(s)://host[/path]` without user info, query
    /// or fragment.
    #[error("the base is not an http(s) URL with a plain host")]
    InvalidBase,
    /// The path is a URL of its own (`https://evil`, `mailto:x`).
    #[error("the path is an absolute URL")]
    AbsoluteUrl,
    /// The path starts with `//` or `/\`: browsers and HTTP stacks read
    /// that as a host.
    #[error("the path is scheme-relative")]
    SchemeRelative,
    /// The path does not start with `/`, so it would extend the host
    /// (`.evil.com`, `@evil.com`, `:8443`).
    #[error("the path does not start with /")]
    NotRooted,
    /// A `.` or `..` segment, raw or percent-encoded: URL parsers resolve
    /// it, which can leave the base path.
    #[error("the path has a dot segment")]
    DotSegment,
    /// A control character. URL parsers drop tabs and newlines, which can
    /// turn `.\t.` into `..`.
    #[error("the path has a control character")]
    ControlCharacter,
}

impl From<UrlError> for crate::Error {
    fn from(e: UrlError) -> Self {
        crate::Error::InvalidInput(format!("url: {e}"))
    }
}

/// Joins a base URL and a path under it.
///
/// `path` starts with `/` and may hold a query string. The result always
/// has the scheme and host of `base`: absolute and scheme-relative paths,
/// paths that would extend the host, and dot segments are refused, so the
/// session token never reaches another host. A trailing `/` of the base
/// is dropped, so `https://a/v1/` and `/x` give `https://a/v1/x`.
pub fn join_url(base: &str, path: &str) -> Result<String, UrlError> {
    check_base(base)?;
    check_path(path)?;
    Ok(format!("{}{path}", base.trim_end_matches('/')))
}

fn check_base(base: &str) -> Result<(), UrlError> {
    let lower = base.to_ascii_lowercase();
    let rest = lower.strip_prefix("https://").or_else(|| lower.strip_prefix("http://")).ok_or(UrlError::InvalidBase)?;
    let (authority, base_path) = rest.split_at(rest.find('/').unwrap_or(rest.len()));
    let host_char = |c: char| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_' | ':' | '[' | ']');
    if authority.is_empty() || !authority.chars().all(host_char) {
        return Err(UrlError::InvalidBase);
    }
    if base_path.chars().any(|c| matches!(c, '?' | '#' | '\\') || c.is_ascii_control()) {
        return Err(UrlError::InvalidBase);
    }
    Ok(())
}

fn check_path(path: &str) -> Result<(), UrlError> {
    if path.chars().any(|c| c.is_ascii_control()) {
        return Err(UrlError::ControlCharacter);
    }
    if has_scheme(path) {
        return Err(UrlError::AbsoluteUrl);
    }
    if path.starts_with("//") || path.starts_with("/\\") {
        return Err(UrlError::SchemeRelative);
    }
    if !path.starts_with('/') {
        return Err(UrlError::NotRooted);
    }
    let end = path.find(['?', '#']).unwrap_or(path.len());
    // Check every decoding of the path: a server or proxy may decode it
    // more than once before it resolves the segments.
    let mut bytes = path.as_bytes()[..end].to_vec();
    loop {
        if bytes.split(|b| matches!(b, b'/' | b'\\')).any(|s| s == b"." || s == b"..") {
            return Err(UrlError::DotSegment);
        }
        let decoded = percent_decode(&bytes);
        if decoded == bytes {
            return Ok(());
        }
        bytes = decoded;
    }
}

/// True if `path` starts with `scheme:`, as an absolute URL does.
fn has_scheme(path: &str) -> bool {
    match path.find(':') {
        Some(i) => {
            let scheme = &path[..i];
            scheme.starts_with(|c: char| c.is_ascii_alphabetic())
                && scheme.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '-' | '.'))
        }
        None => false,
    }
}

/// Decodes every `%XX` escape once. Other bytes, and a `%` without two hex
/// digits after it, stay as they are.
fn percent_decode(bytes: &[u8]) -> Vec<u8> {
    let hex = |b: u8| (b as char).to_digit(16);
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(h), Some(l)) = (hex(bytes[i + 1]), hex(bytes[i + 2])) {
                out.push((h * 16 + l) as u8);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    out
}

/// Percent-encodes one path segment. Keeps RFC 3986 unreserved characters.
pub fn encode_path_segment(segment: &str) -> String {
    let mut out = String::with_capacity(segment.len());
    for b in segment.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// The `data` field if present and not null, else `value`.
pub fn data_or_self(value: &Value) -> &Value {
    match value.get("data") {
        Some(data) if !data.is_null() => data,
        _ => value,
    }
}

/// The `data` field only if it is an object, else `value`.
pub fn data_object_or_self(value: &Value) -> &Value {
    match value.get("data") {
        Some(data) if data.is_object() => data,
        _ => value,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    const BASE: &str = "https://api.mooze.app";

    fn join(path: &str) -> Result<String, UrlError> {
        join_url(BASE, path)
    }

    #[test]
    fn join_drops_the_trailing_slash_of_the_base() {
        assert_eq!(join_url("https://api.mooze.app", "/users/me").unwrap(), "https://api.mooze.app/users/me");
        assert_eq!(
            join_url("https://api.mooze.app/v1/", "/phone/verify").unwrap(),
            "https://api.mooze.app/v1/phone/verify"
        );
        assert_eq!(join_url("http://127.0.0.1:8080//", "/x").unwrap(), "http://127.0.0.1:8080/x");
    }

    #[test]
    fn every_path_the_app_sends_still_joins() {
        // Paths of the Rust clients, the paths the Dart Dio adapter passes
        // through `api_request`, and the desktop's.
        let paths = [
            "/auth/challenge",
            "/auth/sign",
            "/auth/refresh",
            "/users/me",
            "/users/me?a=1",
            "/users/me/referral",
            "/users/referral/ABC-12_x",
            "/users/referral/a%20b%2Fc",
            "/phone/begin_verification",
            "/phone/verify",
            "/subscribe",
            "/v2/transactions",
            "/transactions/status?ids=dep-1&ids=dep-2",
            "/payment-links/link%201/revoke",
            "/",
            "/x?next=../y",
            "/x?next=/../y",
            "/x#/../y",
            "/files/v1.2.json",
            "/a/.well-known/x",
            "/a/...",
            "/a/%2e%2e%2e",
            "/a/b:c",
        ];
        for path in paths {
            assert_eq!(join(path), Ok(format!("{BASE}{path}")), "{path}");
        }
        assert_eq!(join_url("https://api.mooze.app/v1/", "/subscribe").unwrap(), "https://api.mooze.app/v1/subscribe");
    }

    #[test]
    fn absolute_urls_never_replace_the_host() {
        assert_eq!(join("https://evil"), Err(UrlError::AbsoluteUrl));
        assert_eq!(join("https://evil.com/users/me"), Err(UrlError::AbsoluteUrl));
        assert_eq!(join("HTTP://evil.com"), Err(UrlError::AbsoluteUrl));
        assert_eq!(join("https://api.mooze.app/users/me"), Err(UrlError::AbsoluteUrl), "even the same host");
        assert_eq!(join("javascript:alert(1)"), Err(UrlError::AbsoluteUrl));
        assert_eq!(join("ws+unix:x"), Err(UrlError::AbsoluteUrl));
    }

    #[test]
    fn scheme_relative_paths_are_refused() {
        assert_eq!(join("//evil.com/x"), Err(UrlError::SchemeRelative));
        assert_eq!(join("//evil.com:443/x"), Err(UrlError::SchemeRelative));
        assert_eq!(join("/\\evil.com/x"), Err(UrlError::SchemeRelative));
        assert_eq!(join("///evil.com"), Err(UrlError::SchemeRelative));
    }

    #[test]
    fn a_path_that_would_extend_the_host_is_refused() {
        // Concatenated, each of these names another host or port.
        assert_eq!(join(".evil.com/x"), Err(UrlError::NotRooted));
        assert_eq!(join("@evil.com/x"), Err(UrlError::NotRooted));
        assert_eq!(join(":8443/x"), Err(UrlError::NotRooted));
        assert_eq!(join("users/me"), Err(UrlError::NotRooted));
        assert_eq!(join(""), Err(UrlError::NotRooted));
        assert_eq!(join("?a=1"), Err(UrlError::NotRooted));
    }

    #[test]
    fn dot_segments_are_refused_raw_and_encoded() {
        for path in [
            "/v1/../../x",
            "/..",
            "/a/./b",
            "/a/.",
            "/a/..?q=1",
            "/a/..#f",
            "/a\\..\\x",
            "/v1/%2e%2e/x",
            "/v1/%2E%2E/x",
            "/v1/.%2e/x",
            "/v1/%2e./x",
            "/v1/%2e/x",
            "/v1/%252e%252e/x",
            "/v1/%25252e%25252E/x",
            "/v1%2f..%2fx",
            "/v1%5c..%5cx",
            "/users/referral/%2e%2e",
        ] {
            assert_eq!(join(path), Err(UrlError::DotSegment), "{path}");
        }
    }

    #[test]
    fn control_characters_are_refused() {
        assert_eq!(join("/.\t./x"), Err(UrlError::ControlCharacter));
        assert_eq!(join("/x\r\nHost: evil.com"), Err(UrlError::ControlCharacter));
        assert_eq!(join("/x\u{7f}"), Err(UrlError::ControlCharacter));
        assert_eq!(join("\t//evil.com"), Err(UrlError::ControlCharacter));
    }

    #[test]
    fn a_malformed_base_is_refused() {
        for base in [
            "",
            "api.mooze.app",
            "ftp://api.mooze.app",
            "https://",
            "https:///x",
            "https://user@evil.com",
            "https://api.mooze.app@evil.com",
            "https://api.mooze.app\\@evil.com",
            "https://api.mooze.app?x=1",
            "https://api.mooze.app#f",
            "https://api.mooze.app/v1?x=",
            "https://api.mooze.app/v1#f",
            "https://api.mooze.app/v1\\x",
            "https://api.mooze.app/v1\n",
            "https://api mooze.app",
        ] {
            assert_eq!(join_url(base, "/users/me"), Err(UrlError::InvalidBase), "{base:?}");
        }
        assert_eq!(join_url("HTTPS://API.mooze.app", "/x").unwrap(), "HTTPS://API.mooze.app/x");
        assert_eq!(join_url("http://[::1]:8080/v1", "/x").unwrap(), "http://[::1]:8080/v1/x");
        assert_eq!(join_url("https://my_host.local", "/x").unwrap(), "https://my_host.local/x");
    }

    #[test]
    fn a_refusal_is_an_invalid_input_error() {
        let err: crate::Error = join("https://evil").unwrap_err().into();
        assert!(matches!(err, crate::Error::InvalidInput(ref m) if m.contains("absolute")), "{err:?}");
    }

    #[test]
    fn percent_decode_keeps_incomplete_escapes() {
        assert_eq!(percent_decode(b"%2e%2E%"), b"..%");
        assert_eq!(percent_decode(b"%2"), b"%2");
        assert_eq!(percent_decode(b"x%2"), b"x%2");
        assert_eq!(percent_decode(b"%zz%41"), b"%zzA");
        assert_eq!(percent_decode(b"%4z"), b"%4z");
        assert_eq!(percent_decode(b"a%2fb%2E"), b"a/b.");
    }

    #[test]
    fn encode_segment() {
        assert_eq!(encode_path_segment("ABC-12_x"), "ABC-12_x");
        assert_eq!(encode_path_segment("a b/c"), "a%20b%2Fc");
    }

    #[test]
    fn envelope() {
        let wrapped = json!({"data": {"a": 1}});
        assert_eq!(data_or_self(&wrapped), &json!({"a": 1}));
        let flat = json!({"a": 1, "data": null});
        assert_eq!(data_or_self(&flat), &flat);
        let scalar = json!({"data": "x"});
        assert_eq!(data_or_self(&scalar), &json!("x"));
        assert_eq!(data_object_or_self(&scalar), &scalar);
    }
}
