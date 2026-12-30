//! The core reaches SideShift through the Mooze backend, which holds the
//! SideShift credentials and sends the user's IP itself. The core's code
//! must never name the credentials, set SideShift's auth headers, or set an
//! IP header of its own.
//!
//! It calls sideshift.ai for one thing: the public read of an order's
//! status, in `sideshift/live.rs`. No other file and no other URL.

use std::fs;
use std::path::{Path, PathBuf};

fn rust_files(dir: &Path, out: &mut Vec<PathBuf>) {
    for entry in fs::read_dir(dir).expect("readable source dir") {
        let path = entry.expect("dir entry").path();
        if path.is_dir() {
            rust_files(&path, out);
        } else if path.extension().is_some_and(|e| e == "rs") {
            out.push(path);
        }
    }
}

/// Code lines only, lower case: comments may describe what the backend does.
fn code(path: &Path) -> String {
    fs::read_to_string(path)
        .expect("utf-8 source")
        .lines()
        .filter(|line| {
            let t = line.trim_start();
            !(t.starts_with("//") || t.starts_with("///") || t.starts_with("//!"))
        })
        .collect::<Vec<_>>()
        .join("\n")
        .to_ascii_lowercase()
}

/// The one URL of sideshift.ai, where it is defined.
const PUBLIC_READ: &str = "pub const public_shifts_url: &str = \"https://sideshift.ai/api/v2/shifts\";";

/// [`code`] of the file, without the definition of the public read in the
/// one file that has it. Anything else there is scanned like the rest.
fn scanned(path: &Path) -> String {
    let source = code(path);
    if !path.ends_with("sideshift/live.rs") {
        return source;
    }
    assert_eq!(source.matches(PUBLIC_READ).count(), 1, "the public read is defined once");
    source.replacen(PUBLIC_READ, "", 1)
}

fn offenders(needles: &[&str]) -> Vec<String> {
    let mut files = Vec::new();
    rust_files(&Path::new(env!("CARGO_MANIFEST_DIR")).join("src"), &mut files);
    assert!(files.iter().any(|f| f.ends_with("sideshift/client.rs")), "the scan must see the SideShift client");
    files
        .iter()
        .filter(|f| {
            let source = scanned(f);
            needles.iter().any(|n| source.contains(n))
        })
        .map(|f| f.display().to_string())
        .collect()
}

#[test]
fn no_sideshift_credential_auth_header_or_other_direct_url() {
    let found = offenders(&[
        "x-sideshift-secret",
        "x-sideshift-key",
        "x-sideshift-signature",
        "x-sideshift-timestamp",
        "sideshift_secret",
        "sideshift_affiliate_id",
        "affiliateid",
        "sideshift.ai/api",
    ]);
    assert!(found.is_empty(), "{found:?}");
}

#[test]
fn the_core_never_sets_an_end_user_ip_header() {
    let found = offenders(&["\"x-user-ip\"", "\"x-forwarded-for\"", "\"cf-connecting-ip\"", "\"x-real-ip\""]);
    assert!(found.is_empty(), "{found:?}");
}

#[test]
fn the_public_read_carries_no_session() {
    let live = Path::new(env!("CARGO_MANIFEST_DIR")).join("src/sideshift/live.rs");
    let source = scanned(&live);
    for needle in ["authorization", "bearer", "tokenprovider", "user-agent", "with_backend_user_agent"] {
        assert!(!source.contains(needle), "{needle}");
    }
}
