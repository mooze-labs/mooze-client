//! Files under `tests/fixtures` of this crate.
//!
//! The path is fixed when this crate compiles, so other crates that enable
//! the `test-harness` feature read the same files.

use std::path::PathBuf;

/// Absolute path of `tests/fixtures/<relative>`.
pub fn path(relative: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures").join(relative)
}

/// True if `tests/fixtures/<relative>` exists.
pub fn exists(relative: &str) -> bool {
    path(relative).is_file()
}

/// Contents of `tests/fixtures/<relative>`. Panics with the path when the
/// file cannot be read: a missing fixture is a broken test setup.
pub fn read(relative: &str) -> String {
    let path = path(relative);
    std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("fixture {}: {e}", path.display()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_existing_fixtures_and_reports_missing_ones() {
        assert!(exists("flutter_snapshot_v1.json"));
        assert!(read("flutter_snapshot_v1.json").starts_with('{'));
        assert!(!exists("sideswap/none.jsonl"));
        let missing = std::panic::catch_unwind(|| read("sideswap/none.jsonl")).unwrap_err();
        let message = missing.downcast_ref::<String>().unwrap();
        assert!(message.contains("tests/fixtures/sideswap/none.jsonl"), "{message}");
    }
}
